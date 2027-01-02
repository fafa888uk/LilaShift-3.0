# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the combined-probe whole-run
deadline, the concurrent scan, and the visible progress.

Device evidence (2027-01-03, iPhone Air / iOS 27.0.1,
build4): on cellular-only the DVT check spun forever with
no result, while Wi-Fi completed. Diagnosis from the code:
no single wait was unbounded — every NWConnection probe
settles by its own dispatch timer (the #564 bound), and the
poll (6 s), browse (4 s) and candidate (3 x 1.5 s) stages
each had a bound — but the sequential scan had NO stage
deadline and the run had NO total deadline: 256 ports x
1.5 s = 384 s worst case when unanswered ports are silently
dropped instead of refused (the cellular-through-reflector
behaviour; on Wi-Fi an unanswered port is RST at once and
the window walks in well under a second). One probe run
could therefore take 6 + 4 + 4.5 + 384 = 398.5 s, and the
view model's single automatic re-probe could double that
to ~808 s — with one static "checking" line on the page,
indistinguishable from a hang.

Fix pinned here:
- one whole-run deadline (`combinedBudget` = 45 s) taken
  at the start of `probeCombinedDetailed`; the poll gets
  the earlier of its own budget and that deadline, both
  fallback stages receive the deadline, and the attempts
  they launch are clamped to the time left before it, so
  the total is provable from the constants;
- the scan is concurrent (task group, `scanConcurrency`
  = 32 in flight, launched in ascending order), the
  winner is the smallest port the probe itself validated,
  and the first validated answer cancels the rest;
- both stage outcomes and the probe report carry
  `deadlineExceeded`, the summary renders it, and the
  failure detail on the page names the scan coverage —
  complete, or cut short with the covered bounds;
- the probe reports stage progress and the view model
  publishes it as a line under the existing checking
  state, cleared when the check settles.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTVPNProbe.swift"
TRANSPORT = ROOT / "GestaltX" / "DVTPort" / "Core" / "DVTTransport.swift"
VIEW_MODEL = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationViewModel.swift"
PAGE = ROOT / "GestaltX" / "DVTPort" / "UI" / "DVTLocationPage.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def region(text, start, end):
    return text[text.index(start):text.index(end)]


class DVTProbeDeadlineWiringTests(unittest.TestCase):
    # MARK: - Whole-run deadline

    def test_combined_budget_constant_is_45_seconds(self):
        probe = read(PROBE)
        self.assertIn("static let combinedBudget: TimeInterval = 45", probe)
        self.assertIn("static let scanConcurrency = 32", probe)

    def test_combined_probe_takes_one_deadline_for_the_whole_run(self):
        probe = read(PROBE)
        combined = region(
            probe, "static func probeCombinedDetailed",
            "/// The port-discovery fallback")
        self.assertIn("totalBudget: TimeInterval = combinedBudget", combined)
        self.assertIn(
            "let totalDeadline = clock.now.advanced(by: .seconds(max(0, totalBudget)))",
            combined)
        # The poll gets the earlier of its own budget and the
        # whole-run deadline.
        self.assertIn("let deadline = min(", combined)
        self.assertIn("totalDeadline)", combined)

    def test_fallback_attempts_are_clamped_to_the_time_left(self):
        probe = read(PROBE)
        combined = region(
            probe, "static func probeCombinedDetailed",
            "/// The port-discovery fallback")
        # Both fallback stages receive the run's deadline and
        # a probe whose timeout is the lesser of the stage
        # timeout and the time left before that deadline.
        self.assertEqual(combined.count("deadline: totalDeadline"), 2)
        self.assertIn("DVTVPNProbe.secondsRemaining(", combined)
        self.assertIn("DVTVPNProbe.discoveredPortAttemptTimeout", combined)

    def test_every_wait_keeps_its_own_bound(self):
        # The per-connection probe still settles by its own
        # dispatch timer even when its callback never fires
        # (the #564 mechanism the whole bound rests on).
        transport = read(TRANSPORT)
        connect = transport[transport.index("private static func connectOnce"):]
        self.assertIn("DispatchWorkItem", connect)
        self.assertIn("continuation.resume(returning: false)", connect)
        probe = read(PROBE)
        # Poll attempts stay capped per attempt, the browse
        # keeps its own timeout constant, and the discovery
        # stage clamps the browse to the time left.
        self.assertIn("static let layerBAttemptTimeout: TimeInterval = 2", probe)
        self.assertIn("static let discoveryTimeout: TimeInterval = 4", probe)
        discovered = region(
            probe, "static func probeDiscoveredEndpointDetailed",
            "/// The scan fallback")
        self.assertIn("let browseTimeout = min(", discovered)
        self.assertIn("secondsRemaining(until: deadline, on: clock)", discovered)

    def test_deadline_outcome_is_reported_end_to_end(self):
        probe = read(PROBE)
        self.assertIn("let deadlineExceeded: Bool", probe)
        self.assertIn('line += " deadline=exceeded"', probe)
        combined = region(
            probe, "static func probeCombinedDetailed",
            "/// The port-discovery fallback")
        self.assertIn(
            "deadlineExceeded: outcome.deadlineExceeded || scan.deadlineExceeded",
            combined)

    # MARK: - Concurrent scan

    def test_scan_is_a_bounded_task_group(self):
        probe = read(PROBE)
        scan = region(
            probe, "static func probeScannedEndpointDetailed",
            "// MARK: - Opening LocalDevVPN")
        self.assertIn("await withTaskGroup(of: (UInt16, Bool).self)", scan)
        self.assertIn("nextIndex < scanConcurrency", scan)
        self.assertIn("group.addTask { (port, await probe(port)) }", scan)
        self.assertNotIn("for candidate in scanWindow", scan)

    def test_scan_winner_is_the_smallest_validated_answer(self):
        probe = read(PROBE)
        scan = region(
            probe, "static func probeScannedEndpointDetailed",
            "// MARK: - Opening LocalDevVPN")
        # A later-settling smaller port still wins, and the
        # first validated answer cancels the rest in flight.
        self.assertIn("if answered == nil || port < answered!", scan)
        self.assertIn("group.cancelAll()", scan)
        self.assertIn("DVTLoopbackEndpoint.noteDiscoveredPort(candidate)", scan)

    def test_scan_stops_launching_at_the_deadline(self):
        probe = read(PROBE)
        scan = region(
            probe, "static func probeScannedEndpointDetailed",
            "// MARK: - Opening LocalDevVPN")
        self.assertIn("deadline: ContinuousClock.Instant? = nil", scan)
        self.assertIn("secondsRemaining(until: deadline, on: clock) <= 0", scan)
        self.assertIn("deadlineExceeded = true", scan)

    # MARK: - Visible progress

    def test_probe_reports_stage_progress(self):
        probe = read(PROBE)
        self.assertIn("enum Progress: Sendable, Equatable", probe)
        self.assertIn("case polling", probe)
        self.assertIn("case discovering", probe)
        self.assertIn("case probingDiscovered(done: Int, total: Int)", probe)
        self.assertIn("case scanning(done: Int, total: Int)", probe)
        combined = region(
            probe, "static func probeCombinedDetailed",
            "/// The port-discovery fallback")
        self.assertIn("onProgress?(.polling)", combined)
        self.assertIn("onProgress?(.discovering)", combined)
        scan = region(
            probe, "static func probeScannedEndpointDetailed",
            "// MARK: - Opening LocalDevVPN")
        self.assertIn("onProgress?(.scanning(done: settled, total: total))", scan)

    def test_view_model_publishes_and_clears_progress(self):
        vm = read(VIEW_MODEL)
        self.assertIn("@Published private(set) var probeProgress: String?", vm)
        self.assertIn("func makeProbeProgressHandler()", vm)
        self.assertIn("probeProgress = nil", vm)
        for text in ("正在尝试已存端口…", "正在广播搜索本机服务…",
                     "正在验证发现的端口", "正在扫描端口"):
            self.assertIn(text, vm)

    def test_page_shows_progress_under_the_checking_state(self):
        page = read(PAGE)
        checking = region(page, "case .checking:", "case .connected:")
        self.assertIn("if let probeProgress = viewModel.probeProgress", checking)
        self.assertIn("Text(probeProgress)", checking)

    def test_failure_detail_names_the_scan_coverage(self):
        vm = read(VIEW_MODEL)
        detail = region(vm, "private static func probeFailureDetail",
                        "/// M6 re-check")
        self.assertIn("report.scanBounds", detail)
        self.assertIn("端口扫描超时未完成（已覆盖", detail)
        self.assertIn("端口扫描 ", detail)
        self.assertIn("均无应答", detail)

    def test_progress_text_is_nonisolated_and_probes_are_sendable(self):
        # Build #24 failed on exactly one error: the @Sendable
        # progress handler called the main-actor-isolated
        # `probeProgressText` from a synchronous nonisolated
        # context. The function is pure (the stage plus the
        # copy constants), so it is nonisolated; the pin keeps
        # it that way. The probe closures are @Sendable for
        # the matching reason: the concurrent scan flies the
        # probe from child tasks, so a probe capturing mutable
        # state would race with itself.
        vm = read(VIEW_MODEL)
        self.assertIn("private nonisolated static func probeProgressText", vm)
        probe = read(PROBE)
        # Two of the four probe parameters are the scan pair,
        # whose probe the task group captures — those carry
        # @escaping as well (see the escaping test below).
        # The discovery pair only calls its probe in line and
        # keeps the plain form.
        self.assertEqual(
            probe.count("probe: @escaping @Sendable (UInt16) async -> Bool"), 2)
        self.assertEqual(
            probe.count("probe: @Sendable (UInt16) async -> Bool"), 2)
        self.assertIn("let clampedProbe: @Sendable (UInt16) async -> Bool",
                      probe)
        self.assertNotIn("probe: (UInt16) async -> Bool", probe)

    def test_scan_probes_are_escaping_because_the_task_group_captures_them(self):
        # Build #25 failed at the export step on exactly two
        # errors, both in the scan: "escaping closure captures
        # non-escaping parameter 'probe'" at the two
        # `group.addTask` lines. The @Sendable batch had
        # flown the probe from the group's child closures
        # without declaring the parameter @escaping; the
        # wrapper needs it too, because it hands its own
        # parameter over to the detailed form's @escaping
        # one. The pins below keep both declarations in the
        # escaping form, and keep the discovery pair in the
        # plain form its in-line use matches.
        probe = read(PROBE)
        wrapper = region(
            probe, "static func probeScannedEndpoint(",
            "/// What one scan round did")
        self.assertIn(
            "probe: @escaping @Sendable (UInt16) async -> Bool", wrapper)
        scan = region(
            probe, "static func probeScannedEndpointDetailed",
            "// MARK: - Opening LocalDevVPN")
        self.assertIn(
            "probe: @escaping @Sendable (UInt16) async -> Bool", scan)
        self.assertEqual(
            scan.count("group.addTask { (port, await probe(port)) }"), 2)
        discovered_wrapper = region(
            probe, "static func probeDiscoveredEndpoint(",
            "/// What one discovery round produced")
        self.assertIn(
            "probe: @Sendable (UInt16) async -> Bool", discovered_wrapper)
        self.assertNotIn("@escaping", discovered_wrapper)
        discovered = region(
            probe, "static func probeDiscoveredEndpointDetailed",
            "/// The scan fallback")
        self.assertIn(
            "probe: @Sendable (UInt16) async -> Bool", discovered)
        self.assertNotIn("@escaping", discovered)
        # The in-line sequential call is the discovery
        # probe's only use — the reason the plain form is
        # the matching declaration there.
        self.assertIn("if await probe(candidate)", discovered)

    def test_progress_callbacks_stay_plain_sendable(self):
        # All three detailed probes take the same optional
        # progress callback. It is only ever called in line
        # (the scan calls it from the group's drain loop,
        # not from a child task) and handed from one
        # non-escaping parameter to another, so the plain
        # @Sendable form is the matching declaration: an
        # @escaping variant would change the pinned string
        # and break the count.
        probe = read(PROBE)
        self.assertEqual(
            probe.count("onProgress: (@Sendable (Progress) -> Void)? = nil"), 3)

    def test_view_model_gpx_operation_stays_escaping_sendable(self):
        # The view model's one declared closure parameter:
        # `runGPX` stores its operation in a Task, so the
        # @escaping @Sendable form is the matching
        # declaration and stays pinned. The page declares no
        # closure parameters at all.
        vm = read(VIEW_MODEL)
        self.assertIn(
            "_ operation: @escaping @Sendable () throws -> GPXWorkResult", vm)
        page = read(PAGE)
        self.assertNotIn("@escaping", page)


if __name__ == "__main__":
    unittest.main()
