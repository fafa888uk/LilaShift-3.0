# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for roadmap items 3 and 6 (2026-12-26).

Item 3 — glass probe fallback: the Douyin probe must close
with a per-form verdict (sqlite vs rocksdb, classified miss
reasons), and Xiaohongshu must have a read-only probe that
reports both config forms in its container separately
(iOS has ONE Xiaohongshu bundle — com.xingin.discover —
for the mainland and rednote editions alike; the probe
must not invent a second bundle).

Item 6 — Siri LLM page dead switch: the page must not carry
a toggle whose stored value nothing reads. The model /
base URL / key controls stay because they feed the live
connection test, the copy buttons and the Keychain.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APPGLASS = ROOT / "GestaltX" / "Facet" / "AppGlass"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class ProbeVerdictModelTests(unittest.TestCase):
    def test_verdict_model_exists_with_classified_misses(self):
        probe = (APPGLASS / "AppGlassProbe.swift").read_text(encoding="utf-8")
        for case in ("notInstalled", "containerUnreachable",
                     "configFormAbsent", "glassKeysAbsent", "parseFailed"):
            self.assertIn("case " + case, probe)
        self.assertIn("GlassProbeVerdict", probe)
        self.assertIn("未做任何写入", probe)
        # The one-bundle fact must be recorded, not a fake
        # second bundle for a "domestic edition".
        self.assertIn("741292507", probe)
        self.assertIn("com.xingin.discover", probe)

    def test_no_invented_second_xhs_bundle_anywhere(self):
        for path in APPGLASS.rglob("*.swift"):
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("com.xingin.rednote", text, str(path))
            self.assertNotIn("com.xingin.xhs", text, str(path))


class DouyinProbeVerdictTests(unittest.TestCase):
    def test_probe_closes_with_dual_form_verdict(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        self.assertIn("GlassProbeVerdict.lines(", store)
        self.assertIn("forms: outcome.forms", store)
        self.assertIn("sqlite（UnifyStorage.sqlite）", store)
        self.assertIn("rocksdb（AWEStorage/rocksdb）", store)

    def test_rocksdb_probe_reports_presence(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        self.assertIn("(hits: Int, present: Bool)", store)
        self.assertIn("return (0, false)", store)
        self.assertIn("return (hits, true)", store)

    def test_sqlite_failure_still_probes_rocksdb(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        # Both early-return branches (read failure / file
        # missing) must run the rocksdb scan before returning.
        self.assertEqual(
            store.count("let rocks = probeRocksDBV4(storage: storage, lines: &lines)"),
            2)


class XHSProbeTests(unittest.TestCase):
    def test_probe_xhs_exists_and_is_read_only_in_shape(self):
        store = (APPGLASS / "AppGlassStore.swift").read_text(encoding="utf-8")
        self.assertIn("static func probeXHS() -> String", store)
        self.assertIn("ZBXHSStore.inspect", store)
        self.assertIn("NowVersionHasLaunchedOnce", store)
        self.assertIn("configCenter（JSON + MMKV v3）", store)
        self.assertIn("偏好 plist（com.xingin.discover.plist）", store)

    def test_probe_xhs_wired_into_view(self):
        view = (APPGLASS / "AppGlassView.swift").read_text(encoding="utf-8")
        self.assertIn("func probeXHS()", view)
        self.assertIn("model.probeXHS()", view)
        self.assertIn("xhsProbeReport", view)
        self.assertIn("AppGlassStore.probeXHS()", view)


class SiriLLMDeadSwitchTests(unittest.TestCase):
    def test_dead_enabled_toggle_removed(self):
        view = read("GestaltX/SiriLLMView.swift")
        self.assertNotIn('Toggle(LilaCopy.localized("开启 Siri 大模型"', view)
        self.assertNotIn('@AppStorage("siriLLM.enabled")', view)
        # Nothing else may read the orphaned key either.
        for path in (ROOT / "GestaltX").rglob("*.swift"):
            self.assertNotIn("siriLLM.enabled",
                             path.read_text(encoding="utf-8"), str(path))

    def test_real_controls_kept_and_honest_note_present(self):
        view = read("GestaltX/SiriLLMView.swift")
        # Real paths: Keychain storage, live test, copy buttons.
        self.assertIn("SiriLLMKeychain.save", view)
        self.assertIn("SiriLLMKeychain.load", view)
        self.assertIn('"/models"', view)
        self.assertIn('@AppStorage("siriLLM.model")', view)
        self.assertIn('@AppStorage("siriLLM.baseURL")', view)
        # The page must say plainly there is no in-app switch
        # and where the real on-switch lives.
        self.assertIn("没有总开关", view)
        self.assertIn("千问面板", view)


if __name__ == "__main__":
    unittest.main()
