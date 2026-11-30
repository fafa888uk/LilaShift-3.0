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
// them with `NetService` (via mDNSResponder, needing only the
// Local Network permission the app already declares), on the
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
    /// Exactly one of the two callbacks fires.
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

/// Publishes the pairable-host service with `NetService`.
/// One instance serves one pairing attempt.
final class DVTPairingAdvertiser: NSObject, DVTPairingAdvertiserProtocol, NetServiceDelegate, @unchecked Sendable {
    /// The Bonjour service type the device browses for.
    static let serviceType = "_remotepairing-pairable-host._tcp."

    private let lock = NSLock()
    private var service: NetService?
    private var onPublished: (@Sendable () -> Void)?
    private var onFailure: (@Sendable (Error) -> Void)?
    private var outcomeReported = false

    override init() {
        super.init()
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
        lock.withLock {
            self.onPublished = onPublished
            self.onFailure = onFailure
            outcomeReported = false
        }
        let service = NetService(
            domain: "local.",
            type: Self.serviceType,
            name: serviceID,
            port: Int32(port))
        service.delegate = self
        service.setTXTRecord(Self.txtRecordData(from: txtRecords))
        lock.withLock { self.service = service }
        service.schedule(in: .main, forMode: .common)
        service.publish()
    }

    func stop() {
        let service = lock.withLock {
            let service = self.service
            self.service = nil
            self.onPublished = nil
            self.onFailure = nil
            return service
        }
        service?.stop()
    }

    // MARK: - NetServiceDelegate

    func netServiceDidPublish(_ sender: NetService) {
        reportPublished()
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let code = errorDict[NetService.errorCode]?.intValue ?? -1
        let error = DVTError.underlying(
            code: 1, subCode: Int32(code),
            message: "pairing publish failed (NetService error \(code))")
        reportFailure(error)
    }

    private func reportPublished() {
        let callback: (@Sendable () -> Void)? = lock.withLock {
            guard !outcomeReported else { return nil }
            outcomeReported = true
            return onPublished
        }
        callback?()
    }

    private func reportFailure(_ error: Error) {
        let callback: (@Sendable (Error) -> Void)? = lock.withLock {
            guard !outcomeReported else { return nil }
            outcomeReported = true
            return onFailure
        }
        callback?(error)
    }
}
