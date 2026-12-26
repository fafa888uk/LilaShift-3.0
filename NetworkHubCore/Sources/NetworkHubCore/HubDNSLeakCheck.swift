// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// DNS leak self-check verdict, from evidence the app can actually
/// read back — never from a guessed packet capture:
///
/// - the live VPN state (HubVPNState, the one shared vocabulary);
/// - the settings behind the connection that is up (or, after a
///   relaunch, the saved settings the tunnel page itself falls back
///   to — flagged as unverified so the surface can say which);
/// - the generated configuration's DNS shape, which is fixed by
///   HubTunnelConfiguration: DNS is hijacked into the tunnel, the
///   final resolver in proxy modes is the encrypted proxy resolver
///   detoured through the node outbound, and in global-direct mode
///   the final resolver deliberately leaves directly;
/// - a fresh public-egress measurement (the existing checkIP
///   probe): when the selected node is a single IPv4-literal host,
///   an egress address different from that host means traffic is
///   leaving outside the tunnel.
public enum HubDNSLeakCheck {
    public enum Verdict: Equatable, Sendable {
        /// Connected, final DNS resolver detours through the node,
        /// and the measured egress does not contradict the tunnel.
        case throughTunnel
        /// Connected (or state claims so) but the evidence says DNS
        /// leaves directly, or a required piece of evidence could
        /// not be obtained, so "through tunnel" cannot be claimed.
        case suspectedLeak
        /// No live tunnel: there is no tunnel DNS path to judge.
        case notConnected
    }

    public struct Assessment: Equatable, Sendable {
        public var verdict: Verdict
        /// Global-direct mode: the final resolver is direct-dns by
        /// design, so DNS never enters the tunnel in this mode.
        public var directModeByDesign: Bool
        /// The settings used are the ones behind the live
        /// connection, not the saved-form fallback.
        public var settingsVerifiedActive: Bool
        /// A fresh egress IPv4 was measured during this check.
        public var egressMeasured: Bool
        /// Single-node IPv4-literal comparison: true when the
        /// measured egress equals the node host, false when it
        /// provably differs, nil when the comparison does not
        /// apply (domain host, automatic selection, no egress).
        public var egressMatchesNode: Bool?

        public init(verdict: Verdict, directModeByDesign: Bool, settingsVerifiedActive: Bool,
                    egressMeasured: Bool, egressMatchesNode: Bool?) {
            self.verdict = verdict
            self.directModeByDesign = directModeByDesign
            self.settingsVerifiedActive = settingsVerifiedActive
            self.egressMeasured = egressMeasured
            self.egressMatchesNode = egressMatchesNode
        }
    }

    public static func assess(
        state: HubVPNState,
        settings: HubTunnelSessionSettings,
        settingsVerifiedActive: Bool,
        egressIPv4: String?,
        nodeHost: String?
    ) -> Assessment {
        guard state == .connected else {
            return Assessment(verdict: .notConnected, directModeByDesign: false,
                              settingsVerifiedActive: settingsVerifiedActive,
                              egressMeasured: egressIPv4 != nil, egressMatchesNode: nil)
        }
        let matches = egressMatch(egressIPv4: egressIPv4, nodeHost: nodeHost,
                                  singleNode: settings.mode != .direct && !settings.automatic)
        if settings.mode == .direct {
            return Assessment(verdict: .suspectedLeak, directModeByDesign: true,
                              settingsVerifiedActive: settingsVerifiedActive,
                              egressMeasured: egressIPv4 != nil, egressMatchesNode: matches)
        }
        if matches == false {
            return Assessment(verdict: .suspectedLeak, directModeByDesign: false,
                              settingsVerifiedActive: settingsVerifiedActive,
                              egressMeasured: true, egressMatchesNode: false)
        }
        guard egressIPv4 != nil else {
            // Configuration evidence alone is not a leak check: with
            // no measured egress the tunnel path is unconfirmed.
            return Assessment(verdict: .suspectedLeak, directModeByDesign: false,
                              settingsVerifiedActive: settingsVerifiedActive,
                              egressMeasured: false, egressMatchesNode: nil)
        }
        return Assessment(verdict: .throughTunnel, directModeByDesign: false,
                          settingsVerifiedActive: settingsVerifiedActive,
                          egressMeasured: true, egressMatchesNode: matches)
    }

    private static func egressMatch(egressIPv4: String?, nodeHost: String?, singleNode: Bool) -> Bool? {
        guard singleNode, let egressIPv4, let nodeHost,
              isIPv4Literal(egressIPv4), isIPv4Literal(nodeHost) else { return nil }
        return egressIPv4 == nodeHost
    }

    static func isIPv4Literal(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isNumber)
                && (Int(part).map { (0...255).contains($0) } ?? false)
        }
    }
}
