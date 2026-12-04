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

    enum Result: Sendable, Equatable {
        /// Both layers pass: the tunnel is up and RSD answers.
        case connected
        /// No utun interface in 10.7.x.x: the VPN is not up
        /// (or the interface has not appeared yet).
        case noInterface
        /// The interface is up but the RSD port never answered:
        /// the tunnel is up yet routed wrong, or the service
        /// is not listening. Not a pairing failure.
        case interfaceOnly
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
    /// holds.
    static func probeCombined(budget: TimeInterval = probeBudget) async -> Result {
        let deadline = Date().addingTimeInterval(budget)
        var sawInterface = false
        while Date() < deadline {
            if Task.isCancelled { break }
            if hasLoopbackInterface() {
                sawInterface = true
                if await DVTLoopbackProbe.probe(timeout: layerBAttemptTimeout) {
                    return .connected
                }
            }
            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }
        return sawInterface ? .interfaceOnly : .noInterface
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
