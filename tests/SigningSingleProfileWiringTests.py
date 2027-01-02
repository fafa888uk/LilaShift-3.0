#!/usr/bin/env python3
"""One profile per covered component: no single-profile derivation.

History: an earlier design borrowed the zsign shape — one
profile signs the whole package, extensions take the main
component's profile with rights derived onto their own
identifiers. Field evidence on 2027-01-02 disproved it for
explicit-ID profiles: signing Facet with a bound profile
(app.lime5765.wolf7394), a rename and the widget extension
kept produced a package that passed every in-app gate and was
then refused by installd (ApplicationVerificationFailed,
0xe8008015, naming the extension). The system verifies every
component against its own embedded profile — exact or
wildcard match — and a profile bound to the main identifier
never covers a sub-identifier extension. Derivation is
removed everywhere: the signer, the entitlement waiver and
the preflight mirror.

The wiring pinned here:
1. the signer's selection loop takes only profiles that
   cover each component's own effective identifier — no
   anchor fallback, no derived array; an uncovered extension
   fails at material selection (by name under a rename);
2. entitlements carry no derivation waiver: the pattern
   match against the component's own identifier is the only
   way through, for main app and extensions alike;
3. the preflight judges every component on its own
   identifier too — no row borrows the main component's
   verdict;
4. the bridge still expands each asset's match key to the
   component it signs, so exact matching hits for wildcard
   assets — while prepare.py keeps the exact comparison (the
   upstream suffix match does not come back);
5. third-party rights pass the profile's grants through,
   rewriting only the identifiers that must name the
   component (application/team identifier, keychain groups);
   the named narrowings (foreign/unrelated keychain groups,
   system app groups, the host-only Wi-Fi key) stay;
6. renaming stays a pure, deterministic derivation: the same
   certificate and app always produce identical identifiers.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENGINE = (ROOT / "SigningEngine/Sources/SigningEngine/SigningEngine.swift").read_text(encoding="utf-8")
BRIDGE = (ROOT / "SigningEngine/Sources/ZSignBridge/Bridge.mm").read_text(encoding="utf-8")
BRIDGE_H = (ROOT / "SigningEngine/Sources/ZSignBridge/include/ZSignBridge.h").read_text(encoding="utf-8")
PREPARE = (ROOT / "SigningEngine/prepare.py").read_text(encoding="utf-8")
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
POLICY_TESTS = (ROOT / "SigningEngine/Tests/SigningEngineTests/PolicyTests.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class SignerSelectionTests(unittest.TestCase):
    def test_no_anchor_fallback_in_the_selection_loop(self):
        body = body_of(ENGINE, "var selected: [SigningProfile] = []",
                       "if let plan, !missing.isEmpty")
        # Only a profile covering the component's own
        # effective identifier is ever selected.
        self.assertIn("usableProfile(for: effectiveID)", body)
        self.assertNotIn("selected.append(anchor)", body)
        self.assertNotIn("derived", body)
        # An uncovered component under a rename is collected
        # by name; otherwise the diagnosis throw below fires.
        self.assertIn("missing.append(SigningRenameError.Component(", body)

    def test_no_derivation_waiver_anywhere_in_the_engine(self):
        self.assertNotIn("singleProfileDerivation", ENGINE)


class BridgeExpansionTests(unittest.TestCase):
    def test_bridge_expands_the_match_key(self):
        self.assertIn("NSArray<NSString *> *bundleIDs", BRIDGE_H)
        self.assertIn("m_strApplicationId = assets.back().m_strTeamId + \".\" + component", BRIDGE)
        # The expansion happens per asset, right after Init.
        init_at = BRIDGE.index("assets.back().Init(")
        expand_at = BRIDGE.index("m_strApplicationId = assets.back()")
        self.assertLess(init_at, expand_at)

    def test_exact_match_stays_and_suffix_match_does_not_return(self):
        # prepare.py still rewrites upstream's endsWith suffix
        # match into the exact comparison.
        self.assertIn('m_pSignAsset->m_strApplicationId == m_pSignAsset->m_strTeamId + "." + strBundleId', PREPARE)
        self.assertIn("endsWith(m_pSignAsset->m_strApplicationId, strBundleId)", PREPARE)


class PassthroughTests(unittest.TestCase):
    def test_third_party_rights_pass_grants_through(self):
        body = body_of(ENGINE, "let managedKeys: Set<String> = [",
                       "let keychain = rewrittenKeychainGroups")
        for key in ("application-identifier", "com.apple.developer.team-identifier",
                    "get-task-allow", "keychain-access-groups",
                    "com.apple.security.application-groups",
                    "com.apple.developer.networking.wifi-info"):
            self.assertIn('"%s"' % key, body)
        self.assertIn("rights[key] = value", body)

    def test_kernel_memory_keys_are_managed_not_passed_through(self):
        # The enhancement gate below the passthrough is the sole
        # decider for the two kernel memory keys: requested and
        # granted injects, requested without the grant throws, and
        # unrequested must never appear. If either key fell back
        # into the passthrough, a granted-but-unrequested profile
        # would leak it into the signed output (run 8:
        # EnhancementTests.testMemoryInjectedOnlyWhenGranted).
        body = body_of(ENGINE, "let managedKeys: Set<String> = [",
                       "let keychain = rewrittenKeychainGroups")
        self.assertIn("SigningEnhancements.increasedMemoryKey", body)
        self.assertIn("SigningEnhancements.extendedVirtualAddressingKey", body)

    def test_keychain_rewrite_is_deterministic(self):
        body = body_of(ENGINE, "static func rewrittenKeychainGroups",
                       "static func entitlements")
        self.assertIn('group == team + ".*"', body)
        self.assertIn("id.hasPrefix(groupID + \".\") ? app : nil", body)

    def test_entitlements_require_a_covering_profile(self):
        body = body_of(ENGINE, "static func entitlements(allowed:",
                       "static func singleProvisionedDevice")
        # The component's own identifier must match the
        # profile's pattern; the team check stands beside it,
        # outside any waiver (there is none left).
        self.assertIn("matches(pattern: String(pattern.dropFirst(team.count + 1)), id: id)", body)
        self.assertIn('allowed["com.apple.developer.team-identifier"] as? String == team', body)
        self.assertNotIn("singleProfileDerivation", body)


class PreflightMirrorTests(unittest.TestCase):
    def test_evaluate_lends_no_anchor_verdict(self):
        body = body_of(CENTER, "static func evaluate(_ pending: PendingImport",
                       "static func prioritize")
        self.assertNotIn("derivationDiagnosis", body)
        self.assertNotIn("status: status(of: anchor)", body)
        # The extension's own identifier diagnosis decides.
        self.assertIn("case .identifierMismatch: verdict = .wrongIdentifier", body)


class DeterminismTests(unittest.TestCase):
    def test_rename_plan_has_no_randomness(self):
        body = body_of(ENGINE, "public static func renamePlan(",
                       "public static func renameCandidates(")
        self.assertNotIn("UUID", body)
        self.assertNotIn("random", body)
        self.assertNotIn("arc4random", body)

    def test_determinism_is_pinned_by_a_unit_test(self):
        self.assertIn("func testRenamePlanIsDeterministicAcrossRepeatedSigns", POLICY_TESTS)
        self.assertIn("func testEntitlementsRefuseAComponentTheProfileDoesNotCover", POLICY_TESTS)
        self.assertIn("func testKeychainGroupsRewritePerComponent", POLICY_TESTS)
        self.assertIn("func testOtherAppsTakeTheProfilesGrantsAsIssued", POLICY_TESTS)


if __name__ == "__main__":
    unittest.main()
