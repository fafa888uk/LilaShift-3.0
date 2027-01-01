# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000005 acquire-route repair.

Field evidence (build 60000002, iOS 27.3): on the same iPhone
Duo, GestaltX itself wrote the region and read LL back after a
cold reboot, while LilaShift — whose write reported success —
read the pre-write CH back; and a second Duo on the same iOS
with the same class of personal certificate died at the writer
with EPERM after its acquisition had reported success. The
code-level cause, verified against upstream GestaltX 1.2.4:

- LilaShift's store lease comes from
  `DeviceAccessProvider.acquireLiveAccess`, which ran every
  candidate App Group through `worse_query` first and accepted
  any handle >= 0 unconditionally — it never checked what the
  granted token actually covers.
- Upstream GestaltX never touches worse_query for the
  MobileGestalt cache path: its customization access dispatches
  straight to GXMGTokenAccess (the D layer).
- On iOS 27.3, canonicalURLForPart normalisation can leave a
  worse_query "success" holding a scope over the group
  container's own Library/Caches instead of the MG cache
  directory — a fake success whose reads see stale bytes and
  whose writes the kernel refuses (EPERM). Both field symptoms
  match that one mechanism.
- The GX layer's own legacy branch refuses a token whose path
  does not cover the cache directory (token-path prefix check
  before consume); LilaShift's Swift layer had no equivalent.

The repair, all in LilaShift's Swift layer (GX*.m /
worse_query.m untouched):

- On iOS 27.3+ `acquireLiveAccess` skips the worse_query loop
  entirely and dispatches straight to `acquireMGCacheAccess`,
  the same shape as upstream.
- Below 27.3 the loop keeps its order and call shape, but a
  granted lease is accepted only after `leaseCoversCacheTarget`
  proves coverage. worse_query returns a bare handle — no
  token path reaches the Swift layer — so the proof is the
  equivalent behavioural form: trial-read the target cache
  file under the held handle and require its bytes to parse
  as a plist dictionary. A lease that fails is released and
  the acquisition continues (next group, then the D layer).
- Every acquisition outcome records its route evidence
  (`lastAcquireRouteEvidence`): route taken + coverage
  verdict, beside the existing recorded-failure channel, so
  the next field log settles the route in one look.

Patch-aware revision (2027-01-01, version-matrix check): the
two route gates originally compared (major, minor) only, so
iOS 27.3.1 was swept into the 27.3 race window with 27.3.0.
Field reports show 27.3.1 reading through the stable channel
again, so both gates are now patch-aware — exactly 27.3.0
stays in the race window within the 27.3 line (later OS lines
keep the window until field evidence says otherwise), and
27.3.1 returns to the verified legacy loop first, in the
Swift layer and in the D layer alike (GXMGNeedsRace mirrors
mgCacheRouteRequired; Auto in the D layer keeps the race
behind the legacy query there as a fallback). The
anti-fake-success discipline is unchanged by the move: a
lease on 27.3.1 is still accepted only after
`leaseCoversCacheTarget` proves coverage, and the D layer's
legacy branch still refuses a token whose path does not
cover the cache directory — a handle alone is never success,
and 27.3.1's read correctness still needs a real-device
check, not an assumption from a granted handle.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
GXMG = ROOT / "GestaltX" / "Splork" / "GXMGTokenAccess.m"


def read(path):
    return path.read_text(encoding="utf-8")


def acquire_body(manager):
    body = manager.split("static func acquireLiveAccess() throws -> Int64 {", 1)[1]
    return body.split("static func releaseLiveAccess", 1)[0]


