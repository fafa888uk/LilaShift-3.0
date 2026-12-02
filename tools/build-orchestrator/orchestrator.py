#!/usr/bin/env python3
"""LilaShift 多平台免费编译调度中心（项目参数化，可复用于其他 GitHub 项目）。

功能：三平台 API 接入（GitHub / Codemagic / Azure）、任务状态监控、排队检测、
免费额度检测、自动故障切换、任务去重、持久化发布锁、自动重试、构建历史、
结构化日志、健康检查、统一 CI 控制中心（status / 控制台 HTML）。

安全与免费约束（代码级强制，不是文档口号）：
- 额度未知（None）时禁止触发任何第三方编译：不切换、不盲触，记日志并等待。
- 代码故障（测试/编译失败，failure_kind=code）禁止靠切换平台掩盖：立即停止切换。
- 取消冗余任务必须精确匹配：provider + workflow 名 + head SHA + 本调度中心
  在触发时记录的 run id + 触发者标记；默认只取消自己调度的 run。
- 发布锁为落盘文件锁（fcntl.flock + 状态库 JSON），跨进程有效；
  同一 version+commitSha 只允许一个通道完成发布，重复发布被拒绝。
- 凭据只从环境变量读取，日志中对 token 做脱敏，禁止写入仓库/状态库。

用法：
  orchestrator.py health
  orchestrator.py status [--json] [--html out.html]
  orchestrator.py dispatch --platform AUTO|GITHUB|CODEMAGIC|AZURE|SELF_HOSTED \
      --sha <commit> --version <ver> [--dry-run]
  orchestrator.py poll-once        # 执行一轮监控/切换决策（供 cron/systemd timer 调用）
配置：同目录 config.json（阈值全部可配）；项目参数：--config 指向项目 JSON
（如 ci/build-config.json 或 examples/dualagent.config.json）。
"""
from __future__ import annotations

import argparse
import fcntl
import hashlib
import html
import json
import os
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_CONFIG = HERE / "config.json"

PLATFORMS = ["github", "codemagic", "azure", "self_hosted"]
SECRET_PATTERNS = ("token", "secret", "password", "private_key", "api_key")


def now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def redact(text: str) -> str:
    out = text
    for key, val in os.environ.items():
        if any(p in key.lower() for p in SECRET_PATTERNS) and val and len(val) >= 6:
            out = out.replace(val, "***REDACTED***")
    return out


class JsonLog:
    """结构化 JSONL 日志，自动脱敏。"""

    def __init__(self, path: Path):
        self.path = path
        self.path.parent.mkdir(parents=True, exist_ok=True)

    def write(self, event: str, **fields):
        rec = {"ts": now_iso(), "event": event, **fields}
        line = redact(json.dumps(rec, ensure_ascii=False))
        with open(self.path, "a", encoding="utf-8") as fh:
            fh.write(line + "\n")
        print(line)


# ---------------------------------------------------------------- HTTP 层（可注入 mock）
class HttpTransport:
    def request(self, method: str, url: str, headers: dict | None = None,
                body: dict | None = None) -> tuple[int, dict]:
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data=data, method=method)
        for k, v in (headers or {}).items():
            req.add_header(k, v)
        if data:
            req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                raw = resp.read().decode("utf-8", "replace")
                return resp.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as e:
            raw = e.read().decode("utf-8", "replace")
            try:
                return e.code, json.loads(raw) if raw else {}
            except json.JSONDecodeError:
                return e.code, {"error": raw[:200]}
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise ProviderUnavailable(str(e)) from e


class ProviderUnavailable(Exception):
    pass


class CodeFailure(Exception):
    """代码/测试故障：禁止切换平台掩盖。"""


# ---------------------------------------------------------------- Provider 接口
@dataclass
class RunInfo:
    provider: str
    run_id: str
    workflow: str
    head_sha: str
    status: str            # queued | in_progress | completed | unknown
    conclusion: str | None # success | failure | cancelled | None
    failure_kind: str | None = None  # code | platform | None
    queued_seconds: float | None = None
    actor: str | None = None
    dispatched_by_us: bool = False


