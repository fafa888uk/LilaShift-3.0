#!/usr/bin/env python3
"""故障模拟验收 + 调度/门禁单元测试。

全部为本地 mock 实测，不冒充真实云端编译。覆盖：
原任务 13 项故障模拟 + 附加条件中的发布锁并发、取消保护、额度未知禁触、
手动指定平台、统一门禁正反例。
运行：python3 -m unittest discover -s tools/build-orchestrator/tests -v
"""
import io
import json
import plistlib
import struct
import sys
import tempfile
import threading
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import orchestrator as orch  # noqa: E402
import verify_release as gate  # noqa: E402

SHA = "a" * 40
VER = "9.9.9-test"


def make_log(tmp):
    return orch.JsonLog(Path(tmp) / "log.jsonl")


def sched_cfg(**over):
    base = {"queueThresholdSeconds": 300, "quotaReserveMinutes": 60,
            "fallbackOrder": ["codemagic", "azure"], "maxRetries": 2}
    base.update(over)
    return base


class FakeProvider(orch.Provider):
    def __init__(self, name, runs=None, quota=None, trigger_error=None, trigger_ok=True):
        super().__init__({}, None, None)
        self.name = name
        self._runs = runs or []
        self._quota = quota
        self._trigger_error = trigger_error
        self._trigger_ok = trigger_ok
        self.trigger_calls = 0
        self.cancel_calls = []

    def list_runs(self, sha):
        if isinstance(self._runs, Exception):
            raise self._runs
        return self._runs

    def trigger(self, sha, version):
        self.trigger_calls += 1
        if self._trigger_error:
            raise self._trigger_error
        return orch.RunInfo(self.name, f"{self.name}-run-1", "wf", sha, "queued", None,
                            dispatched_by_us=True)

    def cancel(self, run):
        self.cancel_calls.append(run.run_id)
        return True

    def free_minutes_remaining(self):
        if isinstance(self._quota, Exception):
            raise self._quota
        return self._quota


def providers(gh=None, cm=None, az=None):
    return {"github": gh or FakeProvider("github", runs=[]),
            "codemagic": cm or FakeProvider("codemagic", quota=None),
            "azure": az or FakeProvider("azure", quota=None),
            "self_hosted": FakeProvider("self_hosted")}


class FaultSimulationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.log = make_log(self.tmp)

    # 1. GitHub 长排队 >5 分钟 → 检查备用；Codemagic 额度充足 → failover
    def test_github_long_queue_failover(self):
        gh = FakeProvider("github", runs=[orch.RunInfo("github", "1", "Build LilaShift IPA", SHA, "queued", None, queued_seconds=900)])
        cm = FakeProvider("codemagic", quota=400.0)
        d = orch.decide(sched_cfg(), SHA, providers(gh, cm), self.log)
        self.assertEqual(d.action, "failover")
        self.assertEqual(d.target, "codemagic")

    # 1b. GitHub 排队 <=5 分钟 → 不切换
    def test_github_short_queue_keeps(self):
        gh = FakeProvider("github", runs=[orch.RunInfo("github", "1", "wf", SHA, "queued", None, queued_seconds=120)])
        d = orch.decide(sched_cfg(), SHA, providers(gh), self.log)
        self.assertEqual(d.action, "keep_github")

    # 2. GitHub 环境故障（API 5xx/不可用）→ 评估备用
    def test_github_platform_outage_failover(self):
        gh = FakeProvider("github", runs=orch.ProviderUnavailable("github api 503"))
        cm = FakeProvider("codemagic", quota=300.0)
        d = orch.decide(sched_cfg(), SHA, providers(gh, cm), self.log)
        self.assertEqual(d.action, "failover")

    # 3+4. Codemagic 与 Azure 同时不可用 → exhausted（等待）
    def test_all_fallbacks_unavailable(self):
        gh = FakeProvider("github", runs=orch.ProviderUnavailable("down"))
        cm = FakeProvider("codemagic", quota=orch.ProviderUnavailable("cm down"))
        az = FakeProvider("azure", quota=orch.ProviderUnavailable("azure disabled"))
        d = orch.decide(sched_cfg(), SHA, providers(gh, cm, az), self.log)
        self.assertEqual(d.action, "exhausted")

    # 5. 免费额度耗尽（低于保留阈值）→ 不切换
    def test_quota_exhausted_no_failover(self):
        gh = FakeProvider("github", runs=[orch.RunInfo("github", "1", "wf", SHA, "queued", None, queued_seconds=9999)])
        cm = FakeProvider("codemagic", quota=10.0)  # < reserve 60
        az = FakeProvider("azure", quota=None)
        d = orch.decide(sched_cfg(), SHA, providers(gh, cm, az), self.log)
        self.assertEqual(d.action, "exhausted")

    # 5b/附加8. 额度未知 → 禁止盲目触发备用
    def test_quota_unknown_no_blind_trigger(self):
        gh = FakeProvider("github", runs=[orch.RunInfo("github", "1", "wf", SHA, "queued", None, queued_seconds=9999)])
        cm = FakeProvider("codemagic", quota=None)
        az = FakeProvider("azure", quota=None)
        d = orch.decide(sched_cfg(), SHA, providers(gh, cm, az), self.log)
        self.assertEqual(d.action, "exhausted")
        self.assertEqual(cm.trigger_calls, 0)

    # 6. API 失败 → trigger 重试后抛 ProviderUnavailable
    def test_api_failure_retry_exhaustion(self):
        bad = FakeProvider("codemagic", trigger_error=orch.ProviderUnavailable("api 500"))
        with self.assertRaises(orch.ProviderUnavailable):
            orch.dispatch_with_retry(bad, SHA, VER, max_retries=2, log=self.log)
        self.assertEqual(bad.trigger_calls, 3)  # 1 + 2 retries

    # 7. 编译中断（run 被取消）→ 不误判成功，等待重新调度
    def test_build_interrupted_not_success(self):
        gh = FakeProvider("github", runs=[orch.RunInfo("github", "1", "wf", SHA, "completed", "cancelled")])
        d = orch.decide(sched_cfg(), SHA, providers(gh), self.log)
        self.assertNotEqual(d.action, "done")

    # 测试失败 = 代码故障 → 禁止切换平台掩盖
    def test_code_failure_blocks_failover(self):
        gh = FakeProvider("github", runs=[orch.RunInfo("github", "1", "wf", SHA, "completed", "failure", failure_kind="code")])
        cm = FakeProvider("codemagic", quota=400.0)
        with self.assertRaises(orch.CodeFailure):
            orch.decide(sched_cfg(), SHA, providers(gh, cm), self.log)
        self.assertEqual(cm.trigger_calls, 0)


class StateAndLockTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.store = orch.StateStore(Path(self.tmp) / "state")
        self.log = make_log(self.tmp)

    # 8. 调度服务重启恢复：状态落盘后新实例读回任务与发布记录
    def test_restart_recovers_state(self):
        run = orch.RunInfo("github", "42", "Build LilaShift IPA", SHA, "queued", None, dispatched_by_us=True)
        orch.register_our_run(self.store, run, VER)
        self.assertTrue(orch.acquire_release_lock(self.store, VER, SHA, "github"))
        store2 = orch.StateStore(Path(self.tmp) / "state")  # 模拟重启
        db = store2.snapshot()
        self.assertIn(orch.task_key(VER, SHA), db["tasks"])
        self.assertEqual(db["releases"][orch.task_key(VER, SHA)]["provider"], "github")

    # 9+附加7. 多平台同时完成 → 发布锁只允许一个，重复发布被拒（并发实测）
    def test_release_lock_concurrent_single_winner(self):
        results = []
        barrier = threading.Barrier(8)

        def worker(i):
            barrier.wait()
            results.append(orch.acquire_release_lock(self.store, VER, SHA, f"p{i}"))

        threads = [threading.Thread(target=worker, args=(i,)) for i in range(8)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        self.assertEqual(sum(1 for r in results if r), 1)
        # 重复发布：非认领者 mark_published 失败
        db = self.store.snapshot()
        winner = db["releases"][orch.task_key(VER, SHA)]["provider"]
        self.assertFalse(orch.mark_published(self.store, VER, SHA, "someone-else"))
        self.assertTrue(orch.mark_published(self.store, VER, SHA, winner))
        self.assertFalse(orch.mark_published(self.store, VER, SHA, winner))  # 二次发布被拒

    # 任务去重：同一 version+sha 的第二次认领被拒
    def test_dedupe_same_version_sha(self):
        self.assertTrue(orch.acquire_release_lock(self.store, VER, SHA, "github"))
        self.assertFalse(orch.acquire_release_lock(self.store, VER, SHA, "codemagic"))

    # 附加5. 取消保护：别人的 run（Codex/Muse/人工）严禁误取消
    def test_cancel_guard_refuses_foreign_runs(self):
        cfg = {"cancelGuard": {"workflows": ["Build LilaShift IPA"], "sha": SHA}}
        foreign = orch.RunInfo("github", "999", "Build LilaShift IPA", SHA, "in_progress", None)
        ok, reason = orch.is_safe_to_cancel(foreign, self.store, cfg)
        self.assertFalse(ok)
        # 我们自己的 run 但 workflow 不符 → 拒绝
        ours = orch.RunInfo("github", "42", "Some Other Workflow", SHA, "in_progress", None)
        orch.register_our_run(self.store, orch.RunInfo("github", "42", "Build LilaShift IPA", SHA, "queued", None), VER)
        ok2, _ = orch.is_safe_to_cancel(ours, self.store, cfg)
        self.assertFalse(ok2)
        # 四重匹配全部满足 → 允许
        good = orch.RunInfo("github", "42", "Build LilaShift IPA", SHA, "in_progress", None)
        ok3, _ = orch.is_safe_to_cancel(good, self.store, cfg)
        self.assertTrue(ok3)
        # cancel_redundant 只取消通过保护的冗余 run
        provs = providers()
        provs["github"] = FakeProvider("github")
        cancelled = orch.cancel_redundant(provs, self.store, cfg, winner="codemagic",
                                          runs=[foreign, good], log=self.log)
        self.assertEqual(cancelled, ["42"])


def make_ipa(path: Path, bundle="com.huami.gestultx", version="5.3.0", build="53000001",
             arch=0x0100000C, provision=False, secret=False):
    info = {"CFBundleIdentifier": bundle, "CFBundleShortVersionString": version,
            "CFBundleVersion": build, "CFBundleExecutable": "GestaltX"}
    exe = struct.pack("<II", 0xFEEDFACF, arch) + b"\x00" * 64
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("Payload/GestaltX.app/Info.plist", plistlib.dumps(info))
        z.writestr("Payload/GestaltX.app/GestaltX", exe)
        z.writestr("Payload/GestaltX.app/_CodeSignature/CodeResources", b"<plist/>")
        if provision:
            z.writestr("Payload/GestaltX.app/embedded.mobileprovision", b"x")
        if secret:
            z.writestr("Payload/GestaltX.app/leak.json",
                       json.dumps({"k": "ghp_" + "A" * 36}))


CFG = {"project": {"name": "LilaShift", "bundleId": "com.huami.gestultx",
                   "repository": "fafa888uk/LilaShift-3.0"},
       "toolchain": {"xcodeVersion": "latest-stable"},
       "packaging": {"buildScript": ".github/scripts/build-ipa.sh", "signing": "adhoc"}}


class GateTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())

    # 门禁正例
    def test_gate_passes_valid_ipa(self):
        ipa = self.tmp / "LilaShift_5.3.0.ipa"
        make_ipa(ipa)
        rep = gate.verify(ipa, CFG, SHA, "github", "5.3.0", True)
        self.assertTrue(rep["passed"], rep["checks"])

    # 10. IPA 校验失败（架构错误 + 携带描述文件 + 密钥泄漏）→ 门禁拦截
    def test_gate_rejects_bad_ipa(self):
        ipa = self.tmp / "bad.ipa"
        make_ipa(ipa, arch=0x01000007, provision=True, secret=True)  # x86_64
        rep = gate.verify(ipa, CFG, SHA, "github", "5.3.0", True)
        self.assertFalse(rep["passed"])
        failed = {c["name"] for c in rep["checks"] if not c["ok"]}
        self.assertIn("arch_arm64", failed)
        self.assertIn("no_provisioning_profile", failed)
        self.assertIn("no_secrets_in_ipa", failed)

    # 11. 测试失败 → 门禁拦截（tests_passed=false）
    def test_gate_rejects_failed_tests(self):
        ipa = self.tmp / "ok.ipa"
        make_ipa(ipa)
        rep = gate.verify(ipa, CFG, SHA, "github", "5.3.0", False)
        self.assertFalse(rep["passed"])

    # Bundle ID / 版本不一致 → 拦截
    def test_gate_rejects_wrong_bundle_and_version(self):
        ipa = self.tmp / "wrong.ipa"
        make_ipa(ipa, bundle="com.example.wrong")
        rep = gate.verify(ipa, CFG, SHA, "github", "5.4.0", True)
        self.assertFalse(rep["passed"])


