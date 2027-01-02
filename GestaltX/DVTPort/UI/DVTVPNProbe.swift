// SPDX-License-Identifier: GPL-3.0-only
// LocalDevVPN return probe (audit §4.2–§4.3).
//
// After the user leaves for LocalDevVPN and comes back, the app
// must NOT trust the URL callback (it is a bare app URL
// with no host, path or parameter) and must NOT treat "the
// callback arrived" as "connected" (the 1.0 s callback delay is
// not a connection). The gate is this double probe, polled for
// at most 6 seconds:
//
//   Layer A — `getifaddrs`: a `utun*` interface with an
//     address in 10.7.x.x exists. (An ordinary proxy VPN also
//     raises a utun interface, so A alone proves nothing.)
//   Layer B — TCP connect to 10.7.0.1:49152 (the RemotePairing /
//     RSD port; `DVTLoopbackProbe`). (B alone would miss an
//     interface that is up but routed wrong.)
//
// Both layers must pass. A pass only proves "developer
// services are reachable"; it does not prove simulation works
// (that needs the session confirmation, U-14).
//
// PORT FALLBACK — 49152 is only the DEFAULT RemotePairing
// port: remotepairingd takes whatever ephemeral port iOS
// hands it at listener start (ports are handed out in order
// from 49152), so on some devices the listener answers on a
// later port and 49152 stays silent while the tunnel is
// healthy. The probe therefore has three candidate sources,
// in the order it pays for them: the endpoint's recorded
// port (seeded at launch from the persisted record of the
// last validated port, then the default — see
// `DVTLoopbackEndpoint`), ONE Bonjour discovery round
// (`DVTPairingPortDiscovery`), and a bounded concurrent scan
// of the window above the default port. A candidate from
// any source counts only once the probe itself validates it
// through the tunnel; a validated port is recorded on the
// endpoint (`DVTLoopbackEndpoint.noteDiscoveredPort`), which
// also persists it for the next launch. Only if no source
// produces an answering port does the probe report
// `.interfaceOnly`.
//
// WHOLE-RUN BOUND — one combined run never exceeds
// `combinedBudget` (45 s): a single deadline is taken at
// the start and every stage clamps its waits to the time
// left before it, so the run always settles — with an
// answer, with a full miss, or cut short with the report's
// `deadlineExceeded` set and its coverage fields saying how
// far it got. The bound exists because an unanswered port
// is not always refused fast: on a path where the SYN is
// silently dropped instead of RST (cellular through the
// reflector behaves this way), every sequential attempt
// eats its full timeout, and the old serial scan alone
// could spend 256 × 1.5 s ≈ 384 s — over six minutes of
// "checking" with no result and no progress (real-device
// report, 2027-01-03).
//
// `canOpenURL("localdevvpn://")` is only a weak "is it
// installed" hint (audit U-12: third-party reports of it
// always returning false are unverified) — never a connection
// signal. `NEVPNManager` cannot see LocalDevVPN at all (it only
// manages this app's own configurations), so it is not used.
import Darwin
import Foundation
import UIKit

/// The LocalDevVPN loopback probe (Layers A + B).
enum DVTVPNProbe {
    /// The enable URL: LocalDevVPN connects its tunnel, then
    /// calls back to the bare app URL scheme after 1.0 s.
    static var enableURLString: String {
        var components = URLComponents()
        components.scheme = "localdevvpn"
        components.host = "enable"
        components.queryItems = [URLQueryItem(name: "scheme", value: SharedAppGroups.hostURLScheme)]
        return components.string ?? "localdevvpn://enable"
    }
    /// App Store page (verified 2026-11-30: id 6755608044,
    /// seller Coxson Engineering LLC, free).
    static let appStoreURLString = "https://apps.apple.com/us/app/localdevvpn/id6755608044"

