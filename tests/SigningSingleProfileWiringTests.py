#!/usr/bin/env python3
"""Single-profile mode: one profile signs the whole package.

Audit (ZSIGN-SIGNING-COMPARE-20270102, P0-1/P1-1/P1-2): the
vendored engine is zsign itself, and zsign/Feather/Ksign all sign
with a single asset — one profile for the whole package,
extensions never need profiles of their own. LilaShift's policy
layer instead required a matching profile per component, which
made a single explicit-ID profile (the shape certificate
stations issue) a triple dead end: the preflight blocked on the
main identifier, the rename preflight demanded a profile per
renamed extension, and stripping demanded a signable main app
first. Two more gaps compounded it: the vendored matcher's
exact-equality comparison (the local fix for upstream's suffix
mis-match) could never hit a wildcard asset, so wildcard-signed
extensions got the main asset's rights and no profile; and the
entitlement whitelist dropped granted keys (aps-environment and
friends), breaking features in packages that installed fine.

The wiring pinned here:
1. the signer falls back to the main component's profile for a
   third-party extension no saved profile even covers, and
   derives that extension's rights from the anchor profile;
   an extension with a covering-but-unusable profile keeps its
   failure, and LilaShift's own components never fall back;
2. the preflight mirrors the same rule (anchor verdict for
   uncovered extensions only);
3. the bridge expands each asset's match key to the component
   it signs, so exact matching hits for wildcard and reused
   assets — while prepare.py keeps the exact comparison (the
   upstream suffix match does not come back);
4. third-party rights pass the profile's grants through,
   rewriting only the identifiers that must name the component
   (application/team identifier, keychain groups); the named
   narrowings (foreign/unrelated keychain groups, system app
   groups, the host-only Wi-Fi key) stay;
5. renaming stays a pure, deterministic derivation: the same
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


class SignerFallbackTests(unittest.TestCase):
    def test_fallback_conditions(self):
        body = body_of(ENGINE, "var derived: [Bool] = []",
                       "if let plan, !missing.isEmpty")
        # Anchor exists, third-party component, and no profile
        # even covers the identifier.
        self.assertIn("let anchor = selected.first", body)
        self.assertIn("!SigningPolicy.requiredIDs.contains(effectiveID)", body)
        self.assertIn("SigningPolicy.matches(pattern: $0.identifier, id: effectiveID)", body)
        self.assertIn("selected.append(anchor)", body)
        self.assertIn("derived.append(true)", body)

    def test_derivation_reaches_the_rights_call(self):
        self.assertIn("singleProfileDerivation: derived[i])", ENGINE)
        call = body_of(ENGINE, "guard LSSignBundle(", "underlying: SigningFailure.signingFailed")
        self.assertIn("paths, entitlements, effectiveIDs", call)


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

    def test_derivation_waives_only_the_match(self):
        body = body_of(ENGINE, "static func entitlements(allowed:",
                       "static func singleProvisionedDevice")
        self.assertIn("singleProfileDerivation", body)
        self.assertIn("|| matches(pattern:", body)
        # The team checks are outside the waiver.
        self.assertIn('allowed["com.apple.developer.team-identifier"] as? String == team', body)


class PreflightMirrorTests(unittest.TestCase):
    def test_evaluate_anchor_rule(self):
        body = body_of(CENTER, "static func evaluate(_ pending: PendingImport",
                       "static func prioritize")
        self.assertIn("let anchor = selected(for: mainTarget", body)
        self.assertIn("case .identifierMismatch, .identifierAndCertificateMismatch:", body)
        self.assertIn("derivationDiagnosis = true", body)
        self.assertIn("!SigningPolicy.requiredIDs.contains(target)", body)
        self.assertIn("status: status(of: anchor)", body)


class DeterminismTests(unittest.TestCase):
    def test_rename_plan_has_no_randomness(self):
        body = body_of(ENGINE, "public static func renamePlan(",
                       "public static func renameCandidates(")
        self.assertNotIn("UUID", body)
        self.assertNotIn("random", body)
        self.assertNotIn("arc4random", body)

    def test_determinism_is_pinned_by_a_unit_test(self):
        self.assertIn("func testRenamePlanIsDeterministicAcrossRepeatedSigns", POLICY_TESTS)
        self.assertIn("func testSingleProfileDerivationWaivesOnlyThePatternMatch", POLICY_TESTS)
        self.assertIn("func testKeychainGroupsRewritePerComponent", POLICY_TESTS)
        self.assertIn("func testOtherAppsTakeTheProfilesGrantsAsIssued", POLICY_TESTS)


if __name__ == "__main__":
    unittest.main()
