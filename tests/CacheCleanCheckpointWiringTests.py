# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for scan checkpoint recovery (W-23):
results persist across launches with a measurement timestamp,
pull-to-refresh rescans, an unfinished scan resumes across
page switches / backgrounding / a system kill from a ~1 s
checkpoint, and restored results are never pre-selected.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHECKPOINT = ROOT / "LilaShift" / "CacheCleanCheckpoint.swift"
VIEW = ROOT / "LilaShift" / "CacheCleanView.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"


def read(path):
    return path.read_text(encoding="utf-8")


class CacheCleanCheckpointWiringTests(unittest.TestCase):
    def test_checkpoint_model_and_store(self):
        source = read(CHECKPOINT)
        self.assertIn("struct CacheCleanScanCheckpoint: Codable", source)
        self.assertIn("var updatedAt: Date", source)
        self.assertIn("var isResumable: Bool", source)
        self.assertIn("enum CacheCleanCheckpointStore", source)
        # Atomic writes: a kill mid-write keeps the old file.
        self.assertIn("options: .atomic", source)
        self.assertIn("CacheCleanScanCheckpoint.json", source)

    def test_checkpoint_cadence_is_about_one_second(self):
        source = read(CHECKPOINT)
        self.assertIn("static let interval: TimeInterval = 1.0", source)
        self.assertIn("struct CacheCleanCheckpointWriter", source)
        self.assertIn("mutating func shouldWrite(now: Date, force: Bool", source)

    def test_view_restores_and_resumes(self):
        view = read(VIEW)
        self.assertIn("private func restoreCheckpoint()", view)
        self.assertIn("CacheCleanCheckpointStore.load()", view)
        self.assertIn('L("Scan restored from the last session (measured %@).")', view)
        self.assertIn('L("Resume scan")', view)
        # Foreground return resumes an unfinished scan.
        self.assertIn(".onChange(of: scenePhase)", view)
        self.assertIn("scanResumable, !isWorking", view)
        # Pull-to-refresh rescans from the top.
        self.assertIn(".refreshable", view)

    def test_restored_results_are_not_preselected(self):
        view = read(VIEW)
        restore = view.split("private func restoreCheckpoint()")[1]
        restore = restore.split("private func writeCheckpoint")[0]
        self.assertIn("selection = CacheCleanSelection.selectNone()", restore)
        self.assertNotIn("selection.insert", restore)

    def test_scan_writes_checkpoints_continuously(self):
        view = read(VIEW)
        self.assertIn("writeCheckpoint()", view)
        self.assertIn("writeCheckpoint(force: true)", view)
        self.assertIn("private func writeCheckpoint(force: Bool", view)
        self.assertIn("CacheCleanCheckpointStore.save(checkpoint)", view)

    def test_notices(self):
        self.assertIn("CacheCleanCheckpoint.swift", read(NOTICES))


if __name__ == "__main__":
    unittest.main()
