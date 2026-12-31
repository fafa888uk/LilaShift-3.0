# SPDX-License-Identifier: GPL-3.0-only
"""Line I1 group 5 (T-19/T-17/2-48/2-29) wiring."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
GX = ROOT / "LilaShift"


def read(name):
    return (GX / name).read_text(encoding="utf-8")


class LineI1Group5WiringTests(unittest.TestCase):
    def test_t19_altgallery_source_seeded(self):
        src = read("AppStore/AppSourceCenter.swift")
        self.assertIn("bebound/AltGallery", src)
        self.assertIn("all-apps.json", src)

    def test_t17_full_package_shape_and_verification(self):
        src = read("FullBackupPackage.swift")
        for token in ["lilashift.fullbackup", "manifest.json",
                      "gestalt-backups/", "static func build()",
                      "static func verify(packageAt url",
                      "static func extractForRestore",
                      "FullBackupPackageView"]:
            self.assertIn(token, src)
        # Own data only: no cross-app container reads in the packer.
        self.assertNotIn("FunContainers", src)
        self.assertNotIn("scanContainers", src)

    def test_248_dual_vault_status_and_mirror(self):
        src = read("DualVaultBackup.swift")
        for token in ["systemVaultStatus()", "ensureSystemVaultMirror()",
                      "DualVaultBackupView", "redundant"]:
            self.assertIn(token, src)
        doc = read("GestaltDocument.swift")
        self.assertIn("func systemVaultStatus()", doc)
        self.assertIn("func ensureSystemVaultMirror()", doc)

    def test_229_layout_switch_completion(self):
        src = read("FunTools/HomeLayoutBackup.swift")
        for token in ["pageCount", "dockCount", "layoutCounts(iconData:",
                      "isCurrentLayout", "currentSlotIDs",
                      "LayoutSlotListing"]:
            self.assertIn(token, src)

    def test_entries_wired_in_backups_page(self):
        src = read("BackupsViews.swift")
        self.assertIn("FullBackupPackageView()", src)
        self.assertIn("DualVaultBackupView()", src)


if __name__ == "__main__":
    unittest.main()
