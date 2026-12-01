// SPDX-License-Identifier: GPL-3.0-only
// DVT pairing advertiser (fix14, 5.1.1, §7 B).
//
// WHY NETSERVICE
// --------------
// The monolithic FFI accept advertised with the Rust `mdns-sd`
// crate (raw multicast UDP). Whether that works inside the iOS
// sandbox was unverified (U-A), and — more importantly for
// fix14 — the advertisement and the listening port were both
// invisible to Swift. The split API returns the service name
// and TXT records from `pairable_host_prepare`; Swift publishes
// them with `NetService` (via mDNSResponder, respecting the
// Local Network permission and the matching NSBonjourServices entry), on the
// port of the Swift-owned listener (`DVTPairingListener`).
// Same shape as AltLoad. The service type is
// `_remotepairing-pairable-host._tcp.` — the device browses
// for exactly this type in Settings → Developer Mode.
//
// TXT RECORDS
// -----------
// `pairable_host_prepare` returns the records as an XML plist
// dictionary (`name`, `identifier`, `authTag`, `model`,
// `flags`, `ver`, `minVer` — the `authTag` is derived from the
// host altIRK + service identifier, so an already-paired
// device recognises this host). `txtRecordData(from:)` encodes
// a `[String: String]` dictionary into mDNS TXT wire format
// (length-prefixed `key=value` entries, keys sorted for a
// stable byte layout).
//
// RUN LOOP
// --------
// `NetService` delivers its delegate callbacks on the run
// loop it is scheduled on; this class schedules on the main
// run loop explicitly, so publishing works while the pairing
// attempt runs on a background task. `publish` reports its
// outcome through the `onPublished` / `onFailure` closures
// (both `@Sendable`); the host awaits the outcome with a
// bounded wait — a publish that never answers is a failure,
// not a hang.
import Foundation

/// The pairing advertiser contract the engine depends on.
/// Tests inject a fake; the live implementation is
/// `DVTPairingAdvertiser` below.
protocol DVTPairingAdvertiserProtocol: AnyObject, Sendable {
    /// Publishes `_remotepairing-pairable-host._tcp` with the
    /// given service instance name, TXT records, and port.
    /// At most one outcome is reported; stopping suppresses pending callbacks.
    func publish(
        serviceID: String,
        txtRecords: [String: String],
        port: Int,
        onPublished: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    )
    /// Withdraws the publication. Idempotent.
    func stop()
}

/// Bonjour failures before the pairing handshake. A system failure keeps the
/// original numeric callback fields; app-side failures never invent OS codes.
enum DVTPairingPublishFailure: Error, Equatable, Sendable {
    case system([String: Int])
    case missingConfiguration
    case invalidService
    case timedOut

    init(system errorDict: [String: NSNumber]) {
        self = .system(errorDict.mapValues { $0.intValue })
    }

    var systemDomain: Int? {
        guard case let .system(fields) = self else { return nil }
        return fields[NetService.errorDomain]
    }

    var systemCode: Int? {
        guard case let .system(fields) = self else { return nil }
        return fields[NetService.errorCode]
    }

    var isMissingConfiguration: Bool {
        self == .missingConfiguration || systemCode == NetService.ErrorCode.missingRequiredConfigurationError.rawValue
    }

    var isPermissionDenied: Bool {
        // Apple TN3179 documents kDNSServiceErr_PolicyDenied for Bonjour.
        // NetService can also report a generic error; do not infer denial then.
        systemCode == -65570
    }

    var diagnosticDetail: String {
        switch self {
        case .system:
            let domain = systemDomain.map { String($0) } ?? "unreported"
            let code = systemCode.map { String($0) } ?? "unreported"
            return "domain=\(domain) code=\(code)"
        case .missingConfiguration: return "reason=missingBonjourDeclaration"
        case .invalidService: return "reason=invalidService"
        case .timedOut: return "reason=callbackTimeout"
        }
    }
}

/// Publishes the pairable-host service with NetService. Each attempt owns a
/// fresh instance. All service operations and state changes run on main.
final class DVTPairingAdvertiser: NSObject, DVTPairingAdvertiserProtocol, NetServiceDelegate, @unchecked Sendable {
    static let bonjourDeclaration = "_remotepairing-pairable-host._tcp"
    static let serviceType = bonjourDeclaration + "."
    static let serviceDomain = "local."

