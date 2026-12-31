# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000003 home-page freeze repair.

Field reports (iPhone Duo / iOS 27.3 and iPhone 18 Pro Max /
iOS 27.3.1, build 60000002): the home page froze greyed-out —
the static entitlement checks landed (Siri / packet-tunnel /
HealthKit all read "present"), but every state behind the live
access probe stayed unsettled forever: device read "not
checked", free space "not checked", signing expiry unread,
update status stuck on "checking".

Root cause, in LilaShift's own Swift layer: the live-access
verdict behind those states was the synchronous
`DeviceAccessProvider.liveAccessAvailable` getter, evaluated on
the main actor by `refreshDeviceAccess()` / the `connect()` gate
(via `updateMobileGestaltAccess`). One evaluation runs the full
acquisition with no time bound — worse_query per signed group,
then the D layer's hotd0g parent grant (several XPC strategies,
each with semaphore waits of seconds, plus an inode scan), then
up to 120 race attempts per group, all serialized behind the GX
lock. While it ran, the main thread could not land any state at
all; when it finally failed, the next refresh started it again.

The repair keeps the synchronous getter for its remaining
off-main callers (the write gate, detached diagnostics) and adds
a bounded async probe for every user-facing refresh path:
single-flight, detached, explicit 10-second deadline. A denied
round settles with the recorded failure reason; a timed-out
round settles as "not checked" with the reason in the access
note — never as a blocked verdict, and never as a frozen page.
The GX C layer (GX*.m / worse_query.m) and the write chain
(DevicePlistWriter / commit) are deliberately untouched.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "LilaShift" / "GestaltManager.swift"
ESIM = ROOT / "LilaShift" / "ESIMWizard.swift"
MG_CONTROL = ROOT / "LilaShift" / "MGControlViews.swift"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "LilaShift" / "Localizable.xcstrings"

TIMEOUT_KEY = ("Device reading timed out before access could be "
               "confirmed. Try reading again.")
ALL_LOCALES = {"en", "es", "fa", "ja", "ko", "ru", "vi",
               "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"}


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class HomeProbeTimeoutWiringTests(unittest.TestCase):
    def test_bounded_probe_is_single_flight_detached_and_deadlined(self):
        probe = body(read(MANAGER),
                     "static func probeLiveAccess",
                     "@MainActor\nfinal class GestaltManager")
        # Explicit deadline constant, in seconds.
        self.assertIn("static let boundedProbeTimeout: Duration = .seconds(10)",
                      read(MANAGER))
        # A fresh cached verdict answers without a new acquisition.
        self.assertIn("cachedLiveProbeVerdict", probe)
        # Single-flight: an in-flight probe is shared, and the
        # shared task is only created when none is running.
        self.assertIn("if let inFlightLiveProbe", probe)
        self.assertIn("inFlightLiveProbe = created", probe)
        self.assertLess(probe.index("if let inFlightLiveProbe"),
                        probe.index("inFlightLiveProbe = created"))
        # The acquisition itself runs detached (off the caller's
        # actor) through the existing synchronous probe, whose
        # verdict recording and replay cache are reused as-is.
        self.assertIn("Task.detached(priority: .userInitiated)", probe)
        self.assertIn("let verdict = liveAccessAvailable", probe)
        # The wait is a deadline race with a resume-once gate, and
        # a lost race reports the dedicated timeout outcome.
        self.assertIn("withCheckedContinuation", probe)
        self.assertIn("LiveProbeDeadlineGate", probe)
        self.assertIn("gate.resume(.timedOut)", probe)
        self.assertIn("enum LiveProbeOutcome", read(MANAGER))

    def test_state_application_never_probes_synchronously(self):
        update = body(read(MANAGER),
                      "private func updateMobileGestaltAccess",
                      "func connect(showErrorAlert")
        # The verdict is an input now; the full acquisition must
        # not run inside the state application (the freeze site).
        self.assertIn("liveAvailable: Bool", update)
        self.assertNotIn("DeviceAccessProvider.liveAccessAvailable", update)

    def test_authorization_refresh_uses_the_bounded_probe(self):
        manager = read(MANAGER)
        refresh = body(manager,
                       "func refreshMobileGestaltAuthorization() async",
                       "private func applyLiveProbeOutcome")
        self.assertIn("inspectMobileGestaltAccess()", refresh)
        self.assertIn("await DeviceAccessProvider.probeLiveAccess()", refresh)
        # refreshDeviceAccess awaits the async refresh.
        access = body(manager,
                      "func refreshDeviceAccess() async",
                      "func refreshMobileGestaltAuthorization")
        self.assertIn("await refreshMobileGestaltAuthorization()", access)

    def test_probe_outcomes_settle_with_reasons(self):
        settle = body(read(MANAGER),
                      "private func applyLiveProbeOutcome",
                      "private func updateMobileGestaltAccess")
        self.assertIn("updateMobileGestaltAccess(access, liveAvailable: true)",
                      settle)
        self.assertIn("updateMobileGestaltAccess(access, liveAvailable: false)",
                      settle)
        # Timeout: not a denial — the note records the reason and
        # no blocked verdict is applied on this path.
        self.assertIn("case .timedOut", settle)
        self.assertIn('L("' + TIMEOUT_KEY + '")', settle)

    def test_connect_gate_uses_the_bounded_probe(self):
        gate = body(read(MANAGER),
                    "func connect(showErrorAlert: Bool = true) async",
                    "await reloadBackups()")
        self.assertIn("await DeviceAccessProvider.probeLiveAccess()", gate)
        self.assertIn("outcome == .available", gate)
        self.assertIn("applyLiveProbeOutcome(outcome, access: access)", gate)
        # The gate must not evaluate the synchronous probe on the
        # main actor (the launch-time freeze).
        self.assertNotIn("DeviceAccessProvider.liveAccessAvailable", gate)

    def test_pages_await_the_async_refresh(self):
        esim = read(ESIM)
        self.assertIn(".task { await model.refreshMobileGestaltAuthorization() }",
                      esim)
        self.assertIn("Task { await model.refreshMobileGestaltAuthorization() }",
                      esim)
        self.assertIn(".task { await model.refreshMobileGestaltAuthorization() }",
                      read(MG_CONTROL))

    def test_timeout_copy_is_fully_localized(self):
        self.assertIn(TIMEOUT_KEY, read(GENERATOR))
        catalog = json.loads(read(CATALOG))["strings"]
        self.assertIn(TIMEOUT_KEY, catalog)
        locales = catalog[TIMEOUT_KEY]["localizations"]
        self.assertEqual(set(locales), ALL_LOCALES)
        for locale, entry in locales.items():
            with self.subTest(locale=locale):
                self.assertTrue(entry["stringUnit"]["value"].strip())


if __name__ == "__main__":
    unittest.main()
