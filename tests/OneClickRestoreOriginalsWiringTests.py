# SPDX-License-Identifier: GPL-3.0-only
"""Wiring pins for one-click restore original-value write-back.

Full-source audit 2026-12-26 item 8 / roadmap batch 1 item 5:
thermal and OTA-block restore used to call setXDisabled(false),
whose "off" deletes the keys LilaShift wrote — a key that
predated LilaShift with a different value was deleted instead
of restored, and a one-of-two-paths OTA result reported as a
blanket success. Commit 7923840 added the real write-back;
these checks pin the semantics so a merge cannot regress to
delete-as-restore or blanket-success reporting.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class OneClickRestoreOriginalsWiringTests(unittest.TestCase):
    def test_store_restores_recorded_originals_not_key_deletion(self):
        tweaks = read("GestaltX/SystemTweaksView.swift")
        self.assertIn("static func restoreThermalOriginal() throws -> OriginalRestore", tweaks)
        self.assertIn("static func restoreOTAOriginal() throws", tweaks)
        # Recorded originals come from the first-write backup
        # record and are written back through apply().
        self.assertIn('backupRecord("thermal.plist")', tweaks)
        self.assertIn('backupRecord("ota-\\(index).plist")', tweaks)
        self.assertIn("case wroteBackOriginals", tweaks)
        self.assertIn("case deletedKeysFallback", tweaks)
        # OTA restore reports per-path counts so partial results
        # stay partial.
        self.assertIn("(restored: Int, fallback: Int, failed: Int)", tweaks)

    def test_one_click_restore_uses_original_paths_and_reports_partial(self):
        restore = read("GestaltX/OneClickRestore.swift")
        self.assertIn("SystemTweaksStore.restoreThermalOriginal()", restore)
        self.assertIn("SystemTweaksStore.restoreOTAOriginal()", restore)
        # The restore cases must not fall back to the delete-key
        # toggles.
        thermal_case = restore.split('case "thermal":', 1)[1].split('case "otaBlock":', 1)[0]
        self.assertNotIn("setThermalDisabled(false)", thermal_case)
        ota_case = restore.split('case "otaBlock":', 1)[1].split('case "duo":', 1)[0]
        self.assertNotIn("setOTADisabled(false)", ota_case)
        # Partial OTA results are reported as partial.
        self.assertIn("部分完成", restore)
        self.assertIn("个文件无原值备份、已删键兜底", restore)


if __name__ == "__main__":
    unittest.main()