    private let makeService: @MainActor (String, String, String, Int32) -> NetService
    private let declared: @MainActor () -> Bool
    @MainActor private var service: NetService?
    @MainActor private var onPublished: (@Sendable () -> Void)?
    @MainActor private var onFailure: (@Sendable (Error) -> Void)?
    @MainActor private var started = false
    @MainActor private var stopped = false

    init(
        makeService: @escaping @MainActor (String, String, String, Int32) -> NetService = {
            NetService(domain: $0, type: $1, name: $2, port: $3)
        },
        declared: @escaping @MainActor () -> Bool = {
            DVTPairingAdvertiser.hasBonjourDeclaration(in: Bundle.main.infoDictionary ?? [:])
        }
    ) {
        self.makeService = makeService
        self.declared = declared
        super.init()
    }

    static func hasBonjourDeclaration(in info: [String: Any]) -> Bool {
        let services = info["NSBonjourServices"] as? [String] ?? []
        let usage = info["NSLocalNetworkUsageDescription"] as? String ?? ""
        return services.contains(bonjourDeclaration) && !usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func validTXTRecords(_ records: [String: String]) -> Bool {
        var keys = Set<String>()
        for (key, value) in records {
            guard !key.isEmpty,
                  key.utf8.allSatisfy({ (32...126).contains($0) && $0 != 61 }),
                  keys.insert(key.lowercased()).inserted,
                  key.utf8.count + 1 + value.utf8.count <= 255 else { return false }
        }
        return true
    }

    /// Encodes TXT records into mDNS wire format: each entry
    /// is a length byte followed by `key=value` bytes, keys
    /// sorted for a stable layout. Values are UTF-8.
    static func txtRecordData(from records: [String: String]) -> Data {
        var data = Data()
        for key in records.keys.sorted() {
            let entry = "\(key)=\(records[key] ?? "")"
            let bytes = [UInt8](entry.utf8)
            guard bytes.count <= 255 else { continue }
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }
        return data
    }


    func publish(
        serviceID: String,
        txtRecords: [String: String],
        port: Int,
        onPublished: @escaping @Sendable () -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) {
        DispatchQueue.main.async {
            guard !self.started, !self.stopped else { return }
            self.started = true
            guard self.declared() else {
                onFailure(DVTError.pairingPublication(.missingConfiguration))
                return
            }
            guard (1...63).contains(serviceID.utf8.count), !serviceID.utf8.contains(0),
                  let validPort = UInt16(exactly: port), validPort != 0,
                  Self.validTXTRecords(txtRecords) else {
                onFailure(DVTError.pairingPublication(.invalidService))
                return
            }
            let service = self.makeService(Self.serviceDomain, Self.serviceType, serviceID, Int32(validPort))
            guard service.setTXTRecord(Self.txtRecordData(from: txtRecords)) else {
                onFailure(DVTError.pairingPublication(.invalidService))
                return
            }
            self.service = service
            self.onPublished = onPublished
            self.onFailure = onFailure
            service.delegate = self
            service.schedule(in: .main, forMode: .common)
            service.publish()
        }
    }

    func stop() {
        DispatchQueue.main.async { self.stopOnMain() }
    }

    @MainActor private func stopOnMain() {
        stopped = true
        let service = self.service
        self.service = nil
        onPublished = nil
        onFailure = nil
        service?.delegate = nil
        service?.stop()
        service?.remove(from: .main, forMode: .common)
    }

    // MARK: - NetServiceDelegate

    func netServiceDidPublish(_ sender: NetService) {
        let senderID = ObjectIdentifier(sender)
        DispatchQueue.main.async {
            guard self.service.map(ObjectIdentifier.init) == senderID else { return }
            let callback = self.onPublished
            self.onPublished = nil
            self.onFailure = nil
            callback?()
        }
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let senderID = ObjectIdentifier(sender)
        let failure = DVTPairingPublishFailure(system: errorDict)
        DispatchQueue.main.async {
            guard self.service.map(ObjectIdentifier.init) == senderID,
                  let callback = self.onFailure else { return }
            self.stopOnMain()
            callback(DVTError.pairingPublication(failure))
        }
    }
}
