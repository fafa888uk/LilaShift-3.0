#!/usr/bin/env python3
"""The rename action on the signing page's first blocking card.

Field report (2027-01-02): with a profile bound to another
identifier, the signing page's review card reported "profile
does not match the bundle ID" and offered only "choose matching
profiles" — a dead end for anyone whose only profile is the
bound one. The rename switch existed, but it sat further down
the page and nothing pointed to it.

The wiring pinned here:
1. when the first blocker is the main app itself, its status is
   an identifier mismatch, no rename is confirmed yet and a
   rename target exists in the saved material, the card's
   primary action renames to the profile's identifier and goes
   straight to the install confirmation (whose summary states
   the renamed identifier);
2. choosing a matching profile remains as the secondary action;
3. when no rename target exists, the card says what a rename
   would need instead of leaving the dead end unexplained;
4. the plan summary states the renamed identifier once a
   rename is on.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class ReviewCardRenameTests(unittest.TestCase):
    def test_rename_is_the_primary_action_for_a_main_identifier_block(self):
        body = body_of(VIEW, "private func reviewIssue(",
                       "private func reviewMaterialLink")
        self.assertIn("issue.id == pending.bundleID", body)
        self.assertIn("issue.status == .wrongIdentifier", body)
        self.assertIn("issue.status == .wrongIdentifierAndCertificate", body)
        self.assertIn("confirmedRenameTarget == nil, let target = renameTarget", body)
        self.assertIn('"signing-review-rename"', body)
        # The tap confirms the rename and goes to the install
        # confirmation, whose summary names the new identifier.
        self.assertIn("renameEnabled = true", body)
        self.assertIn("prepareInstall(pending)", body)

    def test_choosing_profiles_stays_available_as_secondary(self):
        body = body_of(VIEW, "private func reviewIssue(",
                       "private func reviewMaterialLink")
        rename_at = body.index('"signing-review-rename"')
        profiles_at = body.index('"signing-review-profiles"', rename_at)
        self.assertLess(rename_at, profiles_at)

    def test_missing_target_is_explained_not_silent(self):
        body = body_of(VIEW, "private func reviewIssue(",
                       "private func reviewMaterialLink")
        self.assertIn("confirmedRenameTarget == nil, renameTarget == nil", body)

    def test_plan_summary_states_the_renamed_identifier(self):
        body = body_of(VIEW, "private func signingPlanSummary",
                       "private func componentChecklist")
        self.assertIn("confirmedRenameTarget", body)


if __name__ == "__main__":
    unittest.main()
