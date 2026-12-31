"""Wiring checks for the 6.4.10 unlock region choice (item 12).

The one-tap unlock's region step used to be hard-wired to US.
It is now a stored choice (US by default) that flows through
the selection into the same regionCodeID / applyRegion write
path — no second region write was added.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CAP = (ROOT / "GestaltX" / "Capabilities.swift").read_text(encoding="utf-8")
MGR = (ROOT / "GestaltX" / "GestaltManager.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX" / "ContentView.swift").read_text(encoding="utf-8")
TESTS = (ROOT / "tests" / "ChinaUnlockTests.swift").read_text(encoding="utf-8")


class RegionChoiceTests(unittest.TestCase):
    def test_selection_carries_region_with_us_default(self):
        self.assertIn("var regionCodeID: String = ChinaUnlock.regionCodeID", CAP)
        self.assertIn('static let regionCodeID = "US"', CAP)

    def test_stored_choice_is_validated(self):
        self.assertIn("enum ChinaUnlockRegionChoice", CAP)
        self.assertIn('"GestaltX.chinaUnlockRegionCodeID"', CAP)

    def test_staging_consumes_the_choice(self):
        self.assertIn("regionCodeID = selection.regionCodeID", MGR)
        self.assertIn("regionCodeID = ChinaUnlockRegionChoice.stored", MGR)
        # The write path itself is untouched: still applyRegion
        # resolving RegionPreset by the manager's region ids.
        self.assertIn("doc.applyRegion(salesRegion: RegionPreset.all.first", MGR)

    def test_wizard_picker_is_wired(self):
        self.assertIn("@AppStorage(ChinaUnlockRegionChoice.userDefaultsKey)", VIEW)
        self.assertIn("regionCodeID: regionChoiceID", VIEW)
        self.assertIn('RegionPreset.all.filter { $0.id != "keep" }', VIEW)

    def test_swift_tests_exist(self):
        self.assertIn("testChinaUnlockRegionChoiceStagesTheChosenPreset", TESTS)
        self.assertIn("testChinaUnlockRegionChoiceStoredValidation", TESTS)


if __name__ == "__main__":
    unittest.main()