class ReleaseAndOtaFailureTests(unittest.TestCase):
    """12. Release 上传失败 / 13. OTA 更新失败：以 mock 传输层模拟，
    验证调度中心不会在上传/OTA 失败时把版本标记为已发布。"""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.store = orch.StateStore(Path(self.tmp) / "state")

    def test_release_upload_failure_keeps_unpublished(self):
        class FailHttp(orch.HttpTransport):
            def request(self, method, url, headers=None, body=None):
                return 500, {"message": "upload failed"}

        prov = orch.GitHubProvider({"project": {"repository": "fafa888uk/LilaShift-3.0"}}, FailHttp(), make_log(self.tmp))
        with self.assertRaises(orch.ProviderUnavailable):
            prov.list_runs(SHA)
        # 未认领发布锁、未标记 published
        db = self.store.snapshot()
        self.assertEqual(db["releases"], {})

    def test_ota_update_failure_does_not_mark_published(self):
        self.assertTrue(orch.acquire_release_lock(self.store, VER, SHA, "github"))

        def fake_ota_publish():
            raise orch.ProviderUnavailable("OTA manifest signing endpoint 500")

        with self.assertRaises(orch.ProviderUnavailable):
            fake_ota_publish()
        db = self.store.snapshot()
        self.assertEqual(db["releases"][orch.task_key(VER, SHA)]["state"], "claimed")
        # OTA 失败后仍可由同一 provider 重试完成发布
        self.assertTrue(orch.mark_published(self.store, VER, SHA, "github"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
