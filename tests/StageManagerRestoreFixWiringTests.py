# SPDX-License-Identifier: GPL-3.0-or-later
"""Static wiring checks for the Stage Manager restore fix.

Pins:
- the unified restore resolution lives on DocumentSnapshot
  (recorded originals first, verified factory fallback for the
  marker, factory absence for unrecorded keys) and never falls
  back to the live value;
- Capability.apply routes only the stageManager Disable
  through that resolution, leaving `originalValue`'s fallback
  in place for every other capability;
- GestaltManager's Disable staging and restoreCapability both
  go through the marker resolution, canRestore stays available
  for a no-record enabled device, and the restore result text
  distinguishes recorded originals from factory defaults;
- the Swift regression suite exists, is registered in the
  project, and the new result/failure strings are catalogued.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MEDUSA = ROOT / "LilaShift" / "MedusaIPadOS.swift"
CAPABILITIES = ROOT / "LilaShift" / "Capabilities.swift"
MANAGER = ROOT / "LilaShift" / "GestaltManager.swift"
SWIFT_TESTS = ROOT / "tests" / "StageManagerRestoreFixTests.swift"
PBXPROJ = ROOT / "LilaShift.xcodeproj" / "project.pbxproj"
CATALOG = ROOT / "LilaShift" / "Localizable.xcstrings"


def read(path):
    return path.read_text(encoding="utf-8")


class StageManagerRestoreFixWiringTests(unittest.TestCase):
    def test_resolution_lives_on_snapshot(self):
        medusa = read(MEDUSA)
        self.assertIn("func stageManagerRestoredValue(for key: String) -> Any?", medusa)
        self.assertIn("func restoreStageManagerMarker(in document: inout GestaltDocument) throws -> Bool", medusa)
        self.assertIn("var deviceIsIPhoneClass: Bool", medusa)
        self.assertIn("var stageManagerKeyRestoreUsesFactoryDefaults: Bool", medusa)
        # The factory marker write is verified by reading back.
        self.assertIn("try document.setMedusaMarker(false)", medusa)
        self.assertIn("guard document.medusaMarkerValue() == false else", medusa)

    def test_apply_scopes_resolution_to_stage_manager(self):
        capabilities = read(CAPABILITIES)
        self.assertIn('if id == "stageManager"', capabilities)
        self.assertIn("document.set(snapshot.stageManagerRestoredValue(for: key), for: key)", capabilities)
        # The shared fallback stays for the other capabilities.
        self.assertIn("document.set(snapshot.originalValue(for: key), for: key)", capabilities)

    def test_manager_paths_use_the_resolution(self):
        manager = read(MANAGER)
        self.assertIn("try snapshot.restoreStageManagerMarker(in: &document)", manager)
        self.assertIn("if try before.restoreStageManagerMarker(in: &restored)", manager)
        self.assertIn("snapshot.deviceIsIPhoneClass", manager)
        self.assertIn("snapshot.stageManagerRestoredValue(for: key), working.extra[key]", manager)
        # The old silent skip (marker left at its live value when
        # no original was recorded) must not come back.
        self.assertNotIn("With no recorded\n                // original the marker is left at its live value", manager)
        self.assertNotIn("never a guessed class", manager)

    def test_result_text_distinguishes_factory(self):
        manager = read(MANAGER)
        self.assertIn('"Factory default values restored."', manager)
        self.assertIn("restoreResultText", manager)

    def test_swift_suite_registered(self):
        self.assertTrue(SWIFT_TESTS.exists())
        tests = read(SWIFT_TESTS)
        for name in ("testDisablePathRestoresAllEightItems",
                     "testRestorePathRestoresAllEightItems",
                     "testLegacyUserFactoryRestore",
                     "testRestoreFailsOpenlyWhenMarkerUnlocatable",
                     "testRestoreFailsOpenlyForIPadClassDevice"):
            self.assertIn(name, tests)
        self.assertIn("StageManagerRestoreFixTests.swift", read(PBXPROJ))

    def test_new_strings_catalogued(self):
        catalog = json.loads(read(CATALOG))["strings"]
        for key in ("Factory default values restored.",
                    "The device-class marker reads as iPad class, but this device is not an iPhone, so no factory value can be assumed. No changes were made.",
                    "The device-class marker could not be located, so Stage Manager cannot be restored safely. No changes were made."):
            self.assertIn(key, catalog)


if __name__ == "__main__":
    unittest.main()