    /// Total poll budget for the combined probe (audit §4.2).
    static let probeBudget: TimeInterval = 6
    /// Per-attempt Layer B timeout inside the poll loop, so one
    /// slow TCP attempt cannot eat the whole budget.
    static let layerBAttemptTimeout: TimeInterval = 2
    /// Delay between poll rounds.
    static let pollInterval: TimeInterval = 0.5
    /// Browse budget for the one Bonjour discovery round that
    /// runs when the interface is up but the default port is
    /// silent. Only paid on that failure path.
    static let discoveryTimeout: TimeInterval = 4
    /// Per-attempt timeout when probing a discovered candidate
    /// port: a listener on the loopback answers or refuses
    /// fast, so this only bounds a blackholed candidate.
    static let discoveredPortAttemptTimeout: TimeInterval = 1.5
    /// Cap on discovered candidates probed per check, so a
    /// crowded LAN cannot stretch the gate.
    static let maxDiscoveredCandidates = 3
    /// Width of the bounded scan window above the default
    /// port. Ports are handed out in order from 49152 (see
    /// the file header), so a listener that started after the
    /// default was taken lands within a modest window above
    /// it; 256 covers that window without turning the
    /// fallback into an open-ended port sweep. The scan flies
    /// `scanConcurrency` probes at once (see there), so even
    /// a window of silently-dropped ports settles in seconds;
    /// the per-attempt timeout bounds a blackholed port.
    static let scanWindowSize: UInt16 = 256
    /// The scan window itself: every port above the default,
    /// up to `scanWindowSize` ports.
    static var scanWindow: ClosedRange<UInt16> {
        (DVTLoopbackEndpoint.port + 1)...(DVTLoopbackEndpoint.port + scanWindowSize)
    }
    /// Hard ceiling for ONE whole combined-probe run — poll,
    /// discovery, candidate probes and scan together. Every
    /// stage clamps its waits to the time left before the
    /// run's deadline, so the ceiling is provable from the
    /// constants alone: no stage starts a wait past it and
    /// every wait ends by it. 45 s leaves generous room for
    /// the worst honest case (6 s poll + 4 s browse + 3 ×
    /// 1.5 s candidates + the scan's 8 concurrent batches ×
    /// 1.5 s ≈ 27 s) while keeping a dead path from spinning
    /// for minutes.
    static let combinedBudget: TimeInterval = 45
    /// How many scan probes fly at once. Each probe is one
    /// bare TCP connect on the loopback — no payload, closed
    /// on answer — so 32 in flight is far below any system
    /// connection pressure, and it walks the 256-port window
    /// in 8 batches: even when every unanswered port is
    /// silently dropped and eats its full 1.5 s timeout, the
    /// window settles in ≈12 s instead of ≈384 s serial.
    static let scanConcurrency = 32

    /// Coarse progress of one combined-probe run, reported
    /// through the `onProgress` callback so the page can name
    /// the stage that is running (and, for the scan, how far
    /// it has got) instead of showing one static "checking"
    /// line for a run that may legitimately take tens of
    /// seconds on a dead path.
    enum Progress: Sendable, Equatable {
        /// Dialling the recorded port, then the default (the
        /// poll stage).
        case polling
        /// The one Bonjour discovery round.
        case discovering
        /// Probing discovery's candidates: settled `done` of
        /// `total` to be probed.
        case probingDiscovered(done: Int, total: Int)
        /// The window scan: `done` of `total` ports settled.
        case scanning(done: Int, total: Int)
    }

