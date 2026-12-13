// SPDX-License-Identifier: AGPL-3.0-only
// One-tap network attribution ("Doctor"): given probe outcomes for a
// host, decide whether the failure is DNS, IP reachability, TCP,
// TLS/SNI filtering, HTTP, or the server itself. Logic inspired by
// Echoes' Doctor feature; original Swift implementation, no C# code
// ported. Probe execution reuses existing W5NetworkProbe (ping/trace)
// plus URLSession/NWConnection checks in the app layer.
import Foundation

public enum ProbeOutcome: Sendable, Equatable {
    case ok(milliseconds: Double)
    case failed(reason: String)
    case notRun
    public var succeeded: Bool { if case .ok = self { return true }; return false }
}

/// Raw evidence collected for one host. All fields optional-by-outcome
/// so partial evidence still yields a best-effort verdict.
public struct DoctorEvidence: Sendable {
    public var dns: ProbeOutcome = .notRun          // system resolver
    public var dnsOverHTTPS: ProbeOutcome = .notRun // DoH cross-check
    public var icmp: ProbeOutcome = .notRun         // W5 pinger
    public var tcp443: ProbeOutcome = .notRun
    public var tlsSNI: ProbeOutcome = .notRun       // TLS with real SNI
    public var tlsNoSNI: ProbeOutcome = .notRun     // TLS to IP, no SNI
    public var http: ProbeOutcome = .notRun
    public var resolvedIPs: [String] = []
    public init() {}
}

public enum DoctorVerdict: String, Sendable, CaseIterable {
    case healthy
    case dnsFailure          // resolver broken / no answer
    case dnsPolluted         // system DNS disagrees with DoH
    case ipUnreachable       // ICMP+TCP both dead: IP blocked or down
    case tcpBlocked          // ping ok, TCP 443 dead: port/IP filtering
    case sniFiltered         // TLS with SNI fails, without SNI works
    case tlsFailure          // TLS fails both ways: cert/server TLS issue
    case httpFailure         // TLS ok, HTTP dead: server/app issue
    case inconclusive

    public var titleKey: String { "doctor.verdict.\(rawValue)" }
    public var adviceKey: String { "doctor.advice.\(rawValue)" }
}

public enum NetworkDoctor {
    public static func diagnose(_ e: DoctorEvidence) -> DoctorVerdict {
        // DNS layer first: nothing else is meaningful without answers.
        if case .failed = e.dns {
            return e.dnsOverHTTPS.succeeded ? .dnsPolluted : .dnsFailure
        }
        if e.dns.succeeded, case .failed = e.dnsOverHTTPS {
            // DoH endpoint itself unreachable is not proof of pollution;
            // only flag pollution when both answered but IPs differ,
            // which the caller encodes as dns=.failed with DoH ok.
        }
        // Full success path.
        if e.http.succeeded { return .healthy }
        // SNI filtering is the signature case: same IP, TLS dies only
        // when the hostname is visible in ClientHello.
        if case .failed = e.tlsSNI, e.tlsNoSNI.succeeded { return .sniFiltered }
        if case .failed = e.tlsSNI, case .failed = e.tlsNoSNI {
            return e.tcp443.succeeded ? .tlsFailure : .tcpBlocked
        }
        if e.tlsSNI.succeeded, case .failed = e.http { return .httpFailure }
        if case .failed = e.tcp443 {
            return e.icmp.succeeded ? .tcpBlocked : .ipUnreachable
        }
        if e.tcp443.succeeded, e.tlsSNI == .notRun, e.http == .notRun {
            return .inconclusive
        }
        return .inconclusive
    }

    /// Ordered probe plan so the UI can show live progress and stop
    /// early once the verdict is decided.
    public static let probeOrder = [
        "dns", "dnsOverHTTPS", "icmp", "tcp443", "tlsSNI", "tlsNoSNI", "http",
    ]
}