class AcquireRouteWiringTests(unittest.TestCase):
    def test_version_gate_is_patch_aware(self):
        manager = read(MANAGER)
        gate = manager.split("private static var mgCacheRouteRequired: Bool {", 1)[1]
        gate = gate.split("\n    }", 1)[0]
        self.assertIn("ProcessInfo.processInfo.operatingSystemVersion", gate)
        # The 27.3 line is decided on the patch number: exactly
        # 27.3.0 stays in the race window, 27.3.1 leaves it.
        self.assertIn("version.majorVersion == 27, version.minorVersion == 3",
                      gate)
        self.assertIn("return version.patchVersion == 0", gate)
        # OS lines outside the 27.3 line keep the previous rule.
        self.assertIn("(version.majorVersion, version.minorVersion) >= (27, 3)",
                      gate)
        # The restored-stable band has its own named predicate,
        # which the failure copy keys off.
        band = manager.split("private static var mgStableRouteRestored: Bool {", 1)[1]
        band = band.split("\n    }", 1)[0]
        self.assertIn("version.patchVersion >= 1", band)

    def test_d_layer_gate_is_patch_aware_with_race_fallback(self):
        gxmg = read(GXMG)
        gate = gxmg.split("static BOOL GXMGNeedsRace(void) {", 1)[1]
        gate = gate.split("\n}", 1)[0]
        # Same window as the Swift gate: 27.3.0 races, 27.3.1
        # does not, later lines keep the window.
        self.assertIn("os.majorVersion == 27 && os.minorVersion == 3", gate)
        self.assertIn("return os.patchVersion == 0", gate)
        self.assertIn("os.minorVersion > 3", gate)
        # The legacy protected-group gate goes through the same
        # patch-aware helper, and the acquire entry uses it too.
        self.assertIn("static BOOL GXMGLegacyNeedsRace(void) {\n"
                      "    return GXMGNeedsRace();\n}", gxmg)
        self.assertIn("BOOL needRace = GXMGNeedsRace();", gxmg)
        # On the restored-stable band Auto does not give up when
        # the legacy query grants nothing: the race stays behind
        # it as the fallback, and the attempt is marked so the
        # diagnostics show the stable route ran first.
        self.assertIn("GXMGStableRouteRestored()", gxmg)
        self.assertIn("selectedRoute == GXAccessRouteAuto && GXMGStableRouteRestored()",
                      gxmg)
        self.assertIn('diagnostics[@"stableFirst"] = @YES', gxmg)
        self.assertIn("falling back to the parent-grant race", gxmg)

    def test_27_3_dispatches_straight_to_d_layer(self):
        acquire = acquire_body(read(MANAGER))
        dispatch_at = acquire.index("if mgCacheRouteRequired")
        loop_at = acquire.index("for signedGroup in signedGroups")
        # The direct dispatch precedes the legacy loop, and the
        # first worse_query call sits inside the loop — inside
        # the race window the loop is never entered.
        self.assertLess(dispatch_at, loop_at)
        self.assertLess(loop_at,
                        acquire.index("worse_query(target, signedGroup"))
        dispatch = acquire[dispatch_at:loop_at]
        self.assertIn("acquireMGCacheAccess(target: target)", dispatch)
        self.assertIn("lastGrantedRouteIsDLayer = true", dispatch)
        self.assertNotIn("worse_query", dispatch)

    def test_legacy_loop_shape_preserved_below_27_3(self):
        acquire = acquire_body(read(MANAGER))
        self.assertIn("var handle = worse_query(target, signedGroup, false, false)",
                      acquire)
        self.assertIn("if handle == -4", acquire)
        # The D layer remains available behind the loop as the
        # fallback (its last dispatch in the function).
        self.assertLess(acquire.index("for signedGroup in signedGroups"),
                        acquire.rindex("acquireMGCacheAccess(target: target)"))

    def test_worse_query_acceptance_requires_coverage(self):
        acquire = acquire_body(read(MANAGER))
        # Acceptance is gated on the verification, and the old
        # unconditional one-liner is gone.
        self.assertIn("if leaseCoversCacheTarget() {", acquire)
        self.assertNotIn(
            "if handle >= 0 { clearLiveReadFailure(); return handle }",
            acquire)
        # The verification runs before the handle is returned.
        self.assertLess(acquire.index("if leaseCoversCacheTarget() {"),
                        acquire.index("return handle"))
        # A rejected lease is released and its group remembered
        # for the route evidence.
        self.assertIn("worse_query_release(handle)", acquire)
        self.assertIn("unverifiedGroups.append(signedGroup)", acquire)

    def test_coverage_check_is_trial_read_plus_plist_parse(self):
        manager = read(MANAGER)
        check = manager.split("private static func leaseCoversCacheTarget() -> Bool {",
                              1)[1]
        check = check.split("\n    }", 1)[0]
        # Trial-reads the target cache file itself (the path the
        # store's loadDevice reads under the lease) ...
        self.assertIn("URL(fileURLWithPath: GestaltKeys.devicePath)", check)
        self.assertIn("Data(contentsOf: url)", check)
        # ... and requires the bytes to parse as a plist
        # dictionary, so a same-named foreign file cannot pass.
        self.assertIn("PropertyListSerialization.propertyList", check)
        self.assertIn("parsed is NSDictionary", check)

    def test_gx_layer_legacy_prefix_check_still_present(self):
        # The upstream check this repair mirrors: GXMGTokenAccess
        # refuses a legacy token whose path does not cover the
        # cache directory. Pinning it keeps the mirror honest —
        # and pins that the GX layer itself was not edited.
        gxmg = read(GXMG)
        self.assertIn("![tokenPath hasPrefix:GXMGSystemGroupCaches]", gxmg)

    def test_route_evidence_recorded_for_both_routes(self):
        manager = read(MANAGER)
        acquire = acquire_body(manager)
        # Public read access beside the recorded-failure channel.
        self.assertIn("static var lastAcquireRouteEvidence: String?", manager)
        self.assertIn("private static func recordAcquireRoute", manager)
        # Both routes record, on success and on failure.
        self.assertIn('recordAcquireRoute("route=mgcache, via=iOS 27.3+ direct dispatch',
                      acquire)
        self.assertIn('recordAcquireRoute("route=worse_query, group=', acquire)
        self.assertIn("coverage=trial-read FAILED", acquire)
        self.assertGreaterEqual(acquire.count("recordAcquireRoute("), 4)


if __name__ == "__main__":
    unittest.main()
