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
    private var sessionCode = "-"
    private let loopbackLock = NSLock()
    private var loopbackFlag = false
    private var loopbackActive: Bool {
        get { loopbackLock.withLock { loopbackFlag } }
        set { loopbackLock.withLock { loopbackFlag = newValue } }
    }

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
        // the system switch; the container is an accelerator for
        // large configurations, never the only path.
        let profile = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        // Adopt the app's diagnostic session code when it is well
        // formed so the app and extension timelines join up; system
        // starts carry no options and mint their own code.
        let code = TunnelDiagnosticLog.validatedSessionCode(
            options?["LilaShift.diagnosticsSession"] as? String) ?? TunnelDiagnosticLog.newSessionCode()
        sessionCode = code
        let log = TunnelDiagnosticLog(sessionCode: code)
        diagnostics = log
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
            guard self.session == nil, self.startID == nil else {
                // Duplicate start (on-demand revive racing a manual
                // start): the tunnel is already up, report success
                // instead of an error that disconnects it.
                completionHandler(nil)
                return
            }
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
                        self.loopbackActive = true
                        log.record("started", ["source": "loopback"])
                        self.reflectLoopback()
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
                        core: core, flow: self.packetFlow, diagnostics: log, configuration: config,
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
        diagnostics?.record("stopReceived", ["reason": String(reason.rawValue)])
        lifecycle.async {
            self.startID = nil
            self.loopbackActive = false
            self.session?.stop()
            self.session = nil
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
        diagnostics?.record("sleep", [:])
        lifecycle.async {
            self.session?.suspendForSleep()
            completionHandler()
        }
    }

    override func wake() {
        diagnostics?.record("wake", [:])
        lifecycle.async {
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
    private func reflectLoopback() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self, self.loopbackActive else { return }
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
            self.reflectLoopback()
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
    private var pathSatisfied = false
    private let startedUptime = ProcessInfo.processInfo.systemUptime
    private var firstPacketUptime: TimeInterval?
    private var lastPacketUptime: TimeInterval?
    // Watchdog state (all fields guarded by `lock`). The watchdog
    // exists because a hung core is invisible to every other
    // mechanism: the process lives, the system status reads
    // connected, no packet moves, and nothing ever restarts it.
    // Discipline (second-round audit): silence alone never earns
    // a disruptive action — the only response to silence is the
    // core's own egress probe, and every disruptive step (network
    // reset, core restart, on-demand hand-over) requires a failed
    // probe as proof. A healthy idle tunnel is therefore never
    // reset, and a successful probe re-arms the silence window so
    // idleness is probed at most once per threshold, not ticked
    // at periodically.
    private var watchdogTimer: DispatchSourceTimer?
    private var stallDetectedAt: TimeInterval?
    private var stallStage = 0
    private var probeInFlight = false
    private var lastProbeOKUptime: TimeInterval?
    private var gaveUp = false
    private var reasserting = false

    private static let watchdogInterval: TimeInterval = 30
    private static let stallThreshold: TimeInterval = 180
    private static let stallGrace: TimeInterval = 120

    init(core: HubcoreCore, flow: NEPacketTunnelFlow, diagnostics: TunnelDiagnosticLog? = nil,
         configuration: String, coreFactory: @escaping () -> HubcoreCore?,
         onReassertingChange: @escaping (Bool) -> Void = { _ in },
         onFatalStall: @escaping () -> Void = {}) {
        self.core = core
        self.flow = flow
        self.diagnostics = diagnostics
        self.configuration = configuration
        self.coreFactory = coreFactory
        self.onReassertingChange = onReassertingChange
        self.onFatalStall = onFatalStall
    }

    private func currentCore() -> HubcoreCore { lock.withLock { core } }

    private var isActive: Bool { lock.withLock { active } }
    private var isPathSatisfied: Bool { lock.withLock { pathSatisfied } }

    /// Identity of the underlying uplink for change detection. The
    /// interface *names* are part of the signature, not only the
    /// types in order: moving between two Wi-Fi networks, or the
    /// same radio reappearing under a different interface, changes
    /// the name while the type list stays identical, and the old
    /// signature called that "no change" — so the core never reset
    /// and kept NAT/session state for a network that was gone,
    /// presenting as connected with no traffic.
    private static func pathSignature(for path: Network.NWPath) -> String {
        "\(path.status)|" + path.availableInterfaces.map { "\($0.type):\($0.name)" }.joined(separator: ",")
    }

    private func notePacketActivity() {
        let now = ProcessInfo.processInfo.systemUptime
        let wasReasserting = lock.withLock { () -> Bool in
            if firstPacketUptime == nil { firstPacketUptime = now }
            lastPacketUptime = now
            // Real traffic ends any stall episode and any
            // reasserting state: recovery is defined by packets
            // moving again, not by a timer expiring.
            stallDetectedAt = nil
            stallStage = 0
            let was = reasserting
            reasserting = false
            return was
        }
        if wasReasserting {
            diagnostics?.record("recovered", [:])
            onReassertingChange(false)
        }
    }

    private func setReasserting(_ value: Bool) {
        let changed = lock.withLock { () -> Bool in
            guard reasserting != value else { return false }
            reasserting = value
            return true
        }
        if changed { onReassertingChange(value) }
    }

    /// Schedule the debounced core network reset (shared by the
    /// path monitor and the wake handler): the reset fires only
    /// if the path is still satisfied when the debounce expires.
    func requestNetworkReset() {
        pendingReset?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, self.isPathSatisfied else { return }
            self.currentCore().networkChanged()
            self.diagnostics?.record("networkReset", [:])
        }
        pendingReset = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Sleep entry: a reset debounced against the pre-sleep path
    /// must not fire into the sleep. Wake re-evaluates from zero.
    func suspendForSleep() {
        pendingReset?.cancel()
        pendingReset = nil
    }

    /// Wake entry: the path monitor cannot be trusted to have
    /// noticed what changed while the device slept (same path
    /// signature, dead NAT state), so liveness is proven actively.
    /// A core that answers its probe gets a network reset; a core
    /// that does not is restarted in place; a failed restart hands
    /// the tunnel to on-demand revival via the fatal callback.
    func resumeFromWake() {
        guard isActive else { return }
        probeCore { [weak self] alive in
            guard let self, self.isActive else { return }
            if alive {
                self.requestNetworkReset()
            } else if self.restartCore() {
                self.diagnostics?.record("wakeRebuild", [
                    "result": "ok",
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
            } else {
                self.diagnostics?.record("wakeRebuild", [
                    "result": "failed",
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                self.onFatalStall()
            }
        }
    }

    /// Restart the proxy core in place with the configuration this
    /// session was started with. Packet loops resolve the core per
    /// iteration, so they continue on the fresh core; the old core
    /// is stopped first so its listeners and goroutines go away.
    @discardableResult
    func restartCore() -> Bool {
        guard isActive, let fresh = coreFactory() else { return false }
        currentCore().stop()
        do { try fresh.start(configuration) } catch { return false }
        lock.withLock { core = fresh }
        return true
    }

    /// Ask the core to prove it is alive by performing its real
    /// proxy measurement. Any well-formed JSON answer — including
    /// an error category such as no_proxy in direct mode — proves
    /// the core is scheduling and responding; only a timeout, an
    /// empty reply or unparseable output counts as dead.
    private func probeCore(timeout: TimeInterval = 20, completion: @escaping (Bool) -> Void) {
        let core = currentCore()
        DispatchQueue.global(qos: .utility).async {
            let semaphore = DispatchSemaphore(value: 0)
            var result = ""
            DispatchQueue.global(qos: .utility).async {
                result = core.measureProxy()
                semaphore.signal()
            }
            guard semaphore.wait(timeout: .now() + timeout) == .success else {
                completion(false)
                return
            }
            let object = try? JSONSerialization.jsonObject(with: Data(result.utf8))
            completion(object != nil)
        }
    }

    /// Periodic liveness pass, probe-first: silence past the
    /// threshold earns only the core's own egress probe. A
    /// responsive core ends the pass untouched and re-arms the
    /// silence window (the user was simply idle). A failed probe
    /// is the proof that opens the escalation ladder: network
    /// reset plus the reasserting status (so the system and the
    /// user see the tunnel as recovering rather than connected),
    /// a second failed probe after the grace window restarts the
    /// core in place, and only a stall that survives a restart
    /// hands the tunnel over to on-demand revival.
    private func watchdogTick() {
        guard isActive else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let state = lock.withLock {
            (lastPacketUptime, pathSatisfied, stallDetectedAt, stallStage, probeInFlight, lastProbeOKUptime)
        }
        // No path, no verdict: reasserting was already raised by
        // the path handler, and there is no network to probe over.
        guard state.1 else { return }
        guard now - startedUptime >= Self.stallGrace else { return }
        guard !state.4 else { return }
        if state.2 == nil {
            // No proven stall. Silence is measured from the last
            // packet *or* the last successful probe, whichever is
            // newer, so a healthy idle tunnel is probed at most
            // once per threshold and never reset on silence alone.
            let reference = max(state.0 ?? startedUptime, state.5 ?? 0)
            guard now - reference >= Self.stallThreshold else { return }
            let activityAtProbeStart = state.0
            lock.withLock { probeInFlight = true }
            probeCore { [weak self] alive in
                guard let self else { return }
                self.lock.withLock { self.probeInFlight = false }
                guard self.isActive else { return }
                // Real traffic resumed while the probe was in
                // flight: activity speaks for itself and there is
                // nothing to escalate or record.
                guard self.lock.withLock({ self.lastPacketUptime }) == activityAtProbeStart else { return }
                if alive {
                    self.diagnostics?.record("watchdogProbeOK", [
                        "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                    ])
                    self.lock.withLock {
                        self.lastProbeOKUptime = ProcessInfo.processInfo.systemUptime
                    }
                    return
                }
                // Proven dead: only now does the episode begin,
                // with the cheap remedy first.
                self.lock.withLock {
                    if self.stallDetectedAt == nil {
                        self.stallDetectedAt = ProcessInfo.processInfo.systemUptime
                    }
                    self.stallStage = 1
                }
                self.setReasserting(true)
                self.diagnostics?.record("watchdogReset", [
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                self.currentCore().networkChanged()
            }
            return
        }
        guard let detectedAt = state.2, now - detectedAt >= Self.stallGrace else { return }
        let stage = state.3
        lock.withLock { probeInFlight = true }
        probeCore { [weak self] alive in
            guard let self else { return }
            self.lock.withLock { self.probeInFlight = false }
            guard self.isActive else { return }
            // Traffic resumed while the probe was in flight: the
            // episode is already over (notePacketActivity cleared
            // it) and there is nothing to escalate.
            guard self.lock.withLock({ self.stallDetectedAt != nil }) else { return }
            if alive {
                self.diagnostics?.record("watchdogProbeOK", [
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                self.lock.withLock {
                    self.stallDetectedAt = nil
                    self.stallStage = 0
                    self.lastProbeOKUptime = ProcessInfo.processInfo.systemUptime
                }
                self.setReasserting(false)
                return
            }
            if stage < 2 {
                self.diagnostics?.record("watchdogRestart", [
                    "result": self.restartCore() ? "ok" : "failed",
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                // A fresh core gets a full grace window before it
                // is judged; a failed restart falls through to the
                // same give-up path on the next cycle.
                self.lock.withLock {
                    self.stallStage = 2
                    self.stallDetectedAt = ProcessInfo.processInfo.systemUptime
                }
            } else {
                let alreadyGaveUp = self.lock.withLock { () -> Bool in
                    let was = self.gaveUp
                    self.gaveUp = true
                    return was
                }
                guard !alreadyGaveUp else { return }
                self.diagnostics?.record("watchdogGiveUp", [
                    "memoryBytes": Self.residentMemory().map(String.init) ?? "unknown",
                ])
                self.onFatalStall()
            }
        }
    }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self, self.isActive else { return }
            let signature = Self.pathSignature(for: path)
            let changed = signature != self.lastPathSignature
            let first = self.lastPathSignature == nil
            self.lastPathSignature = signature
            self.lock.withLock { self.pathSatisfied = path.status == .satisfied }
            self.diagnostics?.record("pathChanged", [
                "status": path.status == .satisfied ? "satisfied" : "unsatisfied",
                "interfaces": path.availableInterfaces.map { "\($0.type)" }.joined(separator: ","),
            ])
            if path.status != .satisfied {
                // The network is gone: a reset debounced against the
                // previous path must not fire into the outage. The
                // return to a satisfied path produces a fresh
                // signature transition and schedules a fresh reset.
                // The tunnel reports itself as reasserting for the
                // duration of the outage instead of "connected", so
                // the state the user sees matches the data plane.
                self.pendingReset?.cancel()
                self.pendingReset = nil
                self.setReasserting(true)
                return
            }
            // Only a real uplink change warrants ResetNetwork, and
            // bursts are debounced (the tunnel itself perturbs the
            // path when it comes up). Resetting on every path object
            // change tore down live connections.
            guard changed, !first else { return }
            self.requestNetworkReset()
        }
        monitor.start(queue: DispatchQueue(label: "LilaShift.PacketFlow.path"))
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            self.diagnostics?.record("memoryPressure", [
                "level": pressure.data.contains(.critical) ? "critical" : "warning",
            ])
            self.currentCore().trimMemory()
        }
        pressure.resume()
        memoryPressure = pressure
        let watchdog = DispatchSource.makeTimerSource(
            queue: DispatchQueue(label: "LilaShift.PacketFlow.watchdog", qos: .utility))
        watchdog.schedule(deadline: .now() + Self.watchdogInterval, repeating: Self.watchdogInterval)
        watchdog.setEventHandler { [weak self] in self?.watchdogTick() }
        watchdog.resume()
        watchdogTimer = watchdog
        readOutbound()
        writer.async { [weak self] in self?.writeInbound() }
    }

    func stop() {
        lock.withLock { active = false }
        pendingReset?.cancel()
        watchdogTimer?.cancel()
        memoryPressure?.cancel()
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
        let counters = lock.withLock { (upload, download) }
        let routeMetrics = try? JSONDecoder().decode(RouteTraffic.self, from: Data(currentCore().trafficSnapshot().utf8))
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
            let result = self.currentCore().measureProxy()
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
                let core = self.currentCore()
                for packet in packets where core.injectPacket(packet) {
                    bytes += UInt64(packet.count)
                }
                if bytes > 0 { self.notePacketActivity() }
                self.lock.withLock { self.upload += bytes }
                self.readOutbound()
            }
        }
    }

    private func writeInbound() {
        while isActive {
            guard let first = currentCore().readPacket(100), !first.isEmpty else { continue }
            var packets = [first]
            while packets.count < 32, let next = currentCore().readPacket(1), !next.isEmpty { packets.append(next) }
            let valid = packets.compactMap { packet -> (Data, NSNumber)? in
                guard let version = packet.first.map({ $0 >> 4 }) else { return nil }
                if version == 4 { return (packet, NSNumber(value: AF_INET)) }
                if version == 6 { return (packet, NSNumber(value: AF_INET6)) }
                return nil
            }
            guard !valid.isEmpty, isActive else { continue }
            if flow.writePackets(valid.map(\.0), withProtocols: valid.map(\.1)) {
                notePacketActivity()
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
