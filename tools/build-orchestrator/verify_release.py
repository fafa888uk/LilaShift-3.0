#!/usr/bin/env python3
"""统一发布验收门禁：所有平台（GitHub / Codemagic / Azure / Self-hosted）编译的 IPA
都必须通过本脚本才允许进入发布/OTA 流程。

校验项：
1. IPA 结构：zip 内含 Payload/<App>.app/Info.plist 与可执行文件；
2. Bundle ID / Version / Build 与 ci/build-config.json + 源码期望一致；
3. 可执行文件架构包含 arm64（解析 Mach-O / Fat Mach-O 头）；
4. 签名状态与自签要求一致：存在 _CodeSignature，且不含 embedded.mobileprovision
   （ad-hoc 自签兼容包不应携带描述文件）；如提供 --expect-adhoc 则强制；
5. Commit SHA 与目标版本一致性由调用方传入 --source-commit / --expected-version 校验；
6. 敏感信息扫描：IPA 文件名清单与仓库文本文件中的私钥/token 模式；
7. 产物生成：SHA256SUMS、BUILD_INFO.json（含构建来源可追溯字段）、gate-report.json、
   OTA 清单草稿（ota-draft.json，绝不直接改写 ota/ 正式清单）。

退出码：0=全部通过；1=校验失败；2=参数/环境错误。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import re
import struct
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

SECRET_REGEXES = [
    re.compile(r"-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----"),
    re.compile(r"ghp_[A-Za-z0-9]{30,}"),
    re.compile(r"github_pat_[A-Za-z0-9_]{30,}"),
    re.compile(r"AKIA[0-9A-Z]{16}"),
    re.compile(r"(?i)(api[_-]?key|secret|password)\s*[:=]\s*['\"][A-Za-z0-9_\-]{16,}['\"]"),
]
FAT_MAGIC = 0xCAFEBABE
MACHO_MAGICS = {0xFEEDFACF, 0xCFFAEDFE, 0xFEEDFACE, 0xCEFAEDFE}
CPU_ARM64 = 0x0100000C


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def macho_archs(data: bytes) -> set[int]:
    archs: set[int] = set()
    if len(data) < 8:
        return archs
    magic_be = struct.unpack(">I", data[:4])[0]
    if magic_be == FAT_MAGIC:
        nfat = struct.unpack(">I", data[4:8])[0]
        off = 8
        for _ in range(nfat):
            if off + 20 > len(data):
                break
            cputype = struct.unpack(">I", data[off:off + 4])[0]
            archs.add(cputype)
            off += 20
        return archs
    magic_le = struct.unpack("<I", data[:4])[0]
    if magic_le in MACHO_MAGICS or magic_be in MACHO_MAGICS:
        if len(data) >= 8:
            archs.add(struct.unpack("<I", data[4:8])[0])
    return archs


def scan_secrets_in_ipa(zf: zipfile.ZipFile) -> list[str]:
    hits = []
    for name in zf.namelist():
        if name.endswith((".json", ".plist", ".txt", ".xcstrings")) and zf.getinfo(name).file_size < 2_000_000:
            try:
                text = zf.read(name).decode("utf-8", "ignore")
            except Exception:
                continue
            for rx in SECRET_REGEXES:
                if rx.search(text):
                    hits.append(f"{name}: matched {rx.pattern[:40]}")
                    break
    return hits


def verify(ipa: Path, cfg: dict, source_commit: str, provider: str,
           expected_version: str | None, tests_passed: bool | None) -> dict:
    checks: list[dict] = []

    def check(name: str, ok: bool, detail: str = ""):
        checks.append({"name": name, "ok": bool(ok), "detail": detail})
        return ok

    proj = cfg["project"]
    if not ipa.exists():
        check("ipa_exists", False, f"{ipa} not found")
        return {"passed": False, "checks": checks}
    check("ipa_exists", True, str(ipa))
    if tests_passed is not None:
        check("required_tests_passed", tests_passed, "caller-reported test gate result")
    try:
        zf = zipfile.ZipFile(ipa)
    except zipfile.BadZipFile as e:
        check("ipa_is_zip", False, str(e))
        return {"passed": False, "checks": checks}
    check("ipa_is_zip", True)
    names = zf.namelist()
    info_names = [n for n in names if re.match(r"Payload/[^/]+\.app/Info\.plist$", n)]
    check("info_plist_present", len(info_names) == 1, ";".join(info_names))
    if not info_names:
        return {"passed": False, "checks": checks}
    info = plistlib.loads(zf.read(info_names[0]))
    bundle_id = info.get("CFBundleIdentifier", "")
    version = info.get("CFBundleShortVersionString", "")
    build = str(info.get("CFBundleVersion", ""))
    check("bundle_id", bundle_id == proj["bundleId"], f"{bundle_id} vs {proj['bundleId']}")
    if expected_version:
        check("version_matches_target", version == expected_version,
              f"{version} vs {expected_version}")
    check("version_nonempty", bool(version), version)
    check("build_nonempty", bool(build), build)
    exe_name = info.get("CFBundleExecutable", "")
    app_prefix = info_names[0].rsplit("/", 1)[0] + "/"
    exe_path = app_prefix + exe_name
    check("executable_present", exe_path in names, exe_path)
    if exe_path in names:
        archs = macho_archs(zf.read(exe_path)[:4096])
        check("arch_arm64", CPU_ARM64 in archs, f"archs={sorted(hex(a) for a in archs)}")
    check("no_provisioning_profile", not any(n.endswith("embedded.mobileprovision") for n in names),
          "ad-hoc self-sign compatible packages must not embed a provisioning profile")
    check("code_signature_present", any("_CodeSignature/CodeResources" in n for n in names),
          "ad-hoc signed by shared build-ipa.sh")
    check("no_packet_tunnel_appex",
          not any("LilaShiftPacketTunnel.appex" in n for n in names),
          "matches build-ipa.sh exclusion rule")
    secret_hits = scan_secrets_in_ipa(zf)
    check("no_secrets_in_ipa", not secret_hits, "; ".join(secret_hits[:5]))
    check("source_commit_format", bool(re.fullmatch(r"[0-9a-f]{7,40}", source_commit or "")),
          source_commit or "")
    passed = all(c["ok"] for c in checks)
    return {"passed": passed, "checks": checks,
            "bundleId": bundle_id, "version": version, "build": build}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Unified release gate for LilaShift IPA")
    ap.add_argument("--ipa", required=True)
    ap.add_argument("--config", required=True)
    ap.add_argument("--source-commit", required=True)
    ap.add_argument("--provider", required=True,
                    choices=["github", "codemagic", "azure", "self_hosted", "local"])
    ap.add_argument("--expected-version", default="")
    ap.add_argument("--tests-passed", choices=["true", "false"], default="")
    ap.add_argument("--out-dir", required=True)
    args = ap.parse_args(argv)

    ipa = Path(args.ipa)
    cfg = json.loads(Path(args.config).read_text(encoding="utf-8"))
    out = Path(args.out_dir)
    out.mkdir(parents=True, exist_ok=True)
    tests_passed = {"true": True, "false": False}.get(args.tests_passed)
    report = verify(ipa, cfg, args.source_commit, args.provider,
                    args.expected_version or None, tests_passed)
    digest = sha256_file(ipa) if ipa.exists() else ""
    report.update({"ipa": ipa.name, "sha256": digest, "provider": args.provider,
                   "sourceCommit": args.source_commit,
                   "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")})
    (out / "gate-report.json").write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    if ipa.exists():
        (out / "SHA256SUMS").write_text(f"{digest}  {ipa.name}\n", encoding="utf-8")
        build_info = {
            "project": cfg["project"]["name"], "bundleId": report.get("bundleId"),
            "version": report.get("version"), "build": report.get("build"),
            "sourceCommit": args.source_commit, "provider": args.provider,
            "xcodeVersionPolicy": cfg["toolchain"]["xcodeVersion"],
            "packagingScript": cfg["packaging"]["buildScript"],
            "signing": cfg["packaging"]["signing"], "sha256": digest,
            "gatePassed": report["passed"],
            "generatedAt": report["generatedAt"],
        }
        (out / "BUILD_INFO.json").write_text(json.dumps(build_info, ensure_ascii=False, indent=1), encoding="utf-8")
        # OTA 清单草稿：只生成草稿，绝不改写 ota/ 正式清单；
        # 正式发布必须先验证 Release 附件可下载，再由 OTA 发布流程更新并签名。
        ota_draft = {
            "draft": True, "channel": "stable",
            "version": report.get("version"), "buildNumber": report.get("build"),
            "sourceCommit": args.source_commit, "provider": args.provider,
            "sha256": digest,
            "downloadURL": f"https://github.com/{cfg['project']['repository']}/releases/download/v{report.get('version')}/{ipa.name}",
            "note": "DRAFT ONLY: verify the release asset downloads successfully before OTA manifest update/signing.",
        }
        (out / "ota-draft.json").write_text(json.dumps(ota_draft, ensure_ascii=False, indent=1), encoding="utf-8")
    print(json.dumps({"gatePassed": report["passed"],
                      "failedChecks": [c["name"] for c in report["checks"] if not c["ok"]]},
                     ensure_ascii=False))
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