    /// Seconds left before `deadline` on `clock`, never
    /// negative. A nil deadline never runs out.
    static func secondsRemaining(
        until deadline: ContinuousClock.Instant?,
        on clock: ContinuousClock
    ) -> TimeInterval {
        guard let deadline else { return .infinity }
        let duration = clock.now.duration(to: deadline).components
        return max(
            0, Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
    }

    enum Result: Sendable, Equatable {
        /// Both layers pass: the tunnel is up and RSD answers.
        case connected
        /// No utun interface in 10.7.x.x: the VPN is not up
        /// (or the interface has not appeared yet).
        case noInterface
        /// The interface is up but the RemotePairing port never
        /// answered — neither the default port nor any port
        /// Bonjour discovery produced: the tunnel is up yet
        /// routed wrong, or the service is not listening.
        /// Not a pairing failure.
        case interfaceOnly
    }

    /// What one combined-probe run actually did, kept so a
    /// failure can be attributed instead of guessed at: which
    /// ports were dialled, whether the Bonjour fallback ran and
    /// what it produced, which window the sequential scan
    /// covered, and which port answered if any did.
    /// Ports are non-secret metadata (see `DVTLogger.info`), so
    /// the whole report is safe to log and to show on the page.
    struct ProbeReport: Sendable, Equatable {
        let result: Result
        /// Every port dialled during the poll, in first-dial
        /// order, de-duplicated.
        let attemptedPorts: [UInt16]
        /// The port that answered, when `result == .connected`.
        let answeredPort: UInt16?
        /// Layer A ever saw a 10.7.x.x utun interface.
        let sawInterface: Bool
        /// The Bonjour discovery round ran (only paid when the
        /// poll spent its budget without an answer).
        let discoveryRan: Bool
        /// Candidate ports discovery produced AND this check
        /// actually probed (empty when discovery did not run
        /// or found nothing).
        let discoveredCandidates: [UInt16]
        /// Bounds of the scan window actually dialled after
        /// discovery produced no answer (first and last port
        /// launched), nil when the scan did not run. The scan
        /// walks a range rather than a candidate list, so the
        /// report keeps its bounds instead of every port it
        /// touched.
        let scanBounds: ClosedRange<UInt16>?
        /// The whole-run deadline (`combinedBudget`) cut the
        /// run short before every stage finished; the other
        /// fields say how far it got. False on every run that
        /// completed, whether it found the port or not.
        let deadlineExceeded: Bool
    }

    // MARK: - Layer A (interface)

    /// True when a `utun*` interface holds an address in
    /// 10.7.x.x. Darwin C API, no entitlement needed.
    static func hasLoopbackInterface() -> Bool {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return false }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let ifa = current.pointee
            defer { cursor = ifa.ifa_next }
            guard let name = ifa.ifa_name,
                  String(cString: name).hasPrefix("utun"),
                  let addr = ifa.ifa_addr,
                  addr.pointee.sa_family == sa_family_t(AF_INET)
            else { continue }
            var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            if String(cString: buffer).hasPrefix("10.7.") { return true }
        }
        return false
    }

    // MARK: - Combined probe

    /// Polls Layers A + B until both pass or the budget is
    /// spent. A Layer B attempt only starts once Layer A has
    /// passed, and each attempt is bounded so the 6 s budget
    /// holds. When the poll ends with the interface up but the
    /// default port silent, one Bonjour discovery round runs
    /// and then the bounded sequential scan (see the file
    /// header): a port either fallback validates through the
    /// tunnel also counts as `.connected`.
    static func probeOrder(cached: UInt16) -> [UInt16] {
        let standard = DVTLoopbackEndpoint.port
        return cached == standard || cached == 0 ? [standard] : [cached, standard]
    }

    static func probeCombined(
        budget: TimeInterval = probeBudget,
        discoverer: DVTPairingPortDiscovering = DVTPairingPortDiscovery()
    ) async -> Result {
        await probeCombinedDetailed(budget: budget, discoverer: discoverer).result
    }

    /// `probeCombined` with its working kept: the report says
    /// which ports were dialled, whether discovery ran and what
    /// it found, and which port answered. A completed run logs
    /// one summary line to `DVTLogger`, so a failed check on a
    /// real device leaves the evidence behind.
    ///
    /// The whole run is bounded by `totalBudget`
    /// (`combinedBudget`): one deadline is taken at the start
    /// and every stage clamps its waits to the time left
    /// before it — the poll gets the earlier of its own budget
    /// and the deadline, the browse runs for at most the time
    /// left, and every candidate / scan attempt is dialled
    /// with the lesser of its stage timeout and the time
    /// left. No stage starts a new wait past the deadline, so
    /// the run always settles by it: with an answer, with a
    /// full miss, or cut short with `deadlineExceeded` set and
    /// the coverage fields saying how far it got.
    static func probeCombinedDetailed(
        budget: TimeInterval = probeBudget,
        totalBudget: TimeInterval = combinedBudget,
        discoverer: DVTPairingPortDiscovering = DVTPairingPortDiscovery(),
        onProgress: (@Sendable (Progress) -> Void)? = nil
    ) async -> ProbeReport {
        // TCP-first (2026-12-22): proxy tunnels (Shadowrocket
        // Include Route, Stash, Egern, sing-box) route
        // 10.7.0.1/32 back without a 10.7.x utun address, so
        // gating Layer B on Layer A misjudged them as down.
        // The direct TCP probe to 10.7.0.1:49152 is the gate;
        // the interface check is only a diagnostic that picks
        // the failure copy.
        // Sleep and timeouts must respect the same monotonic budget. A service
        // discovered before a reboot can disappear; re-test the standard service
        // before doing discovery, rather than retrying only the old endpoint.
        let clock = ContinuousClock()
        let totalDeadline = clock.now.advanced(by: .seconds(max(0, totalBudget)))
        let deadline = min(
            clock.now.advanced(by: .seconds(max(0, budget))), totalDeadline)
        var sawInterface = false
        var attempted: [UInt16] = []
        let cached = DVTLoopbackEndpoint.effectivePort
        var firstPass = true
        onProgress?(.polling)
        while clock.now < deadline && !Task.isCancelled {
            sawInterface = sawInterface || hasLoopbackInterface()
            let candidates = probeOrder(cached: firstPass ? cached : DVTLoopbackEndpoint.port)
            firstPass = false
            for candidate in candidates {
                let remaining = clock.now.duration(to: deadline).components
                let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
                guard seconds > 0, !Task.isCancelled else { break }
                if !attempted.contains(candidate) { attempted.append(candidate) }
                if await DVTLoopbackProbe.probe(port: candidate, timeout: min(seconds, layerBAttemptTimeout)) {
                    guard !Task.isCancelled else {
                        return ProbeReport(
                            result: .noInterface, attemptedPorts: attempted,
                            answeredPort: nil, sawInterface: sawInterface,
                            discoveryRan: false, discoveredCandidates: [],
                            scanBounds: nil, deadlineExceeded: false)
                    }
                    if candidate == DVTLoopbackEndpoint.port { DVTLoopbackEndpoint.resetDiscoveredPort() }
                    let report = ProbeReport(
                        result: .connected, attemptedPorts: attempted,
                        answeredPort: candidate, sawInterface: sawInterface,
                        discoveryRan: false, discoveredCandidates: [],
                        scanBounds: nil, deadlineExceeded: false)
                    DVTLogger.info("probe: \(report.summary)")
                    return report
                }
            }
            if clock.now < deadline {
                try? await clock.sleep(until: min(deadline, clock.now.advanced(by: .seconds(pollInterval))))
            }
        }
        if !Task.isCancelled {
            // Both fallback stages get the run's deadline and
            // a probe clamped to the time left before it, so
            // neither can start or extend a wait past it.
            let clampedProbe: @Sendable (UInt16) async -> Bool = { port in
                await DVTLoopbackProbe.probe(
                    port: port,
                    timeout: min(
                        DVTVPNProbe.discoveredPortAttemptTimeout,
                        DVTVPNProbe.secondsRemaining(
                            until: totalDeadline, on: clock)))
            }
            onProgress?(.discovering)
            let outcome = await probeDiscoveredEndpointDetailed(
                discoverer: discoverer, deadline: totalDeadline,
                onProgress: onProgress, probe: clampedProbe)
            if let answered = outcome.answeredPort {
                let report = ProbeReport(
                    result: .connected, attemptedPorts: attempted,
                    answeredPort: answered, sawInterface: sawInterface,
                    discoveryRan: true, discoveredCandidates: outcome.candidates,
                    scanBounds: nil, deadlineExceeded: false)
                DVTLogger.info("probe: \(report.summary)")
                return report
            }
            let scan = await probeScannedEndpointDetailed(
                deadline: totalDeadline, onProgress: onProgress,
                probe: clampedProbe)
            if let answered = scan.answeredPort {
                let report = ProbeReport(
                    result: .connected, attemptedPorts: attempted,
                    answeredPort: answered, sawInterface: sawInterface,
                    discoveryRan: true, discoveredCandidates: outcome.candidates,
                    scanBounds: scan.bounds, deadlineExceeded: false)
                DVTLogger.info("probe: \(report.summary)")
                return report
            }
            let report = ProbeReport(
                result: sawInterface ? .interfaceOnly : .noInterface,
                attemptedPorts: attempted, answeredPort: nil,
                sawInterface: sawInterface, discoveryRan: true,
                discoveredCandidates: outcome.candidates,
                scanBounds: scan.bounds,
                deadlineExceeded: outcome.deadlineExceeded || scan.deadlineExceeded)
            DVTLogger.info("probe: \(report.summary)")
            return report
        }
        return ProbeReport(
            result: sawInterface ? .interfaceOnly : .noInterface,
            attemptedPorts: attempted, answeredPort: nil,
            sawInterface: sawInterface, discoveryRan: false,
            discoveredCandidates: [], scanBounds: nil, deadlineExceeded: false)
    }

    /// The port-discovery fallback: asks `discoverer` for
    /// candidate ports, probes each at 10.7.0.1 through the
    /// tunnel, and records + returns the first that answers.
    /// Returns nil when discovery finds nothing or no
    /// candidate answers. Split out from `probeCombined` so
    /// the selection logic is unit-testable with fakes.
    static func probeDiscoveredEndpoint(
        discoverer: DVTPairingPortDiscovering,
        probe: @Sendable (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> UInt16? {
        await probeDiscoveredEndpointDetailed(discoverer: discoverer, probe: probe).answeredPort
    }

    /// What one discovery round produced: the candidate ports
    /// it actually probed (discovery can yield more than the
    /// per-check cap; unprobed candidates are not reported, so
    /// no surface can claim they were tried) and the one that
    /// answered, if any. Split out so the probe report can name
    /// the candidates even when none of them answered.
    struct DiscoveredProbeOutcome: Sendable, Equatable {
        let answeredPort: UInt16?
        let candidates: [UInt16]
        /// The caller's whole-run deadline stopped this stage
        /// before the browse or the candidate probes finished.
        let deadlineExceeded: Bool
    }

    static func probeDiscoveredEndpointDetailed(
        discoverer: DVTPairingPortDiscovering,
        deadline: ContinuousClock.Instant? = nil,
        onProgress: (@Sendable (Progress) -> Void)? = nil,
        probe: @Sendable (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> DiscoveredProbeOutcome {
        let clock = ContinuousClock()
        // The browse gets only the time left before the
        // caller's deadline; with no deadline it keeps its
        // own `discoveryTimeout` bound, as before.
        let browseTimeout = min(
            discoveryTimeout, secondsRemaining(until: deadline, on: clock))
        var deadlineExceeded = browseTimeout <= 0
        let candidates = browseTimeout > 0
            ? await discoverer.discoverCandidatePorts(timeout: browseTimeout)
            : []
        DVTLogger.info("probe discovery: \(candidates.count) candidate(s)"
            + (candidates.isEmpty ? "" : " \(candidates.map { String($0) }.joined(separator: ","))"))
        var probed: [UInt16] = []
        let probedTotal = min(candidates.count, maxDiscoveredCandidates)
        for candidate in candidates.prefix(maxDiscoveredCandidates) {
            if Task.isCancelled {
                return DiscoveredProbeOutcome(
                    answeredPort: nil, candidates: probed,
                    deadlineExceeded: deadlineExceeded)
            }
            if secondsRemaining(until: deadline, on: clock) <= 0 {
                deadlineExceeded = true
                break
            }
            probed.append(candidate)
            onProgress?(.probingDiscovered(done: probed.count, total: probedTotal))
            if await probe(candidate) {
                guard !Task.isCancelled else {
                    return DiscoveredProbeOutcome(
                        answeredPort: nil, candidates: probed,
                        deadlineExceeded: deadlineExceeded)
                }
                DVTLoopbackEndpoint.noteDiscoveredPort(candidate)
                return DiscoveredProbeOutcome(
                    answeredPort: candidate, candidates: probed,
                    deadlineExceeded: false)
            }
        }
        return DiscoveredProbeOutcome(
            answeredPort: nil, candidates: probed,
            deadlineExceeded: deadlineExceeded)
    }

    /// The scan fallback: dials every port in `scanWindow`
    /// at 10.7.0.1 through the tunnel and records + returns
    /// the first that answers. Runs only after the discovery
    /// round produced no answer — the browse needs a
    /// local-network interface, so on a path without one it
    /// finds nothing by construction, while the listener
    /// still sits in the window above the default port
    /// (ports are handed out in order). Returns nil when the
    /// whole window stays silent; that outcome is reported
    /// as the window that was covered, nothing more. Split
    /// out from `probeCombined` so the selection logic is
    /// unit-testable with fakes.
    static func probeScannedEndpoint(
        probe: @escaping @Sendable (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> UInt16? {
        await probeScannedEndpointDetailed(probe: probe).answeredPort
    }

    /// What one scan round did: the port that answered, if
    /// any, and the bounds of the window it actually dialled
    /// (first and last port launched — short of the full
    /// window when a port answered early, the check was
    /// cancelled, or the caller's deadline stopped it).
    /// Split out so the probe report can name the covered
    /// window even when nothing answered.
    struct ScannedProbeOutcome: Sendable, Equatable {
        let answeredPort: UInt16?
        let bounds: ClosedRange<UInt16>?
        /// The caller's whole-run deadline stopped the scan
        /// before the whole window settled.
        let deadlineExceeded: Bool
    }

    /// The concurrent form of the scan: up to
    /// `scanConcurrency` probes in flight, launched in
    /// ascending port order. The winner keeps the serial
    /// scan's meaning — the smallest port the probe itself
    /// validated through the tunnel (an answer is never
    /// trusted from any other signal) — and the first
    /// validated answer cancels every probe still in flight.
    /// Cancelled probes still settle by their own per-attempt
    /// timer (a checked continuation ignores cancellation),
    /// so the drain after an answer or the deadline costs at
    /// most one attempt timeout, inside the caller's budget
    /// accounting: the caller clamps each attempt to the time
    /// left before the deadline. The probe is `@Sendable`
    /// throughout this file for the same reason: the scan
    /// flies it from concurrent child tasks, so a probe that
    /// captured mutable state would race with itself. The
    /// scan pair's probe is also `@escaping` — the task
    /// group's child closures capture it, and the
    /// `probeScannedEndpoint` wrapper hands its own
    /// parameter over to this one. The discovery pair keeps
    /// the plain form: it only ever calls its probe in
    /// line, in sequence, so nothing captures it.
    static func probeScannedEndpointDetailed(
        deadline: ContinuousClock.Instant? = nil,
        onProgress: (@Sendable (Progress) -> Void)? = nil,
        probe: @escaping @Sendable (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> ScannedProbeOutcome {
        let clock = ContinuousClock()
        let window = Array(scanWindow)
        let total = window.count
        var launchedThrough: UInt16?
        var settled = 0
        var answered: UInt16?
        var deadlineExceeded = false
        await withTaskGroup(of: (UInt16, Bool).self) { group in
            var nextIndex = 0
            while nextIndex < total && nextIndex < scanConcurrency {
                if Task.isCancelled { break }
                if secondsRemaining(until: deadline, on: clock) <= 0 {
                    deadlineExceeded = true
                    break
                }
                let port = window[nextIndex]
                nextIndex += 1
                launchedThrough = port
                group.addTask { (port, await probe(port)) }
            }
            while let (port, ok) = await group.next() {
                settled += 1
                onProgress?(.scanning(done: settled, total: total))
                if ok {
                    if answered == nil || port < answered! {
                        answered = port
                    }
                    group.cancelAll()
                    continue
                }
                guard answered == nil, !Task.isCancelled else { continue }
                if secondsRemaining(until: deadline, on: clock) <= 0 {
                    deadlineExceeded = true
                    group.cancelAll()
                    continue
                }
                if nextIndex < total {
                    let port = window[nextIndex]
                    nextIndex += 1
                    launchedThrough = port
                    group.addTask { (port, await probe(port)) }
                }
            }
        }
        let bounds = window.first.flatMap { lower in
            launchedThrough.map { lower...$0 }
        }
        if let candidate = answered, !Task.isCancelled {
            DVTLoopbackEndpoint.noteDiscoveredPort(candidate)
            DVTLogger.info("probe scan: answered=\(candidate)")
            return ScannedProbeOutcome(
                answeredPort: candidate, bounds: bounds,
                deadlineExceeded: false)
        }
        if settled < total && !Task.isCancelled {
            // The window did not settle and nothing cancelled
            // the run: only the deadline stops the scan early.
            deadlineExceeded = true
        }
        DVTLogger.info("probe scan: no answer"
            + (bounds.map { " in \($0.lowerBound)-\($0.upperBound)" } ?? "")
            + (deadlineExceeded ? " (deadline)" : ""))
        return ScannedProbeOutcome(
            answeredPort: nil, bounds: bounds,
            deadlineExceeded: deadlineExceeded)
    }

    // MARK: - Opening LocalDevVPN

    /// Weak "is it installed" hint only (audit U-12). Requires
    /// `LSApplicationQueriesSchemes` += `localdevvpn` in
    /// Configuration/App-Info.plist; without it this is always
    /// false on iOS 9+.
    static var canOpenLocalDevVPN: Bool {
        guard let url = URL(string: "localdevvpn://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    /// Opens LocalDevVPN with the host app’s callback scheme (connect;
    /// idempotent when already connected). Returns false only
    /// when the URL cannot be opened at all — in that case the
    /// UI must say "LocalDevVPN is not installed" and offer
    /// the App Store link plus the manual-open guidance.
    /// The caller must never treat "opened" as "connected".
    @discardableResult
    static func openEnableURL() -> Bool {
        guard let url = URL(string: enableURLString) else { return false }
        guard UIApplication.shared.canOpenURL(url) else { return false }
        UIApplication.shared.open(url)
        return true
    }

    /// Opens the LocalDevVPN App Store page.
    static func openAppStorePage() {
        guard let url = URL(string: appStoreURLString) else { return }
        UIApplication.shared.open(url)
    }
}

extension DVTVPNProbe.ProbeReport {
    /// One-line, non-secret rendering for the log and the
    /// page's diagnostic line: ports dialled, interface seen,
    /// discovery outcome, scan coverage, and the verdict.
    var summary: String {
        let ports = attemptedPorts.map { String($0) }.joined(separator: ",")
        var line = "result=\(result) ports=[\(ports)] interface=\(sawInterface ? "yes" : "no")"
        if discoveryRan {
            let found = discoveredCandidates.map { String($0) }.joined(separator: ",")
            line += " discovery=[\(found)]"
        } else {
            line += " discovery=skipped"
        }
        if let scanBounds {
            line += " scan=[\(scanBounds.lowerBound)-\(scanBounds.upperBound)]"
        } else {
            line += " scan=skipped"
        }
        if deadlineExceeded { line += " deadline=exceeded" }
        if let answeredPort { line += " answered=\(answeredPort)" }
        return line
    }
}
