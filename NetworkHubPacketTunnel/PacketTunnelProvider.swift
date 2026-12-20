// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import HubPacketFlow
import Network
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let lifecycle = DispatchQueue(label: "LilaShift.PacketFlow.lifecycle")
    private var session: PacketSession?
    private var startID: UUID?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        // Delivery, end to end: small configurations arrive inline in
        // the start options; larger ones (a full 20,000-rule import
        // generates ~389 KB) arrive as a small manifest in the start
        // options naming a generation file in the App Group
        // container. On-demand restarts carry no start options and
        // read the manifest the app published in the container.
        guard let data = SharedTunnelConfiguration.resolve(options: options),
              (1...SharedTunnelConfiguration.generatedByteLimit).contains(data.count),
              let config = String(data: data, encoding: .utf8) else {
            completionHandler(TunnelError.invalidConfiguration)
            return
        }
        lifecycle.async {
            guard self.session == nil, self.startID == nil else {
                // Duplicate start (on-demand revive racing a manual
                // start): the tunnel is already up, report success
                // instead of an error that disconnects it.
                completionHandler(nil)
                return
            }
            let id = UUID()
            self.startID = id
            self.setTunnelNetworkSettings(Self.settings()) { error in
                self.lifecycle.async {
                    guard self.startID == id else { completionHandler(CancellationError()); return }
                    self.startID = nil
                    if error != nil { completionHandler(TunnelError.networkSettings); return }
                    guard let core = HubcoreNewCore() else { completionHandler(TunnelError.coreStartup); return }
                    do { try core.start(config) }
                    catch { completionHandler(TunnelError.coreStartup); return }
                    let session = PacketSession(core: core, flow: self.packetFlow)
                    self.session = session
                    session.start()
                    completionHandler(nil)
                }
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        lifecycle.async {
            self.startID = nil
            self.session?.stop()
            self.session = nil
            completionHandler()
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        lifecycle.async {
            guard let session = self.session else {
                completionHandler?(nil)
                return
            }
            switch messageData {
            case Data([1]): completionHandler?(session.traffic())
            case Data([2]): session.measureProxy(completionHandler)
            default: completionHandler?(nil)
            }
        }
    }

    // MTU stays 1280 to match the core's gVisor endpoint exactly: a smaller
    // system MTU than the core accepts is safe, but a larger one would have
    // oversized packets dropped by the core's packet validation. The IPv6
    // default route stays even on IPv4-only networks so IPv6 traffic cannot
    // bypass the tunnel; the core's prefer_ipv4 DNS strategy keeps IPv6
    // answers from black-holing connection attempts there.
    private static func settings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "172.19.0.2")
        let ipv4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        ipv4.includedRoutes = [.default()]
        settings.ipv4Settings = ipv4
        let ipv6 = NEIPv6Settings(addresses: ["fdfe:dcba:9876::1"], networkPrefixLengths: [126])
        ipv6.includedRoutes = [.default()]
        settings.ipv6Settings = ipv6
        let dns = NEDNSSettings(servers: ["172.19.0.2", "fdfe:dcba:9876::2"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        settings.mtu = 1280
        return settings
    }

    private enum TunnelError: String, LocalizedError {
        case invalidConfiguration, busy, networkSettings, coreStartup
        var errorDescription: String? {
            switch self {
            case .invalidConfiguration: "Start the tunnel with a current configuration in LilaShift."
            case .busy: "The packet tunnel is already starting or running."
            case .networkSettings: "iOS did not accept the packet tunnel network settings."
            case .coreStartup: "The proxy core could not start with this configuration."
            }
        }
    }
}

private final class PacketSession: @unchecked Sendable {
    private let core: HubcoreCore
    private let flow: NEPacketTunnelFlow
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "LilaShift.PacketFlow.write", qos: .utility)
    private let reader = DispatchQueue(label: "LilaShift.PacketFlow.read", qos: .userInitiated)
    private let monitor = NWPathMonitor()
    private let measurementQueue = DispatchQueue(label: "LilaShift.PacketFlow.measurement", qos: .utility)
    private var lastMeasurement: ContinuousClock.Instant?
    private var active = true
    private var upload: UInt64 = 0
    private var download: UInt64 = 0
    private var lastPathSignature: String?
    private var pendingReset: DispatchWorkItem?
    private var memoryPressure: DispatchSourceMemoryPressure?

    init(core: HubcoreCore, flow: NEPacketTunnelFlow) {
        self.core = core
        self.flow = flow
    }

    private var isActive: Bool { lock.withLock { active } }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, self.isActive else { return }
            // Only a real uplink change warrants ResetNetwork: compare
            // status + interface types, and debounce bursts (the tunnel
            // itself perturbs the path when it comes up). Resetting on
            // every path object change tore down live connections.
            let signature = "\(path.status)|" + path.availableInterfaces.map { "\($0.type)" }.joined(separator: ",")
            guard signature != self.lastPathSignature else { return }
            let first = self.lastPathSignature == nil
            self.lastPathSignature = signature
            guard !first, path.status == .satisfied else { return }
            self.pendingReset?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isActive else { return }
                self.core.networkChanged()
            }
            self.pendingReset = work
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5, execute: work)
        }
        monitor.start(queue: DispatchQueue(label: "LilaShift.PacketFlow.path"))
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        pressure.setEventHandler { [weak self] in self?.core.trimMemory() }
        pressure.resume()
        memoryPressure = pressure
        readOutbound()
        writer.async { [weak self] in self?.writeInbound() }
    }

    func stop() {
        lock.withLock { active = false }
        pendingReset?.cancel()
        memoryPressure?.cancel()
        monitor.cancel()
        core.stop()
    }

    func traffic() -> Data? {
        let counters = lock.withLock { (upload, download) }
        let routeMetrics = try? JSONDecoder().decode(RouteTraffic.self, from: Data(core.trafficSnapshot().utf8))
        let snapshot = PacketTraffic(
            uploaded: counters.0, downloaded: counters.1, residentMemory: Self.residentMemory(), routes: routeMetrics
        )
        return try? JSONEncoder().encode(snapshot)
    }

    private static func residentMemory() -> UInt64? {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { destination in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), destination, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : nil
    }

    private struct PacketTraffic: Encodable {
        let uploaded: UInt64
        let downloaded: UInt64
        let residentMemory: UInt64?
        let routes: RouteTraffic?
    }

    private struct RouteTraffic: Codable {
        let directUpload: UInt64
        let directDownload: UInt64
        let proxyUpload: UInt64
        let proxyDownload: UInt64
        let routeMatches: UInt64
        let droppedPackets: UInt64?
    }

    func measureProxy(_ complete: ((Data?) -> Void)?) {
        measurementQueue.async {
            let now = ContinuousClock.now
            guard self.isActive else {
                complete?(Data(#"{"error":"not_running"}"#.utf8))
                return
            }
            guard self.lastMeasurement.map({ $0.duration(to: now) >= .seconds(15) }) ?? true else {
                complete?(Data(#"{"error":"rate_limited"}"#.utf8))
                return
            }
            self.lastMeasurement = now
            let result = self.core.measureProxy()
            complete?(result.isEmpty ? Data(#"{"error":"unknown"}"#.utf8) : Data(result.utf8))
        }
    }

    private func readOutbound() {
        guard isActive else { return }
        flow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.reader.async {
                guard self.isActive else { return }
                var bytes: UInt64 = 0
                for packet in packets where self.core.injectPacket(packet) {
                    bytes += UInt64(packet.count)
                }
                self.lock.withLock { self.upload += bytes }
                self.readOutbound()
            }
        }
    }

    private func writeInbound() {
        while isActive {
            guard let first = core.readPacket(100), !first.isEmpty else { continue }
            var packets = [first]
            while packets.count < 32, let next = core.readPacket(1), !next.isEmpty { packets.append(next) }
            let valid = packets.compactMap { packet -> (Data, NSNumber)? in
                guard let version = packet.first.map({ $0 >> 4 }) else { return nil }
                if version == 4 { return (packet, NSNumber(value: AF_INET)) }
                if version == 6 { return (packet, NSNumber(value: AF_INET6)) }
                return nil
            }
            guard !valid.isEmpty, isActive else { continue }
            if flow.writePackets(valid.map(\.0), withProtocols: valid.map(\.1)) {
                lock.withLock { download += valid.reduce(0) { $0 + UInt64($1.0.count) } }
            }
        }
    }
}


/// Mirror of the app's helper: configurations too large for start
/// options, and the last user-started configuration for on-demand
/// restarts, live in the shared App Group container. Candidate
/// groups cover the shipped identifier and re-signed builds whose
/// group follows the host bundle identifier.
///
/// The manifest format mirrors `HubTunnelConfigurationManifest` in
/// NetworkHubCore; the extension cannot link that module, so the
/// fields and limits are duplicated here and must stay in sync.
enum SharedTunnelConfiguration {
    static let inlineByteLimit = 262_144
    static let generatedByteLimit = 8 * 1024 * 1024
    private static let pointerFileName = "lilashift-tunnel-configuration-manifest.json"
    private static let legacyFileName = "lilashift-tunnel-configuration.json"

    private struct Manifest: Decodable {
        let version: Int
        let generation: String
        let byteCount: Int

        var isValid: Bool {
            version == 1
                && (1...SharedTunnelConfiguration.generatedByteLimit).contains(byteCount)
                && !generation.isEmpty && generation.utf8.count <= 64
                && generation.utf8.allSatisfy {
                    (48...57).contains($0) || (65...90).contains($0)
                        || (97...122).contains($0) || $0 == 45
                }
        }
        var fileName: String { "lilashift-tunnel-configuration-\(generation).json" }
    }

    private static var containerURL: URL? {
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let hostID = Bundle(url: host)?.bundleIdentifier ?? "com.fafa.lilashift.aurora"
        for group in ["group.com.fafa.lilashift.aurora", "group." + hostID] {
            if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return container
            }
        }
        return nil
    }

    /// Resolve the configuration for this start, or nil when no
    /// complete, verified configuration is available. A manifest
    /// whose file is missing or whose byte count does not match is
    /// rejected outright: starting a torn or stale file would run
    /// rules the user never confirmed.
    static func resolve(options: [String: NSObject]?) -> Data? {
        if let inline = options?["LilaShift.configuration"] as? Data {
            return (1...inlineByteLimit).contains(inline.count) ? inline : nil
        }
        if let manifestData = options?["LilaShift.configurationManifest"] as? Data {
            return load(manifestData: manifestData)
        }
        // On-demand restart: the published manifest, then the
        // pre-manifest single file for upgrades.
        guard let containerURL else { return nil }
        if let pointer = try? Data(contentsOf: containerURL.appendingPathComponent(pointerFileName)),
           let data = load(manifestData: pointer) {
            return data
        }
        guard let legacy = try? Data(contentsOf: containerURL.appendingPathComponent(legacyFileName)),
              (1...generatedByteLimit).contains(legacy.count) else { return nil }
        return legacy
    }

    private static func load(manifestData: Data) -> Data? {
        guard manifestData.count <= 4_096,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData),
              manifest.isValid, let containerURL,
              let data = try? Data(contentsOf: containerURL.appendingPathComponent(manifest.fileName)),
              data.count == manifest.byteCount else { return nil }
        return data
    }
}
