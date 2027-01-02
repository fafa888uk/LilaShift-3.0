// SPDX-License-Identifier: GPL-3.0-only
// Bonjour discovery of the device's real RemotePairing port.
//
// The RPPairing listener (remotepairingd) does NOT guarantee
// port 49152: iOS hands TCP ports out in order starting at
// 49152 (`net.inet.tcp.randomize_ports` is 0), so a listener
// that starts after something else took 49152 lands on a
// later port, and the default port stays silent while the
// LocalDevVPN tunnel itself is healthy. The ecosystem
// precedent (StikJIT, LocSim, siboot, the RPPairing protocol
// spec §2c) is to discover the real port from the device's
// `_remotepairing._tcp` Bonjour advertisement.
//
// Discovery only yields CANDIDATE ports. A candidate is
// never trusted on its own: `DVTVPNProbe` validates each one
// by probing 10.7.0.1:<port> through the tunnel, and only
// this device's listener can answer through the tunnel, so
// an advertisement overheard from another device on the LAN
// cannot redirect the engine. Only a validated port is
// recorded in `DVTLoopbackEndpoint`.
//
// This browse is also the ONLY source of non-default
// candidates, and mDNS runs only on local-network
// interfaces: on a cellular-only path it finds nothing by
// construction. That emptiness is evidence about the
// transport, not about the service's health — the caller
// attributes it via a separate transport check before the
// page says so (see the cellular-only ceiling note in
// DVTVPNProbe).
//
// Browsing needs `_remotepairing._tcp` in
// `NSBonjourServices` (Configuration/App-Info.plist) and the
// Local Network permission the pairing flow already asks
// for; without either, the browse simply finds nothing and
// the engine behaves exactly as before this fallback
// existed.
import Foundation

/// The seam for the Bonjour lookup, so the fallback logic in
/// `DVTVPNProbe` is testable without mDNS.
protocol DVTPairingPortDiscovering: Sendable {
    /// Browses `_remotepairing._tcp` for up to `timeout`
    /// seconds and returns the resolved candidate ports
    /// (normalised: valid, de-duplicated, default excluded).
    func discoverCandidatePorts(timeout: TimeInterval) async -> [UInt16]
}

/// Pure normalisation of raw resolved ports into probe
/// candidates. Kept separate from the browser so it is
/// unit-testable without any network.
enum DVTPairingPortCandidates {
    static func normalized(
        _ rawPorts: [Int], excluding defaultPort: UInt16
    ) -> [UInt16] {
        var seen = Set<UInt16>()
        var result: [UInt16] = []
        for raw in rawPorts {
            guard raw > 0, raw <= 65535 else { continue }
            let port = UInt16(raw)
            guard port != defaultPort,
                  seen.insert(port).inserted
            else { continue }
            result.append(port)
        }
        return result
    }
}

/// Production discovery over `NetServiceBrowser` (the same
/// mDNSResponder path the pairing advertiser already uses
/// for publishing, so no multicast entitlement is needed).
final class DVTPairingPortDiscovery: DVTPairingPortDiscovering, Sendable {
    func discoverCandidatePorts(timeout: TimeInterval) async -> [UInt16] {
        let raw = await DVTPairingDiscoverySession.run(timeout: timeout)
        return DVTPairingPortCandidates.normalized(
            raw, excluding: DVTLoopbackEndpoint.port)
    }
}

/// One browse session: searches for the browse window,
/// resolves every service it finds, then reports the ports
/// that resolved. All NetService work is confined to the
/// main run loop (where the browser is scheduled); the
/// session retains itself until it finishes.
private final class DVTPairingDiscoverySession: NSObject,
    NetServiceBrowserDelegate, NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var resolvedPorts: [Int] = []
    private var continuation: CheckedContinuation<[Int], Never>?
    private var selfRetain: DVTPairingDiscoverySession?
    private var finished = false

    static func run(timeout: TimeInterval) async -> [Int] {
        await withCheckedContinuation { continuation in
            let session = DVTPairingDiscoverySession()
            session.continuation = continuation
            session.selfRetain = session
            DispatchQueue.main.async { session.begin(timeout: timeout) }
        }
    }

    private func begin(timeout: TimeInterval) {
        let browser = NetServiceBrowser()
        browser.delegate = self
        browser.schedule(in: .main, forMode: .common)
        self.browser = browser
        browser.searchForServices(
            ofType: "_remotepairing._tcp.", inDomain: "")
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            [weak self] in self?.finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        browser?.stop()
        browser = nil
        for service in services { service.stop() }
        services = []
        continuation?.resume(returning: resolvedPorts)
        continuation = nil
        selfRetain = nil
    }

    // MARK: - NetServiceBrowserDelegate

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService, moreComing: Bool
    ) {
        service.delegate = self
        services.append(service)
        // The resolve timeout only bounds each service; the
        // session's own deadline in `begin` is the hard stop.
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        // No declaration / no Local Network permission: the
        // fallback finds nothing and the caller keeps the
        // pre-fallback behaviour.
        finish()
    }

    // MARK: - NetServiceDelegate

    func netServiceDidResolveAddress(_ sender: NetService) {
        if sender.port > 0 { resolvedPorts.append(sender.port) }
    }
}
