#!/usr/bin/env python3
"""Signed packages must survive their own receipt readback —
under the system's coverage rule, not a wider one.

The readback once accepted a main-bound profile inside a
sub-identifier extension (the derived shape), on the theory
that single-profile signing embeds the main profile there.
Field evidence on 2027-01-02 closed that theory: the system
rejected exactly such a package at install time
(0xe8008015), so a readback that accepts what the system
refuses only moves the failure to the user's device.

The wiring pinned here:
1. embeddedProfiles judges each component by its own
   identifier through the one
   SigningPolicy.embeddedProfileCovers predicate;
2. the predicate is the system's rule and only that rule —
   the profile's identifier matches the component itself,
   exactly or by wildcard; a profile bound to the main
   identifier does not cover its extensions;
3. the rest of the receipt (one team across all profiles,
   earliest expiration, identity certificate containment) is
   untouched;
4. the predicate's truth table is pinned by a Swift unit
   test, including the field combination.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENGINE = (ROOT / "SigningEngine/Sources/SigningEngine/SigningEngine.swift").read_text(encoding="utf-8")
POLICY_TESTS = (ROOT / "SigningEngine/Tests/SigningEngineTests/PolicyTests.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class EmbeddedProfilesReadbackTests(unittest.TestCase):
    def test_readback_judges_each_component_by_its_own_identifier(self):
        body = body_of(ENGINE, "public static func embeddedProfiles(in app: URL)",
                       "public static func receipt(in app: URL")
        # Every component goes through the shared predicate
        # with its own identifier only — no main identifier is
        # even in scope here any more.
        self.assertIn("SigningPolicy.embeddedProfileCovers(", body)
        self.assertIn("profileIdentifier: profile.identifier, componentID: item.id", body)
        self.assertNotIn("mainID", body)
        self.assertIn("throw SigningFailure.profileMismatch", body)

    def test_predicate_is_the_system_rule_and_only_that(self):
        body = body_of(ENGINE, "public static func embeddedProfileCovers(",
                       "public struct ProfileMatchFacts")
        # The one rule: the profile matches the component
        # itself (exact or wildcard).
        self.assertIn("matches(pattern: profileIdentifier, id: componentID)", body)
        # The derived-shape exception is gone.
        self.assertNotIn("hasPrefix(mainID", body)
        self.assertNotIn("mainID", body)

    def test_receipt_other_checks_unchanged(self):
        body = body_of(ENGINE, "public static func receipt(in app: URL",
                       "public struct Outcome")
        self.assertIn("profiles.allSatisfy({ $0.team == first.team })", body)
        self.assertIn("profiles.map(\\.expiration).min()", body)
        self.assertIn("profiles.allSatisfy({ $0.certificates.contains(identity.certificate) })", body)

    def test_truth_table_is_pinned_by_a_unit_test(self):
        self.assertIn("func testEmbeddedProfileCoversMatchesTheSystemRule", POLICY_TESTS)
        self.assertIn("SigningPolicy.embeddedProfileCovers(", POLICY_TESTS)
        # The field combination is one of the pinned cells.
        self.assertIn("app.lime5765.wolf7394.FacetWidgets", POLICY_TESTS)


if __name__ == "__main__":
    unittest.main()
