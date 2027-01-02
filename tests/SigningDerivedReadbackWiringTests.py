#!/usr/bin/env python3
"""Derived packages must survive their own receipt readback.

Single-profile derivation embeds the main component's profile
verbatim into every extension (see SigningSingleProfileWiringTests).
The receipt readback in BundleSigner.embeddedProfiles still
required each embedded profile's identifier to match the
component's own identifier, and an explicit identifier never
matches a sub-identifier — so every derived signing (install
and local export alike) signed all components and then threw
profileMismatch at the readback, after the work was done.

The wiring pinned here:
1. embeddedProfiles judges each component against the main
   component's identifier as well as its own, through the one
   SigningPolicy.embeddedProfileCovers predicate;
2. the predicate keeps the original rule (profile matches the
   component itself) and adds only the derived shape (profile
   matches the main component and the component is a
   sub-identifier of it) — foreign profiles stay refused;
3. the rest of the receipt (one team across all profiles,
   earliest expiration, identity certificate containment) is
   untouched;
4. the predicate's truth table is pinned by a Swift unit test.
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
    def test_readback_judges_against_the_main_identifier(self):
        body = body_of(ENGINE, "public static func embeddedProfiles(in app: URL)",
                       "public static func receipt(in app: URL")
        # The main identifier comes from the inventory head,
        # and every component goes through the shared
        # predicate with it.
        self.assertIn("guard let main = components.first", body)
        self.assertIn("SigningPolicy.embeddedProfileCovers(", body)
        self.assertIn("profileIdentifier: profile.identifier, componentID: item.id, mainID: main.id", body)
        self.assertIn("throw SigningFailure.profileMismatch", body)
        # The old per-component-only guard is gone.
        self.assertNotIn("matches(pattern: profile.identifier, id: item.id)", body)

    def test_predicate_keeps_both_rules_and_only_those(self):
        body = body_of(ENGINE, "public static func embeddedProfileCovers(",
                       "public struct ProfileMatchFacts")
        # Rule one: the profile matches the component itself.
        self.assertIn("matches(pattern: profileIdentifier, id: componentID)", body)
        # Rule two, the derived shape only: the profile
        # matches the main component and the component is a
        # sub-identifier of it.
        self.assertIn('componentID.hasPrefix(mainID + ".")', body)
        self.assertIn("matches(pattern: profileIdentifier, id: mainID)", body)

    def test_receipt_other_checks_unchanged(self):
        body = body_of(ENGINE, "public static func receipt(in app: URL",
                       "public struct Outcome")
        self.assertIn("profiles.allSatisfy({ $0.team == first.team })", body)
        self.assertIn("profiles.map(\\.expiration).min()", body)
        self.assertIn("profiles.allSatisfy({ $0.certificates.contains(identity.certificate) })", body)

    def test_truth_table_is_pinned_by_a_unit_test(self):
        self.assertIn("func testEmbeddedProfileCoversDerivedAndForeignShapes", POLICY_TESTS)
        self.assertIn("SigningPolicy.embeddedProfileCovers(", POLICY_TESTS)


if __name__ == "__main__":
    unittest.main()
