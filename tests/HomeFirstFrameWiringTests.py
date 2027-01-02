"""Wiring checks for the home first-frame repair batch.

Cold-launch home used to stack four chains on the same main
actor: the static tiles sat at opacity 0 behind the section
entrance stagger while their delivery queued, the support
centre recomputed the whole catalogue on every UserDefaults
write, the device read's serial chain decided when the read
row settled, and the root view ran its four due checks
strictly serially inside the launch window — plus three
residual entrances to the synchronous live-access getter.
The batch:

1. the entrance gate is armed only after the home screen's
   first appearance, so the static structure is at rest in
   the first frame (values keep their text placeholders and
   settle one by one);
2. the backup index warms alongside the automatic read
   instead of ahead of it;
3. connect() settles the read row on the previous round's
   cached verdict before the fresh probe starts;
4. the support centre's recompute is debounce-merged
   (250 ms) and its defaults subscription fires only when
   the token store's legacy defaults value actually changed;
5. the three residual synchronous-getter entrances
   (canWriteCurrentDocument, the manager store's
   mayWriteDevice, the restore accessGranted) read the
   bounded probe's cached verdict instead;
6. the root view schedules its due-check round past the
   first frame;
7. every home summary-refresh exit is named and counted
   (HomeSummaryRefreshOutcome + HomeSummaryRefreshLedger),
   so a missing timing receipt names its own exit instead
   of reporting a bare nil.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def body(source, marker, end):
    start = source.index(marker)
    return source[start:source.index(end, start)]


HOME = read("GestaltX/AuroraHomeView.swift")
MANAGER = read("GestaltX/GestaltManager.swift")
SUPPORT = read("GestaltX/FeatureSupport.swift")
ROOT_VIEW = read("GestaltX/AuroraRootView.swift")
INTAKE = read("GestaltX/AuroraDocumentIntake.swift")
ADAPTERS = read("GestaltX/AuroraIntegrationAdapters.swift")


class EntranceGateTests(unittest.TestCase):
    def test_gate_arms_only_after_first_appearance(self):
        self.assertIn("@State private var entranceArmed = false", HOME)
        self.assertIn(
            "private var entranceEnabled: Bool { entranceArmed && snapshotInputs == nil }",
            HOME)
        appear = body(HOME, ".onAppear {", ".onReceive(")
        self.assertIn("entranceArmed = true", appear)
        # Arming happens behind the snapshot guard, so a
        # snapshot host never arms the gate.
        self.assertLess(appear.index("guard snapshotInputs == nil"),
                        appear.index("entranceArmed = true"))

    def test_entrance_mechanism_itself_untouched(self):
        motion = read("GestaltX/LilaMotion.swift")
        self.assertIn("LilaEntranceLedger.shared.claim(key)", motion)
        # Every home entrance (all ten call sites) routes
        # through the one gate; none is hard-enabled.
        self.assertEqual(HOME.count("enabled: entranceEnabled"), 10)
        self.assertNotIn("enabled: true", HOME)


class LaunchParallelismTests(unittest.TestCase):
    def test_backup_index_warms_without_blocking_the_read(self):
        self.assertIn("func warmBackupIndex()", ADAPTERS)
        self.assertIn("Task { await prepareBackupIndex() }", ADAPTERS)
        task = body(INTAKE, ".task {\n            if await openSimulatorFixture()",
                    "private func openSimulatorFixture")
        self.assertIn("session.warmBackupIndex()", task)
        self.assertNotIn("await session.prepareBackupIndex()", task)
        self.assertLess(task.index("session.warmBackupIndex()"),
                        task.index("await autoRead()"))
        # The awaited entry point still exists for consumers
        # that need the index ready (the backups page).
        self.assertIn("await appSession.prepareBackupIndex()",
                      read("GestaltX/BackupsViews.swift"))

    def test_connect_settles_read_row_on_cached_verdict_first(self):
        connect = body(MANAGER, "func connect(showErrorAlert: Bool = true) async",
                       "await reloadBackups()")
        self.assertIn("DeviceAccessProvider.cachedLiveProbeVerdict", connect)
        self.assertIn(
            "updateMobileGestaltAccess(access, liveAvailable: cachedVerdict)",
            connect)
        self.assertLess(
            connect.index("updateMobileGestaltAccess(access, liveAvailable: cachedVerdict)"),
            connect.index("await DeviceAccessProvider.probeLiveAccess()"))


class SupportCentreDebounceTests(unittest.TestCase):
    def test_recompute_is_debounce_merged(self):
        self.assertIn("private static let recomputeDebounce: Duration = .milliseconds(250)",
                      SUPPORT)
        self.assertIn("private func scheduleRecompute()", SUPPORT)
        # Every change trigger routes through the merge; the
        # only direct recompute left is the initial one in
        # init and the debounced call itself.
        self.assertEqual(SUPPORT.count("self?.scheduleRecompute()"), 5)
        self.assertIn("self?.recompute()", SUPPORT)

    def test_defaults_subscription_filters_to_the_token_value(self):
        self.assertIn("private func noteDefaultsChange()", SUPPORT)
        self.assertIn("stringArray(forKey: Self.tokenDefaultsKey)", SUPPORT)
        # The watched key is Hotd0g's legacy token defaults
        # key, pinned together so a rename fails loudly.
        hotd0g = read("GestaltX/Facet/Core/Hotd0g.swift")
        self.assertIn('tokenDefaultsKey = "Facet.sandboxTokens.v1"', hotd0g)
        self.assertIn('tokenDefaultsKey = "Facet.sandboxTokens.v1"', SUPPORT)
        # The subscription no longer recomputes unconditionally.
        init = body(SUPPORT, "init(document: GestaltManager",
                    "func state(for featureID")
        self.assertIn("self?.noteDefaultsChange()", init)
        self.assertNotIn("self?.recompute()", init)


class SynchronousEntranceRemovalTests(unittest.TestCase):
    def test_can_write_reads_the_settled_verdict(self):
        gate = body(MANAGER, "var canWriteCurrentDocument: Bool",
                    "var artworkEditingError")
        self.assertIn(
            "inspectMobileGestaltAccess().canWrite || liveAccessVerdict == true",
            gate)
        self.assertNotIn("liveAccessAvailable", gate)

    def test_store_and_restore_closures_read_the_probe_cache(self):
        self.assertIn(
            "mayWriteDevice: { DeviceAccessProvider.cachedLiveProbeVerdict ?? false }",
            MANAGER)
        self.assertIn(
            "accessGranted: { probedVerdict ?? DeviceAccessProvider.cachedLiveProbeVerdict ?? false }",
            MANAGER)
        self.assertNotIn(
            "mayWriteDevice: { DeviceAccessProvider.liveAccessAvailable }",
            MANAGER)
        self.assertNotIn(
            "accessGranted: { DeviceAccessProvider.liveAccessAvailable }",
            MANAGER)
        # The getter itself stays for its bounded callers
        # (the probe's detached acquisition, the store
        # factory's own wiring).
        self.assertIn("static var liveAccessAvailable: Bool {", MANAGER)
        self.assertIn("mayWriteDevice: { DeviceAccessProvider.liveAccessAvailable }",
                      read("GestaltX/GestaltDocument.swift"))

    def test_restore_refreshes_the_verdict_through_the_bounded_probe(self):
        restore = body(MANAGER, "func restore(_ record: BackupRecord",
                       "accessGranted:")
        # A completed round's verdict is captured for the
        # step, not re-read from the five-second cache when
        # the step runs; a timed-out round captures nothing
        # and the step reads the cache the acquisition fills.
        self.assertIn("if let cached = DeviceAccessProvider.cachedLiveProbeVerdict {",
                      restore)
        self.assertIn("switch await DeviceAccessProvider.probeLiveAccess() {",
                      restore)
        self.assertIn("case .timedOut: probedVerdict = nil", restore)


class RootViewDeferralTests(unittest.TestCase):
    def test_due_checks_are_scheduled_past_the_first_frame(self):
        task = body(ROOT_VIEW, "LilaHangWatchdog.shared.start()",
                    ".alert(L(\"Cloud Backup\")")
        self.assertIn("await Task.yield()", task)
        self.assertLess(task.index("await Task.yield()"),
                        task.index("ForegroundChecksCoordinator.shared.runDueChecks()"))
        # Both triggers still route through the coordinator,
        # exactly two call sites in the file.
        self.assertEqual(
            ROOT_VIEW.count("ForegroundChecksCoordinator.shared.runDueChecks()"), 2)


class RefreshExitObservabilityTests(unittest.TestCase):
    def test_run_returns_a_named_outcome(self):
        self.assertIn("enum HomeSummaryRefreshOutcome: Equatable, Sendable", HOME)
        for token in ("case completed(Duration)", "case cancelledBeforeStart",
                      "case cancelledBeforeReceipt", "var elapsed: Duration?"):
            self.assertIn(token, HOME)
        self.assertIn("async -> HomeSummaryRefreshOutcome", HOME)

    def test_every_exit_is_named_and_counted(self):
        for name in ("entrySnapshotHost", "entrySceneInactive",
                     "entryAlreadyRefreshing", "entrySearchActive",
                     "runCancelledBeforeStart", "branchStorageSkipped",
                     "branchPairingSkipped", "branchSigningSkipped",
                     "runCancelledBeforeReceipt", "receiptOutcomeIncomplete",
                     "receiptCancelled", "receiptSceneInactive",
                     "receiptPublished"):
            self.assertIn("case %s" % name, HOME)
            self.assertIn("record(.%s)" % name, HOME)
        self.assertIn("final class HomeSummaryRefreshLedger", HOME)
        # The receipt still publishes through the same line
        # the older pins freeze.
        refresh = body(HOME, "private func refreshSummary() async",
                       "private func refreshStorageIfNeeded")
        self.assertIn("lastSummaryDuration = elapsed", refresh)
        # Entry rejections are counted per reason, not folded
        # into one combined guard.
        self.assertIn("guard snapshotInputs == nil else {", refresh)
        self.assertIn("guard !refreshingSummary else {", refresh)


if __name__ == "__main__":
    unittest.main()
