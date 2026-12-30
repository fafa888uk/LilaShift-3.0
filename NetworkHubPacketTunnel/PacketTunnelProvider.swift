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
    private var diagnostics: TunnelDiagnosticLog?
    private var loopbackID: UUID?
    private var loopbackActive: Bool { loopbackID != nil }

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        // Delivery, end to end: small configurations arrive inline in
        // the start options; larger ones (a full 20,000-rule import
        // generates ~389 KB) arrive as a small manifest in the start
        // options naming a generation file in the App Group
        // container. System-initiated starts (the Settings switch,
        // on-demand restarts) carry no start options: they resolve
        // from the configuration persisted in the saved profile's
        // providerConfiguration, which needs no App Group at all, and
        // fall back to the container manifest for oversized
        // configurations. A re-signed install whose signing carries
        // no usable App Group container therefore still starts from
        // the system switch for inline configurations. Oversized
        // profiles still require a working shared container.
        let profile = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        // Adopt the app's diagnostic session code when it is well
        // formed so the app and extension timelines join up; system
        // starts carry no options and mint their own code.
        let code = TunnelDiagnosticLog.validatedSessionCode(
            options?["LilaShift.diagnosticsSession"] as? String) ?? TunnelDiagnosticLog.newSessionCode()
        let log = TunnelDiagnosticLog(sessionCode: code)
        guard let resolved = SharedTunnelConfiguration.resolve(options: options, profile: profile),
              (1...SharedTunnelConfiguration.generatedByteLimit).contains(resolved.data.count),
              let config = String(data: resolved.data, encoding: .utf8) else {
            log.record("startFailed", ["stage": "resolve"])
            completionHandler(TunnelError.invalidConfiguration)
            return
        }
        let data = resolved.data
        log.record("start", ["source": resolved.source, "bytes": String(data.count)])
        lifecycle.async {
            guard self.session == nil, !self.loopbackActive, self.startID == nil else {
                // Duplicate start (on-demand revive racing a manual
                // start): the tunnel is already up, report success
                // instead of an error that disconnects it.
                completionHandler(nil)
                return
            }
            self.diagnostics = log
            let id = UUID()
            self.startID = id
            // Built-in loopback (virtual location): reflect
            // 10.7.0.1/32 back to this device, no proxy core.
            if config == "lilashift-loopback-v1" {
                self.setTunnelNetworkSettings(Self.loopbackSettings()) { error in
                    self.lifecycle.async {
                        guard self.startID == id else { completionHandler(CancellationError()); return }
                        self.startID = nil
                        if error != nil {
                            log.record("startFailed", ["stage": "settings"])
                            completionHandler(TunnelError.networkSettings)
                            return
                        }
                        self.loopbackID = id
                        log.record("started", ["source": "loopback"])
                        self.reflectLoopback(id: id)
                        completionHandler(nil)
                    }
                }
                return
            }
            self.setTunnelNetworkSettings(Self.settings()) { error in
                self.lifecycle.async {
                    guard self.startID == id else { completionHandler(CancellationError()); return }
                    self.startID = nil
                    if error != nil {
                        log.record("startFailed", ["stage": "settings"])
                        completionHandler(TunnelError.networkSettings)
                        return
                    }
                    guard let core = HubcoreNewCore() else {
                        log.record("startFailed", ["stage": "core"])
                        completionHandler(TunnelError.coreStartup)
                        return
                    }
                    do { try core.start(config) }
                    catch {
                        log.record("startFailed", ["stage": "core"])
                        completionHandler(TunnelError.coreStartup)
                        return
                    }
                    let session = PacketSession(
                        core: core, flow: self.packetFlow, control: self.lifecycle, diagnostics: log, configuration: config,
                        coreFactory: { HubcoreNewCore() },
                        onReassertingChange: { [weak self] reasserting in
                            // The provider surface for this is the
                            // `reasserting` property — there is no
                            // setReasserting method on
                            // NEPacketTunnelProvider (PacketSession's
                            // own setReasserting is a session-private
                            // funnel that ends at this callback).
                            self?.reasserting = reasserting
                        },
                        onFatalStall: { [weak self] in
                            // The core is proven unresponsive and an
                            // in-session restart already failed or did
                            // not revive it. Ending the tunnel with an
                            // error is what lets on-demand start a
                            // fresh extension process — the only
                            // remaining revival path.
                            self?.session = nil
                            self?.cancelTunnelWithError(TunnelError.coreStartup)
                        })
                    self.session = session
                    session.start()
                    log.record("started", ["source": resolved.source])
                    completionHandler(nil)
                }
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        // The stop reason is the single most valuable clue when a
        // tunnel dies in the background (user stop, reachability
        // change, provider failure, sleep, resource termination all
        // arrive here with distinct values); record it before any
        // teardown. An extension the system kills outright never runs
        // this callback, so a timeline that ends without a
        // stopReceived event is itself evidence of a hard kill.
        lifecycle.async {
            self.diagnostics?.record("stopReceived", ["reason": String(reason.rawValue)])
            self.startID = nil
            self.loopbackID = nil
            self.session?.stop()
            self.session = nil
            self.diagnostics = nil
            self.reasserting = false
            completionHandler()
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        // The system is putting the device to sleep. There was no
        // sleep/wake handling at all before: a tunnel whose core or
        // NAT state died during sleep stayed dead after the wake,
        // because nothing re-checked it. Sleep itself only needs to
        // drop work that must not fire into the sleep (a debounced
        // network reset aimed at the pre-sleep path); the liveness
        // check happens on wake.
        lifecycle.async {
            self.diagnostics?.record("sleep", [:])
            self.session?.suspendForSleep()
            completionHandler()
        }
    }

    override func wake() {
        lifecycle.async {
            self.diagnostics?.record("wake", [:])
            self.session?.resumeFromWake()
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
        // Surviving sleep is not decided here: disconnectOnSleep
        // is a member of the app-side protocol configuration, not
        // of these network settings, and the app sets it to false
        // explicitly when it assembles this profile — so the
        // tunnel's own sleep/wake handling above manages the core
        // across sleep instead of the system tearing the tunnel
        // down for it.
        return settings
    }

    private static func loopbackSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "10.7.0.1")
        let ipv4 = NEIPv4Settings(addresses: ["10.7.0.2"], subnetMasks: ["255.255.255.255"])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: "10.7.0.1", subnetMask: "255.255.255.255")]
        settings.ipv4Settings = ipv4
        settings.mtu = 1280
        // disconnectOnSleep=false for this profile is set where
        // the member actually lives: on the app-side protocol
        // configuration in DVTLocationViewModel (see settings()).
        return settings
    }

    /// Swap IPv4 source/destination and write packets back,
    /// so traffic to 10.7.0.1 lands on this device's own
    /// RemotePairing listener. Header checksum recomputed;
    /// TCP/UDP checksums cover the pseudo-header, so they
    /// are recomputed too when present.
    private func reflectLoopback(id: UUID) {
        packetFlow.readPackets { [weak self] packets, protocols in
            // A read submitted before stop can finish after a second
            // loopback has started. Never re-submit that obsolete reader.
            self?.lifecycle.async { [weak self] in
                guard let self, self.loopbackID == id else { return }
                var reflected: [Data] = []
                var reflectedProtocols: [NSNumber] = []
                for (packet, proto) in zip(packets, protocols) {
                    if let swapped = Self.swapIPv4Endpoints(packet) {
                        reflected.append(swapped)
                        reflectedProtocols.append(proto)
                    }
                }
                if !reflected.isEmpty {
                    self.packetFlow.writePackets(reflected, withProtocols: reflectedProtocols)
                }
                self.reflectLoopback(id: id)
            }
        }
    }

    static func swapIPv4Endpoints(_ packet: Data) -> Data? {
        var bytes = [UInt8](packet)
        guard bytes.count >= 20, bytes[0] >> 4 == 4 else { return nil }
        let headerLength = Int(bytes[0] & 0x0F) * 4
        guard headerLength >= 20, bytes.count >= headerLength else { return nil }
        bytes.swapAt(12, 16); bytes.swapAt(13, 17)
        bytes.swapAt(14, 18); bytes.swapAt(15, 19)
        bytes[10] = 0; bytes[11] = 0
        let headerSum = checksum(Array(bytes[0..<headerLength]))
        bytes[10] = UInt8(headerSum >> 8); bytes[11] = UInt8(headerSum & 0xFF)
        let proto = bytes[9]
        if proto == 6 || proto == 17, bytes.count > headerLength + 8 {
            let checksumOffset = headerLength + (proto == 6 ? 16 : 6)
            if bytes.count >= checksumOffset + 2 {
                let original = UInt16(bytes[checksumOffset]) << 8 | UInt16(bytes[checksumOffset + 1])
                if proto == 17, original == 0 {
                    // UDP checksum disabled: stays disabled.
                } else {
                    bytes[checksumOffset] = 0; bytes[checksumOffset + 1] = 0
                    var pseudo = Array(bytes[12..<20])
                    pseudo += [0, proto]
                    let length = bytes.count - headerLength
                    pseudo += [UInt8(length >> 8), UInt8(length & 0xFF)]
                    var sum = checksum(pseudo + Array(bytes[headerLength...]))
                    if proto == 17, sum == 0 { sum = 0xFFFF }
                    bytes[checksumOffset] = UInt8(sum >> 8)
                    bytes[checksumOffset + 1] = UInt8(sum & 0xFF)
                }
            }
        }
        return Data(bytes)
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < bytes.count {
            sum += UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])
            index += 2
        }
        if index < bytes.count { sum += UInt32(bytes[index]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return UInt16(~sum & 0xFFFF)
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
    /// The core is swappable: the watchdog and the wake handler can
    /// restart it in place when it is proven unresponsive. Every
    /// access goes through `currentCore()` so a swap is one locked
    /// assignment and packet loops pick the new core up on their
    /// next iteration.
    private var core: HubcoreCore
    private let flow: NEPacketTunnelFlow
    private let diagnostics: TunnelDiagnosticLog?
    private let configuration: String
    private let coreFactory: () -> HubcoreCore?
    private let onReassertingChange: (Bool) -> Void
    private let onFatalStall: () -> Void
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "LilaShift.PacketFlow.write", qos: .userInitiated)
    private let reader = DispatchQueue(label: "LilaShift.PacketFlow.read", qos: .userInitiated)
    private let monitor = NWPathMonitor()
    // The provider lifecycle, path callbacks, timers, probe completions,
    // pending resets, sleep and teardown share a single ordering.
    private let control: DispatchQueue
    private let measurementQueue = DispatchQueue(label: "LilaShift.PacketFlow.measurement", qos: .utility)
    private var lastMeasurement: ContinuousClock.Instant?
    private var active = true
    private var upload: UInt64 = 0
    private var download: UInt64 = 0
    private var flowWriteFailures: UInt64 = 0
    private var lastPathSignature: String?
    private var appliedPath: String?
    private var pendingReset: DispatchWorkItem?
    private var memoryPressure: DispatchSourceMemoryPressure?
    private var isPathSatisfied = false
    private var sleeping = false
    private var watchdogTimer: DispatchSourceTimer?
    private var reasserting = false
    private var recovery = TunnelRecovery()
    private var probeID: UUID?
    private var lastProxyDownload: UInt64 = 0
    private var lastProbeOKUptime = ProcessInfo.processInfo.systemUptime
    private let startedUptime = ProcessInfo.processInfo.systemUptime
    // Packet counters and timestamps are the only high-frequency shared state.
    private var firstPacketUptime: TimeInterval?
    private var lastPacketUptime: TimeInterval?
    private var lastUploadUptime: TimeInterval?
    private static let watchdogInterval: TimeInterval = 15

    init(core: HubcoreCore, flow: NEPacketTunnelFlow, control: DispatchQueue, diagnostics: TunnelDiagnosticLog? = nil,
         configuration: String, coreFactory: @escaping () -> HubcoreCore?,
         onReassertingChange: @escaping (Bool) -> Void = { _ in },
         onFatalStall: @escaping () -> Void = {}) {
        self.core = core
        self.flow = flow
        self.control = control
        self.diagnostics = diagnostics
        self.configuration = configuration
        self.coreFactory = coreFactory
        self.onReassertingChange = onReassertingChange
        self.onFatalStall = onFatalStall
    }

    private func currentCore() -> HubcoreCore { lock.withLock { core } }

    private var isActive: Bool { lock.withLock { active } }

    /// Do not invalidate live TCP flows when an unused radio appears,
    /// interfaces reorder or the tunnel's own virtual interface changes.
    private static func pathSignature(for path: Network.NWPath) -> String {
        let uplinks = path.availableInterfaces.filter {
            $0.type != .loopback && $0.type != .other && path.usesInterfaceType($0.type)
        }.map { "\($0.type):\($0.name)" }.sorted()
        return "\(path.supportsIPv4)|\(path.supportsIPv6)|" + uplinks.joined(separator: ",")
    }

    /// Use the outbound tracker's *received* payload, not writes into the
    /// TUN (or locally synthesized TCP ACKs), as evidence of proxy recovery.
    private func notePacketActivity() {
        guard isActive, isPathSatisfied, !sleeping else { return }
        recovery.recovered()
        lastProbeOKUptime = ProcessInfo.processInfo.systemUptime
        if reasserting {
            reasserting = false
            diagnostics?.record("recovered", [:])
            onReassertingChange(false)
        }
    }

    private func setReasserting(_ value: Bool) {
        guard reasserting != value else { return }
        reasserting = value
        onReassertingChange(value)
    }

    private func sawProxyReply() -> Bool {
        guard let metrics = try? JSONDecoder().decode(
            RouteTraffic.self, from: Data(currentCore().trafficSnapshot().utf8)) else { return false }
        defer { lastProxyDownload = metrics.proxyDownload }
        return metrics.proxyDownload > lastProxyDownload
    }

    /// Coalesce flaps. Returning to the same link or merely waking is
    /// probe-only: sing-box ResetNetwork closes even healthy connections.
    private func schedulePathCheck() {
        pendingReset?.cancel()
        probeID = nil
        guard !sleeping, isPathSatisfied else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.isPathSatisfied, !self.sleeping else { return }
            self.pendingReset = nil
            if let applied = self.appliedPath, applied != self.lastPathSignature {
                self.currentCore().networkChanged()
                self.diagnostics?.record("networkReset", ["reason": "uplink"])
                self.recovery.recovered()
            }
            self.appliedPath = self.lastPathSignature
            self.watchdogTick(force: true)
        }
        pendingReset = work
        control.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func suspendForSleep() {
        sleeping = true
        pendingReset?.cancel()
        pendingReset = nil
        probeID = nil
    }

    func resumeFromWake() {
        guard isActive else { return }
        sleeping = false
        schedulePathCheck()
    }

    func restartCore() -> Bool {
        guard isActive, let fresh = coreFactory() else { return false }
        currentCore().stop()
        do { try fresh.start(configuration) } catch { return false }
        lock.withLock { core = fresh }
        lastProxyDownload = 0
        return true
    }

    /// Neither a timeout nor a late result can race a newer session. There
    /// is no shared mutable result box and no thread waiting on a semaphore.
    private func probeCore(completion: @escaping (TunnelRecovery.Probe) -> Void) {
        let id = UUID()
        probeID = id
        let core = currentCore()
        let finish: (TunnelRecovery.Probe) -> Void = { [weak self] result in
            guard let self, self.probeID == id else { return }
            self.probeID = nil
            guard self.isActive, self.isPathSatisfied, !self.sleeping else { return }
            completion(result)
        }
        control.asyncAfter(deadline: .now() + 18) { finish(.coreFailure) }
        DispatchQueue.global(qos: .utility).async { [control = self.control] in
            let result = TunnelRecovery.Probe.decode(core.measureProxy())
            control.async { finish(result) }
        }
    }

    private func watchdogTick() {
        watchdogTick(force: false)
    }

    private func watchdogTick(force: Bool) {
        guard isActive, isPathSatisfied, !sleeping, pendingReset == nil,
              probeID == nil else { return }
        if sawProxyReply() && !force {
            notePacketActivity()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let demand = lock.withLock { lastUploadUptime.map { now - $0 < 60 } ?? false }
        if !force {
            if let retry = recovery.retryAt {
                guard now >= retry else { return }
            } else {
                guard now - lastProbeOKUptime >= (demand ? 45 : 180) else { return }
            }
        }
        probeCore { [weak self] result in
            guard let self else { return }
            if self.sawProxyReply() {
                self.notePacketActivity()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let action = self.recovery.observe(result, now: now, demand: demand)
            switch action {
            case .recovered:
                self.notePacketActivity()
                self.diagnostics?.record("watchdogProbeOK", [
                    "category": String(describing: result),
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
            case .retry:
                self.diagnostics?.record("watchdogRetry", ["category": String(describing: result)])
            case .reset:
                // Proven dead runtime or repeated upstream failures under
                // load: never infer a dead core just from idle time.
                self.setReasserting(true)
                self.diagnostics?.record("watchdogReset", [
                    "category": String(describing: result),
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                self.currentCore().networkChanged()
            case .restart:
                let ok = self.restartCore()
                self.diagnostics?.record("watchdogRestart", [
                    "result": ok ? "ok" : "failed",
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                if !ok { self.giveUp() }
            case .stop:
                self.giveUp()
            }
        }
    }

    private func giveUp() {
        diagnostics?.record("watchdogGiveUp", [
            "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
        ])
        stop()
        onFatalStall()
    }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, self.isActive else { return }
            let wasSatisfied = self.isPathSatisfied
            self.isPathSatisfied = path.status == .satisfied
            self.diagnostics?.record("pathChanged", [
                "status": self.isPathSatisfied ? "satisfied" : "unsatisfied",
                "interfaces": path.availableInterfaces.map { "\($0.type)" }.joined(separator: ","),
            ])
            if path.status != .satisfied {
                self.pendingReset?.cancel()
                self.pendingReset = nil
                self.probeID = nil
                self.recovery.recovered()
                self.setReasserting(true)
                return
            }
            let signature = Self.pathSignature(for: path)
            let changed = self.lastPathSignature != signature
            self.lastPathSignature = signature
            if self.appliedPath == nil {
                self.appliedPath = signature
                if !self.reasserting { return }
            }
            if changed || !wasSatisfied { self.schedulePathCheck() }
        }
        monitor.start(queue: control)
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: control)
        pressure.setEventHandler { [weak self] in
            guard let self, self.isActive, let pressure = self.memoryPressure else { return }
            self.diagnostics?.record("memoryPressure", [
                "level": pressure.data.contains(.critical) ? "critical" : "warning",
            ])
            let core = self.currentCore()
            DispatchQueue.global(qos: .utility).async { core.trimMemory() }
        }
        memoryPressure = pressure
        pressure.resume()
        let watchdog = DispatchSource.makeTimerSource(
            queue: control)
        watchdog.schedule(deadline: .now() + Self.watchdogInterval, repeating: Self.watchdogInterval)
        watchdog.setEventHandler { [weak self] in self?.watchdogTick() }
        watchdog.resume()
        watchdogTimer = watchdog
        readOutbound()
        writer.async { [weak self] in self?.writeInbound() }
    }

    func stop() {
        guard isActive else { return }
        lock.withLock { active = false }
        probeID = nil
        setReasserting(false)
        pendingReset?.cancel()
        watchdogTimer?.cancel()
        memoryPressure?.cancel()
        memoryPressure = nil
        monitor.cancel()
        currentCore().stop()
        // Session summary: how long the tunnel lived and whether the
        // data plane ever moved a packet. A session with a start and
        // no packets is a different failure from one that flowed and
        // then stalled, and the two must not be conflated.
        let summary = lock.withLock { (upload, download, firstPacketUptime, lastPacketUptime) }
        diagnostics?.record("sessionSummary", [
            "uptimeSec": String(Int(ProcessInfo.processInfo.systemUptime - startedUptime)),
            "upBytes": String(summary.0),
            "downBytes": String(summary.1),
            "firstPacketSec": summary.2.map { String(Int($0 - startedUptime)) } ?? "none",
            "lastPacketSec": summary.3.map { String(Int($0 - startedUptime)) } ?? "none",
        ])
    }

    func traffic() -> Data? {
        let counters = lock.withLock { (upload, download, flowWriteFailures) }
        let routeMetrics = try? JSONDecoder().decode(RouteTraffic.self, from: Data(currentCore().trafficSnapshot().utf8))
        let snapshot = PacketTraffic(
            uploaded: counters.0, downloaded: counters.1, flowWriteFailures: counters.2, residentMemory: Self.residentMemory(), routes: routeMetrics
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
        let flowWriteFailures: UInt64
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
            let result = self.currentCore().measureProxy()
            complete?(result.isEmpty ? Data(#"{"error":"unknown"}"#.utf8) : Data(result.utf8))
        }
    }

    private func countPackets(uploaded: UInt64, downloaded: UInt64) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            if firstPacketUptime == nil { firstPacketUptime = now }
            lastPacketUptime = now
            if uploaded > 0 { lastUploadUptime = now }
            upload += uploaded
            download += downloaded
        }
    }

    private func readOutbound() {
        guard isActive else { return }
        flow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.reader.async {
                guard self.isActive else { return }
                var bytes: UInt64 = 0
                let core = self.currentCore()
                for packet in packets where core.injectPacket(packet) {
                    bytes += UInt64(packet.count)
                }
                if bytes > 0 { self.countPackets(uploaded: bytes, downloaded: 0) }
                self.readOutbound()
            }
        }
    }

    private func writeInbound() {
        while isActive {
            let source = currentCore()
            guard let first = source.readPacket(100), !first.isEmpty else {
                // A stopped core returns nil immediately during a swap.
                if isActive { Thread.sleep(forTimeInterval: 0.002) }
                continue
            }
            var packets = [first]
            while packets.count < 32, let next = source.readPacket(0), !next.isEmpty { packets.append(next) }
            let valid = packets.compactMap { packet -> (Data, NSNumber)? in
                guard let version = packet.first.map({ $0 >> 4 }) else { return nil }
                if version == 4 { return (packet, NSNumber(value: AF_INET)) }
                if version == 6 { return (packet, NSNumber(value: AF_INET6)) }
                return nil
            }
            guard !valid.isEmpty, isActive, source === currentCore() else { continue }
            if flow.writePackets(valid.map(\.0), withProtocols: valid.map(\.1)) {
                countPackets(uploaded: 0, downloaded: valid.reduce(0) { $0 + UInt64($1.0.count) })
            } else {
                // A failed write is not proof that retrying the same batch
                // is safe; count failures separately from Go queue drops.
                lock.withLock { flowWriteFailures += 1 }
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
    static let generatedByteLimit = 4 * 1024 * 1024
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

    /// Every candidate container, in the app's publish order. The
    /// app publishes into the first container that accepts a full
    /// write + verify, which is not necessarily the first one that
    /// resolves, so revival scans them all.
    private static var candidateContainers: [URL] {
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let hostID = Bundle(url: host)?.bundleIdentifier ?? "com.fafa.lilashift.aurora"
        var seen = Set<String>()
        var containers: [URL] = []
        for group in ["group.com.fafa.lilashift.aurora", "group." + hostID] {
            if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
               seen.insert(container.path).inserted {
                containers.append(container)
            }
        }
        return containers
    }

    /// Resolve the configuration for this start, or nil when no
    /// complete, verified configuration is available. A manifest
    /// whose file is missing or whose byte count does not match is
    /// rejected outright: starting a torn or stale file would run
    /// rules the user never confirmed.
    ///
    /// Source order: start options (app-initiated starts), then the
    /// saved profile's providerConfiguration (system-initiated
    /// starts: the Settings switch and on-demand restarts), then the
    /// App Group container (oversized configurations whose manifest
    /// the profile carries, and installs upgraded from versions that
    /// only published to the container).
    /// The configuration plus which delivery source supplied it
    /// (a coarse token for the diagnostic timeline, never content).
    static func resolve(options: [String: NSObject]?, profile: [String: Any]?) -> (data: Data, source: String)? {
        if let inline = options?["LilaShift.configuration"] as? Data {
            return (1...inlineByteLimit).contains(inline.count) ? (inline, "optionsInline") : nil
        }
        if let manifestData = options?["LilaShift.configurationManifest"] as? Data {
            return load(manifestData: manifestData).map { ($0, "optionsManifest") }
        }
        if let inline = profile?["LilaShift.configuration"] as? Data {
            return (1...inlineByteLimit).contains(inline.count) ? (inline, "profileInline") : nil
        }
        if let manifestData = profile?["LilaShift.configurationManifest"] as? Data {
            return load(manifestData: manifestData).map { ($0, "profileManifest") }
        }
        // Container fallback: the published manifest, then the
        // pre-manifest single file for upgrades.
        for containerURL in candidateContainers {
            if let pointer = try? Data(contentsOf: containerURL.appendingPathComponent(pointerFileName)),
               let data = load(manifestData: pointer) {
                return (data, "containerManifest")
            }
            if let legacy = try? Data(contentsOf: containerURL.appendingPathComponent(legacyFileName)),
               (1...generatedByteLimit).contains(legacy.count) {
                return (legacy, "containerLegacy")
            }
        }
        return nil
    }

    private static func load(manifestData: Data) -> Data? {
        guard manifestData.count <= 4_096,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData),
              manifest.isValid else { return nil }
        for containerURL in candidateContainers {
            if let data = try? Data(contentsOf: containerURL.appendingPathComponent(manifest.fileName)),
               data.count == manifest.byteCount {
                return data
            }
        }
        return nil
    }
}

/// Local-only diagnostic timeline for tunnel lifecycle events.
///
/// A tunnel that dies in the background leaves almost no trace: the
/// app was suspended, the extension may have been killed without a
/// stop callback, and the system status only says "disconnected".
/// This log keeps a bounded ring of coarse lifecycle facts — session
/// code, monotonic and wall-clock time, user intent, system status,
/// stop reason, start outcome, path transitions, first/last packet
/// activity — so the next failure can be attributed instead of
/// guessed at. It is stored only on device, never transmitted, and
/// field keys are allow-listed so no address, domain, configuration
/// content, credential or subscription data can enter it.
///
/// The app carries a mirror implementation (HubTunnelDiagnostics in
/// NetworkHubTunnelView.swift) writing the same file in the shared
/// container; the constants and field allow-list must stay in sync
/// (pinned by tests/VPNBackgroundStabilityWiringTests.py). When no
/// App Group container resolves (a re-signed install), the extension
/// falls back to its own Library directory: still on-device, still
/// bounded, retrievable from a device backup/sysdiagnose rather than
/// from the app.
final class TunnelDiagnosticLog: @unchecked Sendable {
    static let fileName = "lilashift-tunnel-diagnostics.jsonl"
    static let maxEvents = 300
    static let maxBytes = 131_072
    static let maxAge: TimeInterval = 7 * 24 * 3600
    static let allowedFieldKeys: Set<String> = [
        "source", "stage", "reason", "status", "interfaces", "bytes",
        "uptimeSec", "upBytes", "downBytes", "firstPacketSec",
        "lastPacketSec", "level", "enabled", "result", "category", "ms",
        "memoryBytes",
    ]

    private let sessionCode: String
    private let queue = DispatchQueue(label: "LilaShift.PacketFlow.diagnostics")

    init(sessionCode: String) {
        self.sessionCode = sessionCode
    }

    static func newSessionCode() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    /// Accept an externally supplied session code only when it is a
    /// short hex token; anything else is dropped, never logged raw.
    static func validatedSessionCode(_ raw: String?) -> String? {
        guard let raw, (8...16).contains(raw.count),
              raw.allSatisfy({ $0.isHexDigit }) else { return nil }
        return raw.lowercased()
    }

    func record(_ event: String, _ fields: [String: String]) {
        queue.async { [weak self] in self?.append(event: event, fields: fields) }
    }

    private static var storeDirectory: URL? {
        let host = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let hostID = Bundle(url: host)?.bundleIdentifier ?? "com.fafa.lilashift.aurora"
        for group in ["group.com.fafa.lilashift.aurora", "group." + hostID] {
            if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                return container
            }
        }
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
    }

    /// Pure trimming used by both the writer and the tests: drop
    /// expired lines, then the oldest lines until both caps hold.
    static func trimmedLines(existing: [String], appending newLine: String, now: TimeInterval) -> [String] {
        var lines = existing.filter { line in
            guard let ts = timestamp(of: line) else { return false }
            return now - TimeInterval(ts) <= maxAge
        }
        lines.append(newLine)
        while lines.count > maxEvents { lines.removeFirst() }
        while lines.count > 1,
              lines.joined(separator: "\n").utf8.count + 1 > maxBytes {
            lines.removeFirst()
        }
        return lines
    }

    static func timestamp(of line: String) -> Int? {
        guard let range = line.range(of: "\"ts\":") else { return nil }
        let rest = line[range.upperBound...]
        let digits = rest.prefix(while: { $0.isNumber })
        return Int(digits)
    }

    static func encodedLine(actor: String, session: String, event: String,
                            fields: [String: String], now: TimeInterval,
                            uptime: TimeInterval) -> String {
        var line = "{\"v\":1,\"ts\":\(Int(now)),\"mono\":\(Int(uptime)),\"actor\":\"\(actor)\",\"session\":\"\(session)\",\"event\":\"\(event)\""
        for key in fields.keys.sorted() where allowedFieldKeys.contains(key) {
            line += ",\"\(key)\":\"\(escape(fields[key] ?? ""))\""
        }
        return line + "}"
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private func append(event: String, fields: [String: String]) {
        guard let directory = Self.storeDirectory else { return }
        let url = directory.appendingPathComponent(Self.fileName)
        let now = Date().timeIntervalSince1970
        let line = Self.encodedLine(
            actor: "ext", session: sessionCode, event: event, fields: fields,
            now: now, uptime: ProcessInfo.processInfo.systemUptime)
        let existing = (try? String(contentsOf: url, encoding: .utf8))?
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init) ?? []
        let trimmed = Self.trimmedLines(existing: existing, appending: line, now: now)
        // Diagnostics must never break the tunnel: every failure is
        // dropped silently by design.
        try? (trimmed.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
