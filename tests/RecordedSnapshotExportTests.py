# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the recorded-snapshot export in CI.

The snapshot suites (DashboardV3SnapshotTests, ViewSnapshotTests) run
with record: .missing, so a run that meets a missing reference writes
the new PNG into the CI clone's tests/__Snapshots__ and fails that
case. Build #36 recorded 20 references that way, but codemagic.yaml
only published ci-evidence text/log/json/zip files, so the recordings
died with the build machine. The step-7 script now zips the PNGs git
sees as created or changed under tests/__Snapshots__ into
ci-evidence/recorded-snapshots.zip (already covered by the published
ci-evidence/*.zip artifact glob) before the step exits on the test
failure. These checks pin that export so a merge cannot silently drop
it again.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
YAML = ROOT / "codemagic.yaml"


class RecordedSnapshotExportTests(unittest.TestCase):
    def test_step7_exports_recorded_snapshots_before_exiting(self):
        text = YAML.read_text(encoding="utf-8")
        self.assertIn("recorded-snapshots.zip", text)
        self.assertIn("git status --porcelain -- tests/__Snapshots__", text)
        export_at = text.index("recorded-snapshots.zip")
        exit_at = text.index('if [ "$test_exit" -ne 0 ]; then exit "$test_exit"; fi')
        self.assertLess(export_at, exit_at)

    def test_zip_artifact_glob_is_published(self):
        text = YAML.read_text(encoding="utf-8")
        self.assertIn("- $CM_BUILD_DIR/ci-evidence/*.zip", text)


if __name__ == "__main__":
    unittest.main()
