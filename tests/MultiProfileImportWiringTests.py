# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for multi-profile import and matching.

Audit trail for the bundle-identifier fix batch:

- importing several .mobileprovision files at once already
  worked (multi-select picker + batch reader + merge into the
  saved material); the missing piece was the .zip handout, so
  the intake now accepts .zip and the selection reader expands
  it, keeping only profile entries;
- matching is per component, not per bundle: both the
  pre-flight component check and the signer pick a profile for
  each component identifier out of the whole saved library, so
  a main-app profile plus one profile per extension sign one
  package together. Pin those selection points so a refactor
  cannot quietly collapse them back to a single profile.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FORM = (ROOT / "GestaltX/Signing/SigningFormInput.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
ENGINE = (ROOT / "SigningEngine/Sources/SigningEngine/SigningEngine.swift").read_text(encoding="utf-8")
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")


class MultiProfileImportTests(unittest.TestCase):
    def test_intake_accepts_zip_for_profiles(self):
        self.assertIn('ext == "zip"', FORM)

    def test_selection_expands_zip_keeping_profile_entries(self):
        self.assertIn("expandedProfileDatas", VIEW)
        self.assertIn('"mobileprovision" || ext == "provisionprofile"', VIEW)

    def test_picker_allows_multiple_profiles(self):
        self.assertIn("allowsMultipleSelection: picker == .profiles", VIEW)
        self.assertIn("func addProfiles(_ profiles: [Data]", WORKER)

    def test_component_check_selects_per_component(self):
        self.assertIn("static func selected(for target: String, profiles: [Profile], now: Date)",
                      CENTER)
        self.assertIn("evaluate(pending, renameTo: target, profiles: profiles, now: now)", CENTER)

    def test_signer_selects_per_component(self):
        self.assertIn("func usableProfile(for id: String)", ENGINE)
        self.assertIn("usableProfile(for: effectiveID)", ENGINE)


if __name__ == "__main__":
    unittest.main()
