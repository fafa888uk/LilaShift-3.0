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
// (`DVTPairingPortDiscovery`), and a bounded sequential scan
// of the window above the default port. A candidate from
// any source counts only once the probe itself validates it
// through the tunnel; a validated port is recorded on the
// endpoint (`DVTLoopbackEndpoint.noteDiscoveredPort`), which
// also persists it for the next launch. Only if no source
// produces an answering port does the probe report
// `.interfaceOnly`.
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
    /// Width of the bounded sequential scan window above
    /// the default port. Ports are handed out in order from
    /// 49152 (see the file header), so a listener that
    /// started after the default was taken lands within a
    /// modest window above it; 256 covers that window
    /// without turning the fallback into an open-ended port
    /// sweep. A non-listening port on the loopback refuses
    /// immediately, so the window is walked quickly; the
    /// per-attempt timeout only bounds a blackholed port.
    static let scanWindowSize: UInt16 = 256
    /// The scan window itself: every port above the default,
    /// up to `scanWindowSize` ports.
    static var scanWindow: ClosedRange<UInt16> {
        (DVTLoopbackEndpoint.port + 1)...(DVTLoopbackEndpoint.port + scanWindowSize)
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
        /// Bounds of the sequential scan window actually
        /// dialled after discovery produced no answer (first
        /// and last port dialled), nil when the scan did not
        /// run. The scan walks a range rather than a candidate
        /// list, so the report keeps its bounds instead of
        /// every port it touched.
        let scanBounds: ClosedRange<UInt16>?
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
    static func probeCombinedDetailed(
        budget: TimeInterval = probeBudget,
        discoverer: DVTPairingPortDiscovering = DVTPairingPortDiscovery()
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
        let deadline = clock.now.advanced(by: .seconds(max(0, budget)))
        var sawInterface = false
        var attempted: [UInt16] = []
        let cached = DVTLoopbackEndpoint.effectivePort
        var firstPass = true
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
                            scanBounds: nil)
                    }
                    if candidate == DVTLoopbackEndpoint.port { DVTLoopbackEndpoint.resetDiscoveredPort() }
                    let report = ProbeReport(
                        result: .connected, attemptedPorts: attempted,
                        answeredPort: candidate, sawInterface: sawInterface,
                        discoveryRan: false, discoveredCandidates: [],
                        scanBounds: nil)
                    DVTLogger.info("probe: \(report.summary)")
                    return report
                }
            }
            if clock.now < deadline {
                try? await clock.sleep(until: min(deadline, clock.now.advanced(by: .seconds(pollInterval))))
            }
        }
        if !Task.isCancelled {
            let outcome = await probeDiscoveredEndpointDetailed(discoverer: discoverer)
            if let answered = outcome.answeredPort {
                let report = ProbeReport(
                    result: .connected, attemptedPorts: attempted,
                    answeredPort: answered, sawInterface: sawInterface,
                    discoveryRan: true, discoveredCandidates: outcome.candidates,
                    scanBounds: nil)
                DVTLogger.info("probe: \(report.summary)")
                return report
            }
            let scan = await probeScannedEndpointDetailed()
            if let answered = scan.answeredPort {
                let report = ProbeReport(
                    result: .connected, attemptedPorts: attempted,
                    answeredPort: answered, sawInterface: sawInterface,
                    discoveryRan: true, discoveredCandidates: outcome.candidates,
                    scanBounds: scan.bounds)
                DVTLogger.info("probe: \(report.summary)")
                return report
            }
            let report = ProbeReport(
                result: sawInterface ? .interfaceOnly : .noInterface,
                attemptedPorts: attempted, answeredPort: nil,
                sawInterface: sawInterface, discoveryRan: true,
                discoveredCandidates: outcome.candidates,
                scanBounds: scan.bounds)
            DVTLogger.info("probe: \(report.summary)")
            return report
        }
        return ProbeReport(
            result: sawInterface ? .interfaceOnly : .noInterface,
            attemptedPorts: attempted, answeredPort: nil,
            sawInterface: sawInterface, discoveryRan: false,
            discoveredCandidates: [], scanBounds: nil)
    }

    /// The port-discovery fallback: asks `discoverer` for
    /// candidate ports, probes each at 10.7.0.1 through the
    /// tunnel, and records + returns the first that answers.
    /// Returns nil when discovery finds nothing or no
    /// candidate answers. Split out from `probeCombined` so
    /// the selection logic is unit-testable with fakes.
    static func probeDiscoveredEndpoint(
        discoverer: DVTPairingPortDiscovering,
        probe: (UInt16) async -> Bool = { port in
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
    }

    static func probeDiscoveredEndpointDetailed(
        discoverer: DVTPairingPortDiscovering,
        probe: (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> DiscoveredProbeOutcome {
        let candidates = await discoverer.discoverCandidatePorts(
            timeout: discoveryTimeout)
        DVTLogger.info("probe discovery: \(candidates.count) candidate(s)"
            + (candidates.isEmpty ? "" : " \(candidates.map { String($0) }.joined(separator: ","))"))
        var probed: [UInt16] = []
        for candidate in candidates.prefix(maxDiscoveredCandidates) {
            if Task.isCancelled { return DiscoveredProbeOutcome(answeredPort: nil, candidates: probed) }
            probed.append(candidate)
            if await probe(candidate) {
                guard !Task.isCancelled else {
                    return DiscoveredProbeOutcome(answeredPort: nil, candidates: probed)
                }
                DVTLoopbackEndpoint.noteDiscoveredPort(candidate)
                return DiscoveredProbeOutcome(answeredPort: candidate, candidates: probed)
            }
        }
        return DiscoveredProbeOutcome(answeredPort: nil, candidates: probed)
    }

    /// The sequential-scan fallback: dials every port in
    /// `scanWindow` at 10.7.0.1 through the tunnel, in order,
    /// and records + returns the first that answers. Runs
    /// only after the discovery round produced no answer —
    /// the browse needs a local-network interface, so on a
    /// path without one it finds nothing by construction,
    /// while the listener still sits in the window above the
    /// default port (ports are handed out in order). Returns
    /// nil when the whole window stays silent; that outcome
    /// is reported as the window that was covered, nothing
    /// more. Split out from `probeCombined` so the selection
    /// logic is unit-testable with fakes.
    static func probeScannedEndpoint(
        probe: (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> UInt16? {
        await probeScannedEndpointDetailed(probe: probe).answeredPort
    }

    /// What one scan round did: the port that answered, if
    /// any, and the bounds of the window it actually dialled
    /// (first and last port touched — short of the full
    /// window when a port answered early or the check was
    /// cancelled). Split out so the probe report can name the
    /// covered window even when nothing answered.
    struct ScannedProbeOutcome: Sendable, Equatable {
        let answeredPort: UInt16?
        let bounds: ClosedRange<UInt16>?
    }

    static func probeScannedEndpointDetailed(
        probe: (UInt16) async -> Bool = { port in
            await DVTLoopbackProbe.probe(
                port: port, timeout: DVTVPNProbe.discoveredPortAttemptTimeout)
        }
    ) async -> ScannedProbeOutcome {
        var first: UInt16?
        var last: UInt16?
        for candidate in scanWindow {
            if Task.isCancelled { break }
            if first == nil { first = candidate }
            last = candidate
            if await probe(candidate) {
                guard !Task.isCancelled else {
                    return ScannedProbeOutcome(
                        answeredPort: nil,
                        bounds: first.map { $0...candidate })
                }
                DVTLoopbackEndpoint.noteDiscoveredPort(candidate)
                DVTLogger.info("probe scan: answered=\(candidate)")
                return ScannedProbeOutcome(
                    answeredPort: candidate,
                    bounds: first.map { $0...candidate })
            }
        }
        let bounds = first.flatMap { lower in last.map { lower...$0 } }
        DVTLogger.info("probe scan: no answer"
            + (bounds.map { " in \($0.lowerBound)-\($0.upperBound)" } ?? ""))
        return ScannedProbeOutcome(answeredPort: nil, bounds: bounds)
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
        if let answeredPort { line += " answered=\(answeredPort)" }
        return line
    }
}