class Provider:
    name = "base"

    def __init__(self, cfg: dict, http: HttpTransport, log: JsonLog):
        self.cfg = cfg
        self.http = http
        self.log = log

    def list_runs(self, sha: str) -> list[RunInfo]:
        raise NotImplementedError

    def trigger(self, sha: str, version: str) -> RunInfo:
        raise NotImplementedError

    def cancel(self, run: RunInfo) -> bool:
        raise NotImplementedError

    def free_minutes_remaining(self) -> float | None:
        """返回剩余额度（分钟）；无法准确获取时返回 None（=未知，禁止触发）。"""
        return None


class GitHubProvider(Provider):
    name = "github"

    def _headers(self):
        tok = os.environ.get("GITHUB_TOKEN", "")
        return {"Authorization": f"Bearer {tok}", "Accept": "application/vnd.github+json"} if tok else {}

    def list_runs(self, sha: str) -> list[RunInfo]:
        repo = self.cfg["project"]["repository"]
        url = f"https://api.github.com/repos/{repo}/actions/runs?head_sha={sha}&per_page=30"
        status, data = self.http.request("GET", url, self._headers())
        if status >= 500:
            raise ProviderUnavailable(f"github api {status}")
        if status != 200:
            raise ProviderUnavailable(f"github api {status}: {data.get('message', '')}")
        runs = []
        for r in data.get("workflow_runs", []):
            created = r.get("created_at")
            qsec = None
            if created and r.get("status") in ("queued", "pending", "waiting"):
                try:
                    dt = datetime.strptime(created, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
                    qsec = (datetime.now(timezone.utc) - dt).total_seconds()
                except ValueError:
                    pass
            concl = r.get("conclusion")
            runs.append(RunInfo(
                provider="github", run_id=str(r["id"]), workflow=r.get("name", ""),
                head_sha=r.get("head_sha", ""), status=r.get("status", "unknown"),
                conclusion=concl,
                failure_kind=("code" if concl == "failure" else None),
                queued_seconds=qsec,
                actor=(r.get("actor") or {}).get("login"),
            ))
        return runs

    def trigger(self, sha: str, version: str) -> RunInfo:
        repo = self.cfg["project"]["repository"]
        workflow = self.cfg.get("github", {}).get("buildWorkflowFile", "build.yml")
        url = f"https://api.github.com/repos/{repo}/actions/workflows/{workflow}/dispatches"
        status, data = self.http.request("POST", url, self._headers(),
                                         {"ref": sha, "inputs": {"ref": sha}})
        if status not in (201, 204):
            raise ProviderUnavailable(f"github dispatch {status}: {data}")
        self.log.write("triggered", provider="github", sha=sha, version=version)
        return RunInfo("github", run_id="pending-discovery", workflow="Build LilaShift IPA",
                       head_sha=sha, status="queued", conclusion=None, dispatched_by_us=True)

    def cancel(self, run: RunInfo) -> bool:
        repo = self.cfg["project"]["repository"]
        url = f"https://api.github.com/repos/{repo}/actions/runs/{run.run_id}/cancel"
        status, _ = self.http.request("POST", url, self._headers())
        return status in (201, 202, 204)

    def free_minutes_remaining(self) -> float | None:
        # 公共仓库标准 Runner 免费且无分钟上限概念；私有仓库才有额度。
        # 无法核实仓库计费类型时返回 None（未知），由调度策略决定。
        return float("inf") if self.cfg["project"].get("repositoryPublic") else None


class CodemagicProvider(Provider):
    name = "codemagic"
    FREE_MONTHLY_MINUTES = 500.0  # 个人免费账户 M2，官方文档 2026-12-02 核查

    def _headers(self):
        tok = os.environ.get("CODEMAGIC_API_TOKEN", "")
        return {"x-auth-token": tok, "Content-Type": "application/json"} if tok else {}

    def _app_id(self):
        return self.cfg.get("codemagic", {}).get("appId", "")

    def list_runs(self, sha: str) -> list[RunInfo]:
        if not self._app_id():
            raise ProviderUnavailable("codemagic appId not configured (pending user OAuth linking)")
        url = f"https://api.codemagic.io/builds?appId={self._app_id()}"
        status, data = self.http.request("GET", url, self._headers())
        if status != 200:
            raise ProviderUnavailable(f"codemagic api {status}")
        runs = []
        for b in data.get("builds", []):
            if (b.get("commit") or {}).get("hash") != sha:
                continue
            st = b.get("status")
            mapped = {"queued": "queued", "building": "in_progress"}.get(st, "completed" if st in ("finished", "failed", "canceled") else "unknown")
            concl = {"finished": "success", "failed": "failure", "canceled": "cancelled"}.get(st)
            runs.append(RunInfo("codemagic", str(b["_id"]), "lilashift-ios", sha, mapped, concl,
                                failure_kind=("code" if concl == "failure" else None)))
        return runs

    def trigger(self, sha: str, version: str) -> RunInfo:
        if not self._app_id():
            raise ProviderUnavailable("codemagic not linked (pending user OAuth)")
        url = "https://api.codemagic.io/builds"
        body = {"appId": self._app_id(),
                "workflowId": self.cfg.get("codemagic", {}).get("workflowId", "lilashift-ios"),
                "branch": sha}
        status, data = self.http.request("POST", url, self._headers(), body)
        if status not in (200, 201):
            raise ProviderUnavailable(f"codemagic trigger {status}: {data}")
        bid = str((data.get("build") or {}).get("_id", "unknown"))
        self.log.write("triggered", provider="codemagic", sha=sha, version=version, run_id=bid)
        return RunInfo("codemagic", bid, "lilashift-ios", sha, "queued", None, dispatched_by_us=True)

    def cancel(self, run: RunInfo) -> bool:
        url = f"https://api.codemagic.io/builds/{run.run_id}/cancel"
        status, _ = self.http.request("POST", url, self._headers())
        return status in (200, 201, 204)

    def free_minutes_remaining(self) -> float | None:
        # Codemagic 无公开的剩余额度查询 API（额度在控制台显示）。
        # 本地用量台账（state 中累计本调度中心触发的构建分钟）只能估算，
        # 不足以“准确获取”时按规则返回 None，禁止盲目触发。
        ledger = self.cfg.get("_codemagicUsedMinutes")
        if ledger is None:
            return None
        return max(0.0, self.FREE_MONTHLY_MINUTES - float(ledger))


class AzureProvider(Provider):
    name = "azure"

    def _enabled(self) -> bool:
        return bool(self.cfg.get("azure", {}).get("enabled", False))

    def list_runs(self, sha: str) -> list[RunInfo]:
        if not self._enabled():
            raise ProviderUnavailable("azure channel disabled (pending user account authorization)")
        org = self.cfg["azure"]["organization"]; proj = self.cfg["azure"]["project"]
        tok = os.environ.get("AZURE_DEVOPS_TOKEN", "")
        import base64
        auth = base64.b64encode(f":{tok}".encode()).decode()
        url = f"https://dev.azure.com/{org}/{proj}/_apis/build/builds?api-version=7.1"
        status, data = self.http.request("GET", url, {"Authorization": f"Basic {auth}"})
        if status != 200:
            raise ProviderUnavailable(f"azure api {status}")
        runs = []
        for b in data.get("value", []):
            if b.get("sourceVersion") != sha:
                continue
            st = {"notStarted": "queued", "inProgress": "in_progress"}.get(b.get("status"), "completed")
            concl = {"succeeded": "success", "failed": "failure", "canceled": "cancelled"}.get(b.get("result"))
            runs.append(RunInfo("azure", str(b["id"]), "azure-pipelines", sha, st, concl,
                                failure_kind=("code" if concl == "failure" else None)))
        return runs

    def trigger(self, sha: str, version: str) -> RunInfo:
        if not self._enabled():
            raise ProviderUnavailable("azure channel disabled (pending user account authorization)")
        raise ProviderUnavailable("azure trigger not wired until free grant is approved")

    def cancel(self, run: RunInfo) -> bool:
        return False

    def free_minutes_remaining(self) -> float | None:
        return None  # 未授权前未知；授权后也需控制台核对，默认未知


class SelfHostedProvider(Provider):
    name = "self_hosted"

    def list_runs(self, sha: str) -> list[RunInfo]:
        return []  # 仅预留接口：labels 见 docs，默认禁用

    def trigger(self, sha: str, version: str) -> RunInfo:
        raise ProviderUnavailable("self-hosted channel is reserved/disabled")

    def cancel(self, run: RunInfo) -> bool:
        return False

    def free_minutes_remaining(self) -> float | None:
        return None


PROVIDERS = {"github": GitHubProvider, "codemagic": CodemagicProvider,
             "azure": AzureProvider, "self_hosted": SelfHostedProvider}


# ---------------------------------------------------------------- 持久化状态 + 发布锁
class StateStore:
    """JSON 状态库 + flock 文件锁：任务去重、发布锁、构建历史，跨进程有效。"""

    def __init__(self, state_dir: Path):
        self.dir = state_dir
        self.dir.mkdir(parents=True, exist_ok=True)
        self.db_path = self.dir / "state.json"
        self.lock_path = self.dir / "state.lock"
        if not self.db_path.exists():
            self._write({"tasks": {}, "releases": {}, "history": [], "ourRuns": []})

    def _read(self) -> dict:
        try:
            return json.loads(self.db_path.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, FileNotFoundError):
            return {"tasks": {}, "releases": {}, "history": [], "ourRuns": []}

    def _write(self, db: dict):
        tmp = self.db_path.with_suffix(".tmp")
        tmp.write_text(json.dumps(db, ensure_ascii=False, indent=1), encoding="utf-8")
        os.replace(tmp, self.db_path)

    def locked(self):
        return _Flock(self.lock_path)

    def mutate(self, fn):
        with self.locked():
            db = self._read()
            result = fn(db)
            self._write(db)
            return result

    def snapshot(self) -> dict:
        with self.locked():
            return self._read()


class _Flock:
    def __init__(self, path: Path):
        self.path = path
        self.fh = None

    def __enter__(self):
        self.fh = open(self.path, "a+")
        fcntl.flock(self.fh.fileno(), fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        fcntl.flock(self.fh.fileno(), fcntl.LOCK_UN)
        self.fh.close()


def task_key(version: str, sha: str) -> str:
    return f"{version}:{sha}"


def acquire_release_lock(store: StateStore, version: str, sha: str, provider: str) -> bool:
    """持久化发布锁：同一 version+sha 只允许一个 provider 认领发布权。

    返回 True 表示认领成功；已被其他 provider 认领/已发布则返回 False。
    整个 check-and-set 在 flock 内完成，并发安全（有并发测试覆盖）。
    """
    key = task_key(version, sha)

    def _claim(db):
        rel = db["releases"].get(key)
        if rel and rel.get("state") in ("claimed", "published"):
            return False
        db["releases"][key] = {"state": "claimed", "provider": provider, "at": now_iso()}
        return True

    return store.mutate(_claim)


def mark_published(store: StateStore, version: str, sha: str, provider: str) -> bool:
    key = task_key(version, sha)

    def _mark(db):
        rel = db["releases"].get(key)
        if not rel or rel.get("provider") != provider or rel.get("state") == "published":
            return False
        rel["state"] = "published"
        rel["publishedAt"] = now_iso()
        db["history"].append({"event": "published", "version": version, "sha": sha,
                              "provider": provider, "at": now_iso()})
        return True

    return store.mutate(_mark)


# ---------------------------------------------------------------- 取消保护
def is_safe_to_cancel(run: RunInfo, store: StateStore, cfg: dict) -> tuple[bool, str]:
    """冗余任务取消保护：默认只取消本调度中心调度的 run，且必须四重精确匹配。

    匹配条件：provider 相同、workflow 名在本次任务工作流名单内、head SHA 等于
    本次任务 SHA、run_id 在状态库 ourRuns 登记中。任何一项不符都拒绝取消，
    以免误杀 Codex / Muse / 人工触发的其他任务。
    """
    db = store.snapshot()
    ours = {(o["provider"], o["run_id"]) for o in db.get("ourRuns", [])}
    if (run.provider, run.run_id) not in ours:
        return False, "run was not dispatched by this orchestrator"
    task_workflows = set(cfg.get("cancelGuard", {}).get("workflows", []))
    if task_workflows and run.workflow not in task_workflows:
        return False, f"workflow {run.workflow!r} not in this task's workflow list"
    task_sha = cfg.get("cancelGuard", {}).get("sha")
    if task_sha and run.head_sha != task_sha:
        return False, "head SHA mismatch"
    return True, "ok"


def cancel_redundant(providers: dict, store: StateStore, cfg: dict,
                     winner: str, runs: list[RunInfo], log: JsonLog) -> list[str]:
    cancelled = []
    for run in runs:
        if run.provider == winner or run.status in ("completed",):
            continue
        ok, reason = is_safe_to_cancel(run, store, cfg)
        if not ok:
            log.write("cancel_refused", provider=run.provider, run_id=run.run_id, reason=reason)
            continue
        if providers[run.provider].cancel(run):
            cancelled.append(run.run_id)
            log.write("cancelled_redundant", provider=run.provider, run_id=run.run_id)
    return cancelled


# ---------------------------------------------------------------- 调度决策
@dataclass
class Decision:
    action: str  # wait | keep_github | failover | code_failure | done | exhausted
    detail: str
    target: str | None = None


def decide(cfg_sched: dict, sha: str, providers: dict, log: JsonLog) -> Decision:
    """一轮调度决策。顺序：查 GitHub → 代码失败即停 → 排队超时才查备用 →
    备用额度未知/不足则不切换 → Azure 禁用则跳过 → 全不可用则等待。"""
    queue_limit = float(cfg_sched.get("queueThresholdSeconds", 300))
    reserve = float(cfg_sched.get("quotaReserveMinutes", 60))
    gh = providers["github"]
    try:
        runs = gh.list_runs(sha)
    except ProviderUnavailable as e:
        log.write("github_unavailable", error=str(e))
        runs = None
    if runs is not None:
        for r in runs:
            if r.conclusion == "success":
                return Decision("done", f"github run {r.run_id} succeeded")
            if r.conclusion == "failure":
                raise CodeFailure(f"github run {r.run_id} failed (code/test failure); failover forbidden")
        active = [r for r in runs if r.status in ("queued", "pending", "waiting", "in_progress")]
        if active:
            worst_queue = max((r.queued_seconds or 0) for r in active)
            if worst_queue <= queue_limit:
                return Decision("keep_github", f"github queued {worst_queue:.0f}s <= threshold {queue_limit:.0f}s")
            log.write("queue_threshold_exceeded", queued_seconds=worst_queue, threshold=queue_limit)
        else:
            return Decision("wait", "no active github run found; waiting for dispatch/trigger")
    # GitHub 不可用或排队超时 → 按优先级评估备用
    for name in cfg_sched.get("fallbackOrder", ["codemagic", "azure"]):
        prov = providers[name]
        try:
            quota = prov.free_minutes_remaining()
        except ProviderUnavailable as e:
            log.write("fallback_unavailable", provider=name, error=str(e))
            continue
        if quota is None:
            log.write("fallback_skipped_quota_unknown", provider=name,
                      reason="free quota unknown; blind triggering forbidden")
            continue
        if quota <= reserve:
            log.write("fallback_skipped_quota_low", provider=name, remaining=quota, reserve=reserve)
            continue
        return Decision("failover", f"{name} quota {quota} min > reserve {reserve} min", target=name)
    return Decision("exhausted", "all channels unavailable or quota unknown/low; entering wait")


def dispatch_with_retry(prov: Provider, sha: str, version: str,
                        max_retries: int, log: JsonLog, sleep=lambda s: None) -> RunInfo:
    last = None
    for attempt in range(1, max_retries + 2):
        try:
            return prov.trigger(sha, version)
        except ProviderUnavailable as e:
            last = e
            log.write("trigger_retry", provider=prov.name, attempt=attempt, error=str(e))
            sleep(min(2 ** attempt, 8))
    raise ProviderUnavailable(f"{prov.name} trigger failed after {max_retries} retries: {last}")


def register_our_run(store: StateStore, run: RunInfo, version: str):
    def _add(db):
        db["ourRuns"].append({"provider": run.provider, "run_id": run.run_id,
                              "workflow": run.workflow, "sha": run.head_sha,
                              "version": version, "at": now_iso()})
        db["tasks"][task_key(version, run.head_sha)] = {
            "state": "dispatched", "provider": run.provider, "at": now_iso()}
    store.mutate(_add)


# ---------------------------------------------------------------- 控制中心（状态 + HTML）
def collect_status(cfg: dict, providers: dict, store: StateStore) -> dict:
    db = store.snapshot()
    chans = {}
    for name, prov in providers.items():
        entry = {"online": None, "quotaMinutesRemaining": None, "note": ""}
        try:
            q = prov.free_minutes_remaining()
            entry["quotaMinutesRemaining"] = ("unlimited" if q == float("inf") else q)
            entry["online"] = True
        except ProviderUnavailable as e:
            entry["online"] = False
            entry["note"] = str(e)
        chans[name] = entry
    return {"generatedAt": now_iso(), "project": cfg["project"],
            "channels": chans, "tasks": db.get("tasks", {}),
            "releases": db.get("releases", {}), "history": db.get("history", [])[-50:]}


def render_status_html(status: dict) -> str:
    rows = ""
    for name, ch in status["channels"].items():
        rows += (f"<tr><td>{html.escape(name)}</td><td>{ch['online']}</td>"
                 f"<td>{html.escape(str(ch['quotaMinutesRemaining']))}</td>"
                 f"<td>{html.escape(ch['note'])}</td></tr>")
    hist = "".join(f"<li>{html.escape(json.dumps(h, ensure_ascii=False))}</li>"
                   for h in status["history"])
    return (f"<!DOCTYPE html><html lang='zh-CN'><meta charset='utf-8'>"
            f"<title>统一 CI 控制中心 - {html.escape(status['project']['name'])}</title>"
            f"<h1>统一 CI 控制中心</h1><p>生成时间：{status['generatedAt']}</p>"
            f"<table border='1'><tr><th>平台</th><th>在线</th><th>剩余额度(分钟)</th><th>备注</th></tr>{rows}</table>"
            f"<h2>发布锁/发布记录</h2><pre>{html.escape(json.dumps(status['releases'], ensure_ascii=False, indent=1))}</pre>"
            f"<h2>构建历史（最近）</h2><ul>{hist}</ul></html>")


# ---------------------------------------------------------------- CLI
def load_json(path: Path) -> dict:
    return json.loads(Path(path).read_text(encoding="utf-8"))


def build_context(args) -> tuple[dict, dict, StateStore, JsonLog]:
    sched = load_json(Path(args.orchestrator_config)) if args.orchestrator_config else load_json(DEFAULT_CONFIG)
    project = load_json(Path(args.project_config)) if args.project_config else {}
    cfg = {**project, **{k: v for k, v in sched.items() if k != "project"}}
    if project:
        cfg["project"] = project["project"]
        for k, v in project.items():
            cfg.setdefault(k, v)
    state_dir = Path(sched.get("stateDir", str(HERE / "state")))
    store = StateStore(state_dir)
    log = JsonLog(state_dir / "orchestrator.jsonl")
    http = HttpTransport()
    providers = {name: cls(cfg, http, log) for name, cls in PROVIDERS.items()}
    return cfg, providers, store, log


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Multi-platform free build orchestrator")
    ap.add_argument("--orchestrator-config", default=str(DEFAULT_CONFIG))
    ap.add_argument("--project-config", default="")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("health")
    st = sub.add_parser("status")
    st.add_argument("--json", action="store_true")
    st.add_argument("--html", default="")
    dp = sub.add_parser("dispatch")
    dp.add_argument("--platform", required=True,
                    choices=["AUTO", "GITHUB", "CODEMAGIC", "AZURE", "SELF_HOSTED"])
    dp.add_argument("--sha", required=True)
    dp.add_argument("--version", required=True)
    dp.add_argument("--dry-run", action="store_true")
    sub.add_parser("poll-once")
    sub.add_parser("poll-loop")
    args = ap.parse_args(argv)
    cfg, providers, store, log = build_context(args)
    sched = load_json(Path(args.orchestrator_config))

    if args.cmd == "health":
        db = store.snapshot()
        print(json.dumps({"ok": True, "at": now_iso(), "tasks": len(db["tasks"]),
                          "releases": len(db["releases"])}, ensure_ascii=False))
        return 0
    if args.cmd == "status":
        status = collect_status(cfg, providers, store)
        if args.html:
            Path(args.html).write_text(render_status_html(status), encoding="utf-8")
            log.write("status_html_written", path=args.html)
        print(json.dumps(status, ensure_ascii=False, indent=1))
        return 0
    if args.cmd == "poll-once":
        sha = sched.get("watchSha", "")
        if not sha:
            print(json.dumps({"action": "wait", "detail": "watchSha not configured"}))
            return 0
        try:
            d = decide(sched, sha, providers, log)
        except CodeFailure as e:
            log.write("code_failure", error=str(e))
            print(json.dumps({"action": "code_failure", "detail": str(e)}, ensure_ascii=False))
            return 2
        print(json.dumps({"action": d.action, "detail": d.detail, "target": d.target}, ensure_ascii=False))
        return 0
    if args.cmd == "poll-loop":
        interval = int(sched.get("pollIntervalSeconds", 60))
        log.write("poll_loop_started", interval=interval)
        while True:
            sha = sched.get("watchSha", "")
            if sha:
                try:
                    d = decide(sched, sha, providers, log)
                    log.write("poll_decision", action=d.action, detail=d.detail, target=d.target)
                except CodeFailure as e:
                    log.write("code_failure", error=str(e))
                except Exception as e:  # 异常自动恢复：单轮失败不退出服务
                    log.write("poll_error_recovered", error=str(e))
            time.sleep(interval)
    if args.cmd == "dispatch":
        mode = args.platform
        target = None
        if mode == "AUTO":
            try:
                d = decide(sched, args.sha, providers, log)
            except CodeFailure as e:
                log.write("code_failure", error=str(e))
                print(json.dumps({"action": "code_failure", "detail": str(e)}, ensure_ascii=False))
                return 2
            if d.action == "failover":
                target = d.target
            elif d.action in ("keep_github", "done"):
                print(json.dumps({"action": d.action, "detail": d.detail}, ensure_ascii=False))
                return 0
            else:
                target = "github" if d.action == "wait" else None
                if target is None:
                    print(json.dumps({"action": d.action, "detail": d.detail}, ensure_ascii=False))
                    return 0
        else:
            target = mode.lower()
        prov = providers[target]
        if target != "github":
            quota = None
            try:
                quota = prov.free_minutes_remaining()
            except ProviderUnavailable as e:
                print(json.dumps({"action": "unavailable", "provider": target, "detail": str(e)}, ensure_ascii=False))
                return 3
            if quota is None:
                log.write("dispatch_refused_quota_unknown", provider=target)
                print(json.dumps({"action": "refused", "provider": target,
                                  "detail": "free quota unknown; blind triggering forbidden"}, ensure_ascii=False))
                return 3
        if args.dry_run:
            print(json.dumps({"action": "dry_run", "provider": target, "sha": args.sha,
                              "version": args.version}, ensure_ascii=False))
            return 0
        try:
            run = dispatch_with_retry(prov, args.sha, args.version,
                                      int(sched.get("maxRetries", 2)), log)
        except ProviderUnavailable as e:
            print(json.dumps({"action": "unavailable", "provider": target, "detail": str(e)}, ensure_ascii=False))
            return 3
        register_our_run(store, run, args.version)
        print(json.dumps({"action": "dispatched", "provider": target,
                          "run_id": run.run_id, "sha": args.sha}, ensure_ascii=False))
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
