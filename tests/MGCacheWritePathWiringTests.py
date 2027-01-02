"""Wiring pins for the splork D-layer *write* path (2026-12-23).

The read line (af84ab3) put the GX D-layer route behind the
worse_query lease in GestaltManager's acquisition, so reads on
iOS 27.3+ flow through it. (60000005 later superseded that
order: on 27.3+ the acquisition now dispatches straight to the
D layer, and below 27.3 a legacy lease must pass a coverage
verification — see AcquireRouteWiringTests.) This line
completes the write side:

- writes share the one acquisition chain (commit already runs
  inside acquireLiveAccess), and the real writer path gained a
  fresh semantic read-back (verifyFreshReadback) — the injected
  path already had one;
- VersionSentinel points that existed only because the legacy
  mechanism is dead on 27.3+ now release on the *actual* lease
  verdict: the eSIM wizard's writeBlocked, the restore pipeline's
  version step, and the BeautifyCenter .mobileGestalt badge.
  Channel-independent sentinels (AdLock's container lease, the
  container-lease sound/clean capabilities, the hotd0g Facet
  channel, the profile-store gate) stay gated on the build alone;
- D-layer failures surface the App Groups actually read from the
  final signature (diagnostics `signedGroups` + the Swift failure
  text), because the unsigned IPA ships no entitlements and the
  re-signed result is whatever the certificate profile carries;
- the splork PoC's hand-maintained hd_cache_* bridging is retired:
  no Swift file calls hd_cache_* directly and the bridging header
  no longer exposes CacheTokenAccess.h — the formal paths and the
  diagnostics page go through the GX access layer only.

These are wiring pins (this repo has no macOS toolchain in CI for
Swift behaviour tests); they freeze the exact call shape so a
future edit cannot silently drop the release conditions, the
read-back, the group evidence, or the bridging constraint.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
DOCUMENT = ROOT / "GestaltX" / "GestaltDocument.swift"
ESIM = ROOT / "GestaltX" / "ESIMWizard.swift"
RESTORE = ROOT / "GestaltX" / "RestoreEngine.swift"
BEAUTIFY = ROOT / "GestaltX" / "BeautifyCenter.swift"
BRIDGING = ROOT / "GestaltX" / "GestaltX-Bridging-Header.h"
GXMG_M = ROOT / "GestaltX" / "Splork" / "GXMGTokenAccess.m"
CATALOG = ROOT / "GestaltX" / "Localizable.xcstrings"


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, marker, span=2600):
    start = source.index(marker)
    return source[start:start + span]


class MGCacheWritePathWiringTests(unittest.TestCase):

    # -- shared chain + fresh read-back ----------------------------

    def test_commit_writes_inside_the_shared_lease_and_verifies(self):
        document = read(DOCUMENT)
        # 60000009 (D-03): `commit` is now a thin wrapper that
        # enters the writability-verified lease scope; the write
        # chain itself lives in commitImpl, which is what this
        # test pins.
        wrapper = body(document, "func commit(_ edited: GestaltDocument", 2400)
        self.assertIn("withWriteLeaseSync", wrapper)
        commit = body(document, "private func commitImpl(_ edited: GestaltDocument", 11000)
        # The write chain runs inside the store's access wrapper,
        # whose production acquire closure is the one shared
        # acquisition (worse_query first, GX D-layer behind it).
        self.assertIn("return try withAccess {", commit)
        manager = read(MANAGER)
        self.assertIn("try DeviceAccessProvider.acquireLiveAccess()", manager)
        # The manager store's write-permission fallback reads
        # the bounded probe's cached verdict (home-freeze
        # follow-up): the synchronous getter used to run the
        # full acquisition on whatever thread asked, so the
        # pin now freezes the cache read instead. The getter
        # itself stays — the bounded probe and the store
        # factory's own wiring still use it.
        self.assertIn("mayWriteDevice: { DeviceAccessProvider.cachedLiveProbeVerdict ?? false }",
                      manager)
        # No write without a verified pre-write backup of the
        # exact current bytes.
        self.assertIn("SecurityEngine.requirePreWriteBackup(preWriteBackup, covering: current)",
                      commit)
        # A reviewed identity transaction (the legacy-device AI
        # experiment, 2026-12-26) threads through both gates: the
        # identity guard and the §3.4 allowlist widen by exactly the
        # transaction's declared fields, nothing more.
        self.assertIn("identityTransaction: identityTransaction", commit)
        self.assertIn("try saveBackup(current, source: .device,", commit)
        # The real writer path now verifies with a fresh read-back;
        # the injected path already did and still does.
        self.assertIn("readback = try verifyFreshReadback(edited: edited, original: current)",
                      commit)
        self.assertIn("readback = try writeInjected(", commit)

    def test_fresh_readback_compares_and_restores_on_mismatch(self):
        document = read(DOCUMENT)
        verify = body(document, "func verifyFreshReadback", 2200)
        self.assertIn("Data(contentsOf: deviceURL)", verify)
        self.assertIn("edited.matches(GestaltDocument(data: readback))", verify)
        # A mismatch restores the pre-write bytes before failing,
        # and a failed restore says to keep the backup.
        self.assertIn("DevicePlistWriter.write(original, to: deviceURL", verify)
        self.assertIn("The write did not match the readback. The previous file was restored.",
                      verify)
        self.assertIn("Write verification and recovery failed. Keep the backup",
                      verify)

    def test_fresh_readback_uses_one_mutable_readback_variable(self):
        # Regression pin (CI run 51117269049): `let readback: Data`
        # assigned in both the do and the catch block is a definite-
        # initialization error — the do assignment may already have
        # happened when matches() throws. The read-back must use a
        # single mutable variable initialized once.
        document = read(DOCUMENT)
        verify = body(document, "func verifyFreshReadback", 1400)
        self.assertIn("var readback = Data()", verify)
        self.assertNotIn("let readback: Data", verify)

    def test_write_gates_consult_the_shared_lease(self):
        manager = read(MANAGER)
        # canWriteCurrentDocument reads the settled verdict
        # cache, the same value the diagnostics signals and
        # the eSIM wizard consult — never a fresh synchronous
        # acquisition on a view-evaluated property.
        self.assertIn("inspectMobileGestaltAccess().canWrite || liveAccessVerdict == true",
                      manager)
        self.assertIn("static var liveAccessAvailable: Bool {", manager)
        # The published verdict the wizard consults is set from the
        # same blocked computation as liveReadBlocked — never assumed.
        self.assertIn("@Published private(set) var liveAccessVerdict: Bool?", manager)
        self.assertIn("if liveAccessVerdict != !blocked { liveAccessVerdict = !blocked }",
                      manager)

    # -- sentinel releases ------------------------------------------

    def test_esim_wizard_releases_on_actual_access(self):
        esim = read(ESIM)
        check = body(esim, "struct ESIMWizardEligibility", 2600)
        self.assertIn("var liveAccessAvailable: Bool = false", check)
        self.assertIn("VersionSentinel.gatesFunction(sentinel) && !liveAccessAvailable",
                      check)
        eligibility = body(esim, "private var eligibility: ESIMWizardEligibility", 1200)
        self.assertIn("liveAccessAvailable: model.liveAccessVerdict == true", eligibility)
        # The page refreshes the verdict when it appears, so the
        # self-check is not a stale snapshot. The refresh is the
        # bounded async probe round (60000003 home-freeze repair),
        # hence the await.
        self.assertIn(".task { await model.refreshMobileGestaltAuthorization() }", esim)
        # The capability label distinguishes the three states.
        self.assertIn("经 iOS 27.3 新通道，实际访问已确认", esim)
        # The channel-independent gates stay: handset model door
        # and the write/read-back flag comparison are untouched.
        self.assertIn('productType == "iPhone19,7"', esim)
        enable = body(esim, "private func enableAdditionalOptions() async", 1600)
        self.assertIn("model.apply()", enable)
        self.assertIn("if let flags = currentFlags, flags == .enabled", enable)

    def test_restore_version_step_releases_on_actual_access(self):
        restore = read(RESTORE)
        self.assertIn("accessGranted: @Sendable () -> Bool = { false }", restore)
        step = body(restore, "// 3. Verify version compatibility", 2600)
        self.assertIn("if VersionSentinel.gatesFunction(sentinel), !accessGranted() {",
                      step)
        # A release by the lease is recorded as a pass with its own
        # detail — never a silent pass.
        self.assertIn("L(\"Verified. This iOS build blocks the legacy mechanism, but live device access was granted, so the restore can proceed.\")",
                      step)
        # The caller passes the bounded probe's verdict: the
        # restore entry refreshes it through the bounded probe
        # when no verdict is on record and captures a completed
        # round's verdict for the closure the engine consults
        # (the cache's five-second replay window is not the
        # engine's budget) — a synchronous acquisition no
        # longer runs inside the version step.
        manager = read(MANAGER)
        self.assertIn("accessGranted: { probedVerdict ?? DeviceAccessProvider.cachedLiveProbeVerdict ?? false }",
                      manager)
        self.assertIn("if let cached = DeviceAccessProvider.cachedLiveProbeVerdict {",
                      manager)
        self.assertIn("switch await DeviceAccessProvider.probeLiveAccess() {",
                      manager)

    def test_beautify_mg_badge_releases_but_other_channels_do_not(self):
        beautify = read(BEAUTIFY)
        self.assertIn("var mgAccessAvailable: Bool? = nil", beautify)
        evaluator = body(beautify, "static func availability(", 2600)
        self.assertIn("!(entry.channel == .mobileGestalt && environment.mgAccessAvailable == true)",
                      evaluator)
        # The probe fills the field from the real lease.
        probe = body(beautify, "static func probe(", 5200)
        self.assertIn("DeviceAccessProvider.liveAccessAvailable", probe)
        self.assertIn("mgAccessAvailable: mgAccess", probe)

    def test_channel_independent_sentinels_stay_untouched(self):
        # AdLock is released by its own container channels, not
        # the MobileGestalt lease: the GX route cannot serve it.
        # Its sentinel banner stays informational and the check
        # probes AdLock's own channels (lease + hotd0g) at
        # runtime instead of refusing on the build number.
        adlock = read(ROOT / "GestaltX" / "AdLockView.swift")
        self.assertIn("VersionSentinel.gatesFunction(sentinel)", adlock)
        self.assertIn("Hotd0g.consumeSavedTokens()", adlock)
        self.assertNotIn("liveAccessAvailable", adlock)
        # SystemSettingsModel used to be pinned here as a
        # "deliberate throwing stub" whose sentinel gate stays.
        # The 60000011 false-block audit superseded that call:
        # the page is a shipped feature (lock screen text) whose
        # target System Group is reachable on iOS 27, and a
        # permanently dead page behind a build-number gate is
        # the defect class under repair. The model now takes
        # the real GX lease and load() never pre-blocks; the
        # detailed pins live in FalseBlockAuditTests.
        settings = read(ROOT / "GestaltX" / "SystemSettingsView.swift")
        self.assertIn("GXCustomizationAccess.acquirePath(path)", settings)
        self.assertNotIn("if VersionSentinel.gatesFunction(sentinel) {", settings)
        # Display-only diagnostics keep the plain sentinel read.
        monitor = read(ROOT / "GestaltX" / "MGMonitorView.swift")
        self.assertIn("model.monitorSentinel", monitor)
        self.assertNotIn("liveAccessAvailable", monitor)
        diagnostics = read(ROOT / "GestaltX" / "DiagnosticsEngine.swift")
        self.assertIn("VersionSentinel.state(forBuild: input.device?.osBuild)",
                      diagnostics)

    # -- signed-group evidence ---------------------------------------

    def test_diagnostics_carry_signed_groups(self):
        gxmg = read(GXMG_M)
        self.assertIn('diagnostics[@"signedGroups"] = [GXEntitlementsReader signedAppGroups];',
                      gxmg)
        self.assertIn("signed groups in final signature: %@", gxmg)

    def test_failure_text_appends_signed_group_evidence(self):
        manager = read(MANAGER)
        self.assertIn("static var lastLiveReadFailureDetail: String?", manager)
        self.assertIn("static var lastLiveReadFailureText: String?", manager)
        evidence = body(manager, "func mgCacheGroupEvidence", 1400)
        self.assertIn('diagnostics["signedGroups"]', evidence)
        self.assertIn("GXMGTokenError.noGroup", evidence)
        self.assertIn("GXMGTokenError.parentGrant", evidence)
        helper = body(manager, "func signedGroupEvidence", 700)
        self.assertIn('L("No App Group was found in the final signature.")', helper)
        self.assertIn('L("Signed App Groups found in the final signature: %@")', helper)
        # The negative cache replays the evidence, and both
        # user-facing surfaces use the combined text.
        self.assertIn("dLayerFailure = (code: handle, key: key, detail: detail, at: Date())",
                      manager)
        self.assertIn("DeviceAccessProvider.lastLiveReadFailureText ?? access.unavailableKey.map(AL)",
                      manager)
        catalog = read(CATALOG)
        self.assertIn('"No App Group was found in the final signature."', catalog)
        self.assertIn('"Signed App Groups found in the final signature: %@"', catalog)

    # -- bridging retirement -----------------------------------------

    def test_no_swift_code_calls_hd_cache_directly(self):
        offenders = []
        for path in ROOT.rglob("*.swift"):
            if ".git" in path.parts:
                continue
            if "hd_cache_" in path.read_text(encoding="utf-8", errors="ignore"):
                offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [])
        bridging = read(BRIDGING)
        self.assertNotIn('#import "Splork/CacheTokenAccess.h"', bridging)
        self.assertIn('#import "Splork/GXMGTokenAccess.h"', bridging)

    # The splork diagnostics page (MGCacheExperiment.swift) was an
    # orphan — no navigation path reached it — and was deleted in
    # the 2026-12-29 audit batch 5; its wiring pin is retired with
    # it. The bridging-retirement pin above still guarantees no
    # Swift file calls hd_cache_* directly.

    # -- acquire route order (60000005 doctrine) ------------------

    def test_acquire_route_order_matches_60000005_doctrine(self):
        manager = read(MANAGER)
        acquire = manager.split("static func acquireLiveAccess() throws -> Int64 {", 1)[1]
        acquire = acquire.split("static func releaseLiveAccess", 1)[0]
        # On iOS 27.3+ the acquisition dispatches straight to
        # the D layer; the worse_query loop is only entered below
        # 27.3, where the legacy call shape is unchanged.
        self.assertLess(acquire.index("if mgCacheRouteRequired"),
                        acquire.index("for signedGroup in signedGroups"))
        self.assertIn("var handle = worse_query(target, signedGroup, false, false)",
                      acquire)
        # Both handle kinds release through the one C release —
        # the D-layer handle is the same type3 scope handle.
        self.assertIn("worse_query_release(handle)", manager)


if __name__ == "__main__":
    unittest.main()
