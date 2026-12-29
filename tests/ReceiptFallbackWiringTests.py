"""C1 receipt fallback wiring contracts.

Certificate-identifier full-signing embeds a single profile
(bound to the main identifier) in the main app only, so
`BundleSigner.receipt` used to fail closed on the extensions
and the expiry read as missing. These checks pin the fix:
receipt-time coverage accepts sub-components of the profile
identifier and components without a profile of their own
fall back to the main app's (still CMS-verified) profile,
while sign-time matching stays exact/wildcard.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = "SigningEngine/Sources/SigningEngine/SigningEngine.swift"


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


def section(text, start_marker, end_marker):
    start = text.index(start_marker)
    return text[start:text.index(end_marker, start)]


class ReceiptFallbackWiringTests(unittest.TestCase):
    def test_receipt_matching_rule_exists_and_is_subcomponent_scoped(self):
        engine = read(ENGINE)
        body = section(engine, "public static func receiptMatches(",
                       "public static func receiptProfileIdentifier(")
        # Exact/wildcard matching is reused, not replaced.
        self.assertIn("matches(pattern: pattern, id: id)", body)
        # The relaxation: the profile identifier is a prefix
        # domain of the component id (dot boundary, so sibling
        # prefixes do not count).
        self.assertIn('id.hasPrefix(pattern + ".")', body)
        # Only explicit identifiers gain sub-component coverage;
        # wildcard patterns stay with `matches`.
        self.assertIn("isExplicitIdentifier(pattern)", body)

    def test_resolution_fails_closed_on_uncovered_components(self):
        engine = read(ENGINE)
        body = section(engine, "public static func receiptProfileIdentifier(",
                       "public struct ProfileMatchFacts")
        self.assertIn("embeddedIdentifier ?? mainIdentifier", body)
        self.assertIn("receiptMatches(pattern: covering, id: componentID)", body)
        self.assertIn("throw SigningFailure.profileMismatch", body)

    def test_embedded_profiles_fall_back_to_verified_main_profile(self):
        engine = read(ENGINE)
        body = section(engine, "public static func embeddedProfiles(",
                       "public static func receipt(in app:")
        # The main profile anchors the read and is parsed once
        # through the CMS-verifying initializer — the fallback
        # must not open an unverified parse path.
        self.assertIn("let mainProfile = try SigningProfile(data:", body)
        # Components without their own profile file fall back.
        self.assertIn("FileManager.default.fileExists(atPath: file.path)", body)
        self.assertIn("return own ?? mainProfile", body)
        # Coverage is decided by the receipt resolution, not by
        # the old strict per-component check.
        self.assertIn("SigningPolicy.receiptProfileIdentifier(", body)
        self.assertNotIn("SigningPolicy.matches(pattern: profile.identifier", body)

    def test_sign_time_matching_stays_strict(self):
        engine = read(ENGINE)
        # Entitlements and profile diagnosis keep using the
        # exact/wildcard rule: an explicit profile still cannot
        # be derived into extension profiles when signing.
        self.assertIn(
            "matches(pattern: String(pattern.dropFirst(team.count + 1)), id: id),",
            engine)
        self.assertIn(
            "profiles.filter { matches(pattern: $0.identifier, id: componentID) }",
            engine)
        # Receipt matching is confined to its definition and
        # the receipt resolution — it must not leak into
        # sign-time call sites.
        self.assertEqual(engine.count("receiptMatches(pattern:"), 2)

    def test_xctest_fixture_is_registered_and_covers_the_shape(self):
        fixture = read("tests/ReceiptFallbackTests.swift")
        for name in (
            "testReceiptMatchesAcceptsExactWildcardAndSubComponents",
            "testSingleProfileResolutionCoversExtensionsWithMainProfile",
            "testThreeProfileResolutionKeepsPerComponentProfiles",
            "testResolutionRejectsUncoveredComponents",
            "testReceiptRejectsUnverifiedMainProfileInSingleProfileShape",
            "testReceiptFailsClosedWithoutAnyVerifiedProfile",
        ):
            self.assertIn(f"func {name}(", fixture)
        project = read("GestaltX.xcodeproj/project.pbxproj")
        self.assertIn("ReceiptFallbackTests.swift", project)
        self.assertIn("ReceiptFallbackTests.swift in Sources", project)


if __name__ == "__main__":
    unittest.main()
