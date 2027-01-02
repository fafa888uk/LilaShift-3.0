// SPDX-License-Identifier: GPL-3.0-only
import Charts
import Foundation
import NetworkExtension
import NetworkHubCore
import Observation
import Security
import SwiftUI
import UniformTypeIdentifiers
import os

struct HubTrafficSample: Identifiable {
    let id = UUID()
    let date: Date
    let uploadPerSecond: Double
    let downloadPerSecond: Double

    // Sampling is every 2s. A long gap is generally backgrounding or a
    // missing reply, not a live interval. Reset instead of displaying an
    // average across multiple sessions as a current speed.
    static func delta(uploaded: UInt64, downloaded: UInt64, previousUp: UInt64,
                      previousDown: UInt64, seconds: Double, date: Date) -> Self? {
        guard seconds.isFinite, (0.05...8).contains(seconds),
              uploaded >= previousUp, downloaded >= previousDown else { return nil }
        return Self(date: date, uploadPerSecond: Double(uploaded - previousUp) / seconds,
                    downloadPerSecond: Double(downloaded - previousDown) / seconds)
    }

    static func rate(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        let units = ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"]
        var amount = value
        var index = 0
        while amount >= 1024, index + 1 < units.count {
            index += 1
            amount /= 1024
        }
        let places = amount < 100 && index > 0 ? 1 : 0
        return amount.formatted(.number.precision(.fractionLength(places))) + " " + units[index]
    }
}

struct HubProxyMeasurement: Decodable {
    let address: String?
    let milliseconds: Double?
    let error: String?
    let detail: String?

    var verifiedLatency: Double? {
        guard error == nil, let address, !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let milliseconds, milliseconds.isFinite, milliseconds >= 0,
              milliseconds < Double(Int.max) else { return nil }
        return milliseconds
    }

    /// Specific Simplified Chinese diagnosis for the failure category the
    /// tunnel core reported, so a dead outbound says why it is dead.
    var failureText: String? {
        switch error {
        case nil: nil
        case "not_running": hubText("隧道核心未运行，请重新连接后再检测。", "The tunnel core is not running. Reconnect and retry.")
        case "no_proxy": hubText("当前没有可用的代理出站（全局直连模式无代理出口）。", "No proxy outbound is active (global direct mode has no proxy egress).")
        case "rate_limited": hubText("检测太频繁，请间隔至少 15 秒重试。", "Checks are rate limited. Wait at least 15 seconds.")
        case "dns": hubText("节点域名解析失败：引导 DNS 无响应或返回异常，请检查当前网络。", "Node domain resolution failed: bootstrap DNS did not answer.")
        case "connect_refused": hubText("连接节点被拒绝：节点端口未开放或节点已下线。", "Connection to the node was refused: port closed or node offline.")
        case "connect_reset": hubText("连接被重置：节点协议/密码可能不匹配，或链路被干扰。", "Connection was reset: protocol or credential mismatch, or interference.")
        case "unreachable": hubText("节点不可达：当前网络无法路由到节点地址。", "The node is unreachable from the current network.")
        case "timeout": hubText("连接节点超时：节点无响应，可能被封锁或已下线。", "Connection to the node timed out.")
        case "tls": hubText("TLS 握手失败：节点 TLS 参数（SNI/证书）可能不匹配。", "TLS handshake failed: node TLS settings may mismatch.")
        case "auth": hubText("节点认证失败：请核对 UUID/密码。", "Node authentication failed: check the UUID or password.")
        case "http_status": hubText("已连通代理，但出口检测服务返回异常状态。", "Proxy connected, but the egress check service returned an error.")
        case "bad_response": hubText("已连通代理，但出口检测响应无法解析。", "Proxy connected, but the egress check response was invalid.")
        case "canceled": hubText("检测已取消。", "The check was canceled.")
        default: hubText("检测失败，原因未分类。", "The check failed for an unclassified reason.")
        }
    }
}

private struct HubPacketTraffic: Decodable {
    let uploaded: UInt64
    let downloaded: UInt64
    let flowWriteFailures: UInt64?
    let residentMemory: UInt64?
    let routes: HubRouteTraffic?
}

struct HubRouteTraffic: Decodable {
    let directUpload: UInt64
    let directDownload: UInt64
    let proxyUpload: UInt64
    let proxyDownload: UInt64
    let routeMatches: UInt64
    let droppedPackets: UInt64?
}

/// Rule-set source URLs can carry tokens, so they live in the
/// Keychain at the same protection level as the vault key, not
/// in UserDefaults beside the rest of the tunnel settings.
enum HubRuleSourceKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "com.fafa.lilashift.aurora") + ".network-hub",
         kSecAttrAccount as String: "rule-sources-v1"]
    }

    static func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var entry = query
        entry[kSecValueData as String] = data
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(entry as CFDictionary, nil) == errSecSuccess
    }

    static func erase() {
        _ = SecItemDelete(query as CFDictionary)
    }
}

/// Which surface started the connection whose configuration is
/// saved in the system VPN profile. The unlock wizard's profile
/// is a temporary download configuration (only Apple's model
/// traffic proxied); the Network page must be able to tell it
/// apart from a configuration the user built for daily use, or
/// the wizard's leftovers look like the user's own VPN setup
/// (audit P2-6). The marker rides in the profile's
/// providerConfiguration under our own key; the extension only
/// reads the keys it knows and ignores this one.
enum HubConnectionOrigin: String, Sendable {
    case networkHub
    case unlockWizard

    static let providerConfigurationKey = "LilaShift.connectionOrigin"

    /// Reads the marker from a saved profile's
    /// providerConfiguration. Anything missing or unrecognised
    /// is a Network Hub configuration — every profile written
    /// before the marker existed was one.
    static func read(from providerConfiguration: [String: Any]?) -> HubConnectionOrigin {
        guard let raw = providerConfiguration?[providerConfigurationKey] as? String,
              let origin = HubConnectionOrigin(rawValue: raw) else {
            return .networkHub
        }
        return origin
    }
}

/// The app ships one provider, but the proxy and virtual-location
/// profiles are distinct. Never select or prune a loopback as a proxy.
@MainActor
enum HubVPNProfiles {
    static let loopbackName = "LilaShift Loopback"
    // The two UI flows can be opened in different navigation stacks. Hold this
    // across awaits so simultaneous starts cannot create competing profiles.
    private static var transition: UUID?
    static func reserve() -> UUID? {
        guard transition == nil else { return nil }
        let token = UUID()
        transition = token
        return token
    }
    static func release(_ token: UUID) {
        if transition == token { transition = nil }
    }

    static func running(_ state: NEVPNStatus) -> Bool {
        state != .disconnected && state != .invalid
    }

    static func loopbacks(_ all: [NETunnelProviderManager], identifier: String) -> [NETunnelProviderManager] {
        all.filter {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier
                && isLoopback($0)
        }.sorted { rank($0) < rank($1) }
    }

    private static func rank(_ manager: NETunnelProviderManager) -> Int {
        switch manager.connection.status {
        case .connected, .reasserting: return 0
        case .connecting, .disconnecting: return 1
        default: return manager.isEnabled ? (manager.isOnDemandEnabled ? 2 : 3) : 4
        }
    }
    static let generationKey = "LilaShift.profileGeneration"

    static func isLoopback(_ manager: NETunnelProviderManager) -> Bool {
        let proto = manager.protocolConfiguration as? NETunnelProviderProtocol
        return proto?.serverAddress == loopbackName ||
            proto?.providerConfiguration?["LilaShift.configuration"] as? Data == Data("lilashift-loopback-v1".utf8)
    }

    static func proxies(_ all: [NETunnelProviderManager], identifier: String) -> [NETunnelProviderManager] {
        let proxies = all.filter {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier
                && !isLoopback($0)
        }
        return proxies.sorted { rank($0) < rank($1) }
    }
}

/// NEVPNConnection can still carry the previous status after a failed
/// preference read. Only the resolved state may drive editing and switching.
enum HubVPNConfigurationPanel: Equatable {
    case checking, unavailable, edit, current, lastSaved

    static func resolve(_ state: HubVPNState, busy: Bool, confirmed: Bool) -> Self {
        switch state {
        case .unknown, .unreadable: return busy ? .checking : .unavailable
        case .unsupported: return .unavailable
        case .notConfigured, .disconnected, .failed: return busy ? .checking : .edit
        case .connected, .reasserting, .connecting, .disconnecting:
            return confirmed ? .current : .lastSaved
        }
    }

    static func selectionChanged(active: HubTunnelSessionSettings, nodeID: UUID?, candidates: [UUID]) -> Bool {
        guard active.allowsNodeSwitch else { return false }
        if active.automatic {
            guard (2...8).contains(candidates.count), Set(candidates).count == candidates.count else { return false }
            return Set(active.candidateIDs) != Set(candidates)
        }
        return nodeID != nil && nodeID != active.nodeID
    }
}

/// Local UI metadata only. An uncommitted form is not the running profile.
/// A new system manager or a different generation invalidates all old labels.
/// No raw profile, addresses, credentials, rule sources or user rules are saved.
struct HubLastAppliedChoice: Codable {
    private let generation: String
    private let choice: HubTunnelSessionSettings

    static func encode(_ choice: HubTunnelSessionSettings, generation: String?) -> Data? {
        guard let generation, HubTunnelConfigurationManifest.isValidGeneration(generation),
              choice.hasValidSelection, choice.candidateIDs.count <= 8 else { return nil }
        let record = Self(generation: generation, choice: choice.persistedForm)
        return try? JSONEncoder().encode(record)
    }

    static func restore(_ data: Data?, generation: String?, ruleSources: String) -> HubTunnelSessionSettings? {
        guard let generation, HubTunnelConfigurationManifest.isValidGeneration(generation),
              let data, !data.isEmpty, data.count <= 4096,
              let record = try? JSONDecoder().decode(Self.self, from: data),
              record.generation == generation, record.choice.ruleSources.isEmpty,
              record.choice.hasValidSelection, record.choice.candidateIDs.count <= 8 else { return nil }
        var choice = record.choice
        choice.ruleSources = ruleSources
        return choice
    }
}

@MainActor @Observable
final class NetworkHubTunnelController {
    var status: NEVPNStatus = .invalid
    /// The unified state every surface reports (home, auto restore,
    /// network hub resolve through the same HubVPNState rules).
    private(set) var state: HubVPNState = .unreadable
    /// Whether on-demand auto-reconnect is actually saved in system
    /// preferences, as last verified by read-back.
    private(set) var autoReconnectEnabled = false
    /// A save that failed but did not stop the user's action
    /// (auto-reconnect toggle, rule sources, shared configuration).
    var saveWarning: String?
    var error: String?
    var busy = false
    private(set) var localTunnelActive = false
    var measuring = false
    var measurement: HubProxyMeasurement?
    var measurementAt: Date?
    /// The shown measurement predates the latest failure or
    /// disconnect and must be labelled historical.
    var measurementIsStale = false
    var hasMeasurementError = false
    var measurementFailure: String?
    var uploaded: UInt64?
    var downloaded: UInt64?
    var flowWriteFailures: UInt64?
    var residentMemory: UInt64?
    var routeTraffic: HubRouteTraffic?
    var samples: [HubTrafficSample] = []
    var connectedAt: Date?
    /// Last used connection choices, restored on re-entry and relaunch.
    private(set) var settings: HubTunnelSessionSettings
    /// Choices behind the connection that is actually up or coming up.
    /// Cleared when the tunnel reports disconnected, so a failed switch
    /// never keeps presenting the old configuration as connected.
    private(set) var activeSettings: HubTunnelSessionSettings?
    /// Which surface the saved profile belongs to, read back from
    /// the profile itself on every load and set on every start.
    /// Unlike `activeSettings` this survives disconnect: the
    /// wizard's leftover profile is exactly what the Network page
    /// banner needs to surface after the wizard is long gone.
    private(set) var activeOrigin: HubConnectionOrigin = .networkHub

    /// A wizard-origin profile is currently saved in system
    /// preferences (connected or not): the Network page shows
    /// its banner with a one-tap disconnect-and-restore.
    var hasWizardConfiguration: Bool {
        activeOrigin == .unlockWizard && (managerPresent ?? false)
    }
    private var gate = HubOperationGate()
    /// Monotonic lifecycle counter: every connect attempt and every
    /// manual stop advances it. Deferred work (the auto-reconnect
    /// save, the deferred half of stop) captures the epoch it belongs
    /// to and abandons when a newer lifecycle has begun, so a stale
    /// task can never stop, clear or re-arm a newer session.
    @ObservationIgnored private var lifecycleEpoch = 0
    /// Diagnostic session code of the live or in-flight connection,
    /// handed to the extension in the start options so both sides of
    /// the local diagnostic timeline share one session identity.
    @ObservationIgnored private var activeDiagnosticsSession: String?
    private var lastSample: ContinuousClock.Instant?
    @ObservationIgnored private var trafficRequest: UUID?
    private(set) var trafficUnavailable = false

    var latestLiveSample: HubTrafficSample? {
        guard state == .connected, let lastSample,
              lastSample.duration(to: .now) <= .seconds(8) else { return nil }
        return samples.last
    }
    private var manager: NETunnelProviderManager?
    @ObservationIgnored private var ruleSourceSave: Task<Void, Never>?
    /// Whether the current rule sources are safely in the Keychain.
    /// Until they are, UserDefaults keeps the full settings as a
    /// fallback so a kill during the debounced save loses nothing;
    /// a successful Keychain write strips them back out.
    @ObservationIgnored private var ruleSourcesInKeychain = true
    @ObservationIgnored private var loadFailed = false
    @ObservationIgnored private var managerPresent: Bool?
    @ObservationIgnored private var lastAttemptFailed = false
    @ObservationIgnored private var statusObserver: NSObjectProtocol?
    /// Publication behind the in-flight or live connection, for
    /// rollback when the start fails.
    @ObservationIgnored private var publication: SharedTunnelConfiguration.Publication?
    private(set) var enablingAutoReconnect = false
    private(set) var reconnectWarning: String?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    private(set) var stopping = false
    /// Bounded retry bookkeeping for the on-demand save: which
    /// connection generation the attempts belong to and how many
    /// saves have been tried for it. The previous design recorded
    /// the attempted generation on the first try and never tried
    /// again, so one failed save permanently disarmed revival for
    /// that connection (the "killed and never comes back" window).
    @ObservationIgnored private var autoReconnectAttemptGeneration: String?
    @ObservationIgnored private var autoReconnectAttemptCount = 0
    private static let autoReconnectMaxAttempts = 3
    /// Identifies the current connection's persisted configuration:
    /// the container publication's generation when one landed, else a
    /// per-connect token when the saved profile alone carries the
    /// configuration. Nil when nothing was persisted anywhere, which
    /// is the only case where auto-reconnect must stay off.
    @ObservationIgnored private var persistenceGeneration: String?

    init() {
        var loaded = HubTunnelSessionSettings.decoded(
            from: UserDefaults.standard.data(forKey: NetworkHubLocalSettings.tunnelSettings)
        ) ?? HubTunnelSessionSettings()
        if loaded.ruleSources.isEmpty {
            loaded.ruleSources = HubRuleSourceKeychain.load() ?? ""
        } else if HubRuleSourceKeychain.save(loaded.ruleSources) {
            // Migrate a pre-Keychain value out of UserDefaults.
            if let data = loaded.persistedForm.encoded() {
                UserDefaults.standard.set(data, forKey: NetworkHubLocalSettings.tunnelSettings)
            }
        } else {
            // Migration failed: the defaults copy stays as the
            // fallback so the value is not lost; the next remember
            // retries the Keychain write.
            ruleSourcesInKeychain = false
        }
        settings = loaded
        if Self.providerIdentifier == nil { state = .unsupported }
        // The controller is the single status source: it observes
        // system changes itself instead of relying on whichever view
        // happens to be on screen.
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatus() }
        }
    }

    deinit {
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver) }
    }

    /// Remember form choices without claiming a connection uses them.
    /// Non-secret choices persist immediately; rule sources go to
    /// the Keychain, debounced so typing does not write per keystroke.
    func remember(_ updated: HubTunnelSessionSettings) {
        let sourcesChanged = updated.ruleSources != settings.ruleSources
        settings = updated
        if sourcesChanged { ruleSourcesInKeychain = false }
        let persisted = ruleSourcesInKeychain ? updated.persistedForm : updated
        if let data = persisted.encoded() {
            UserDefaults.standard.set(data, forKey: NetworkHubLocalSettings.tunnelSettings)
        } else {
            saveWarning = hubText("连接设置保存失败，重启应用后可能恢复为上次保存的选择。",
                                  "Connection settings could not be saved; they may revert on relaunch.")
        }
        guard sourcesChanged else { return }
        ruleSourceSave?.cancel()
        let value = updated.ruleSources
        ruleSourceSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, self.settings.ruleSources == value else { return }
            self.persistRuleSources(value)
        }
    }

    /// Write pending rule sources now (leaving the page, connecting).
    func flushRuleSources() {
        ruleSourceSave?.cancel()
        ruleSourceSave = nil
        persistRuleSources(settings.ruleSources)
    }

    private func persistRuleSources(_ value: String) {
        if HubRuleSourceKeychain.save(value) {
            ruleSourcesInKeychain = true
            if let data = settings.persistedForm.encoded() {
                UserDefaults.standard.set(data, forKey: NetworkHubLocalSettings.tunnelSettings)
            } else {
                saveWarning = hubText("连接设置保存失败，重启应用后可能恢复为上次保存的选择。",
                                      "Connection settings could not be saved; they may revert on relaunch.")
            }
        } else if let data = settings.encoded() {
            // Keychain unavailable: keep the value in defaults as a
            // fallback rather than losing it on relaunch, and say so.
            ruleSourcesInKeychain = false
            UserDefaults.standard.set(data, forKey: NetworkHubLocalSettings.tunnelSettings)
            saveWarning = hubText("规则集来源未能存入钥匙串，已暂存本地设置；下次保存会重试。",
                                  "Rule-set sources could not be stored in the Keychain and are kept in local settings for now; saving will retry.")
        } else {
            ruleSourcesInKeychain = false
            saveWarning = hubText("规则集来源保存失败，重启应用后可能丢失。",
                                  "Rule-set sources could not be saved and may be lost on relaunch.")
        }
    }

    nonisolated static func packetProvider(in components: [(name: String, id: String, point: String)]) -> String? {
        let providers = components.filter { $0.point == "com.apple.networkextension.packet-tunnel" && !$0.id.isEmpty }
        if let known = providers.first(where: { $0.name == "LilaShiftPacketTunnel.appex" }) { return known.id }
        return providers.count == 1 ? providers[0].id : nil
    }

    static let providerIdentifier: String? = {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let extensions = (try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? []
        return packetProvider(in: extensions.compactMap { url in
            guard url.pathExtension == "appex", let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  let info = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  let point = info["NSExtensionPointIdentifier"] as? String else { return nil }
            return (url.lastPathComponent, id, point)
        })
    }()

    func load() async {
        guard Self.providerIdentifier != nil else {
            state = .unsupported
            return
        }
        guard !busy, !stopping, !enablingAutoReconnect else { return }
        await reloadManager()
    }

    /// Re-read the saved configuration from system preferences.
    /// Called on foregrounding and re-entry so a change made while
    /// the app was away (system settings, on-demand revive, another
    /// surface) is reflected instead of a stale cached status.
    func refreshFromSystem() async {
        guard Self.providerIdentifier != nil else {
            state = .unsupported
            return
        }
        guard !busy, !stopping, !enablingAutoReconnect else { updateStatus(); return }
        await reloadManager()
    }

    private func reloadManager() async {
        guard let identifier = Self.providerIdentifier else { return }
        busy = true
        defer { busy = false }
        do {
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            localTunnelActive = HubVPNProfiles.loopbacks(all, identifier: identifier)
                .contains { HubVPNProfiles.running($0.connection.status) }
            let matches = HubVPNProfiles.proxies(all, identifier: identifier)
            manager = matches.first
            let generation = manager.flatMap { Self.restoredProfileGeneration(from: $0) }
            if persistenceGeneration != generation {
                publication = nil
                activeSettings = nil
            }
            persistenceGeneration = generation
            activeOrigin = HubConnectionOrigin.read(
                from: (manager?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration)
            // Only retire disabled, idle copies. Never remove a selected
            // or on-demand profile, including a separate loopback.
            for duplicate in matches.dropFirst()
            where !duplicate.isEnabled && !duplicate.isOnDemandEnabled &&
                [NEVPNStatus.disconnected, .invalid].contains(duplicate.connection.status) {
                try? await duplicate.removeFromPreferences()
            }
            if loadFailed { error = nil }
            loadFailed = false
            managerPresent = manager != nil
            autoReconnectEnabled = manager?.isEnabled == true && manager?.isOnDemandEnabled == true
            if autoReconnectEnabled || manager == nil { reconnectWarning = nil }
            updateStatus()
            armOnDemandFromPersistedIntentIfNeeded()
        } catch {
            loadFailed = true
            updateStatus()
            self.error = hubText("无法读取 VPN 设置，状态未知。请检查签名和 VPN 权限。",
                                 "VPN settings could not be read; the state is unknown. Check the signature and VPN capability.")
        }
    }

    /// Candidate App Group containers for the connection intent,
    /// in the same order the configuration publication uses. The
    /// intent store mirrors into UserDefaults when no container
    /// resolves (a re-signed install), so the record survives
    /// either way; reads take the newest generation across stores.
    private static var intentContainerURLs: [URL] {
        InstalledAppGroups.tunnelContainers
    }

    private func loadConnectionIntent() -> HubConnectionIntent? {
        HubConnectionIntentStore.load(directories: Self.intentContainerURLs, defaults: .standard)
    }

    private func recordConnectionIntent(wanted: Bool, profileGeneration: String? = nil) {
        HubConnectionIntentStore.record(
            wanted: wanted, profileGeneration: profileGeneration,
            directories: Self.intentContainerURLs, defaults: .standard,
            now: Date().timeIntervalSince1970)
    }

    /// Re-arm on-demand for a tunnel this process did not start.
    /// After a relaunch the in-memory publication and generation
    /// are gone, so the connect-time arming path can never run for
    /// an already-running tunnel — and before the intent record
    /// existed, the re-arm guard demanded exactly that in-memory
    /// generation, so a tunnel whose on-demand was lost stayed
    /// unrevivable until the user reconnected by hand. The
    /// persisted intent is the surviving record of what the user
    /// asked for: when it says the connection is wanted, the
    /// tunnel is up and on-demand is off, restore the generation
    /// token from the saved profile and arm through the same path
    /// a fresh connect uses.
    private func armOnDemandFromPersistedIntentIfNeeded() {
        guard let manager,
              HubConnectionIntent.shouldArmOnDemand(
                  intent: loadConnectionIntent(),
                  isWizardOrigin: activeOrigin == .unlockWizard,
                  tunnelActive: status == .connected || status == .reasserting,
                  onDemandEnabled: manager.isOnDemandEnabled)
        else { return }
        if persistenceGeneration == nil {
            persistenceGeneration = Self.restoredProfileGeneration(from: manager)
        }
        guard persistenceGeneration != nil else { return }
        enableAutoReconnectIfNeeded()
    }

    /// Identity token for a connection this process did not start:
    /// the container generation named by the profile manifest when
    /// there is one, else a stable digest of the profile-carried
    /// configuration, so the token is identical on every relaunch
    /// of the same saved profile.
    private static func restoredProfileGeneration(from manager: NETunnelProviderManager) -> String? {
        let profile = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        if let manifest = HubTunnelConfigurationManifest.decoded(
            from: profile?["LilaShift.configurationManifest"] as? Data) {
            return manifest.generation
        }
        if let inline = profile?["LilaShift.configuration"] as? Data, !inline.isEmpty {
            if let generation = profile?[HubVPNProfiles.generationKey] as? String, !generation.isEmpty {
                return generation
            }
            var hash: UInt64 = 0xcbf29ce484222325
            for byte in inline { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
            return "restored-" + String(hash, radix: 16)
        }
        return nil
    }

    /// Appended to a start failure when the compensating
    /// rollback of the shared configuration could not be
    /// confirmed (audit P2-15): the container may hold an
    /// incomplete configuration, and the user is told so
    /// instead of hearing the previous state was kept.
    private var rollbackUnconfirmedNote: String {
        hubText("另外，旧配置的回滚未确认，共享容器中可能留有未完成的配置；如后续连接异常，请先断开一次再重连。",
                " Also, rolling back the previous configuration could not be confirmed; an incomplete configuration may remain in the shared container. If later connections misbehave, disconnect once and reconnect.")
    }

    var autoReconnectText: String {
        if enablingAutoReconnect { return hubText("正在保存", "Saving") }
        if stopping { return hubText("断开中", "Disconnecting") }
        guard let enabled = state.confirmedOnDemand(autoReconnectEnabled, unconfirmed: reconnectWarning != nil) else {
            return LilaCopy.localized("待确认", "Unverified")
        }
        return enabled ? hubText("已开启", "On") : hubText("未开启", "Off")
    }

    var statusText: String {
        switch state {
        case .unsupported: hubText("此包不支持 VPN", "VPN unsupported in this package")
        case .notConfigured: hubText("未配置", "Not configured")
        case .disconnected: hubText("已断开", "Disconnected")
        case .connecting: hubText("连接中", "Connecting")
        case .connected: hubText("已连接", "Connected")
        case .reasserting: hubText("恢复中", "Reconnecting")
        case .disconnecting: hubText("断开中", "Disconnecting")
        case .failed: hubText("连接失败", "Connection failed")
        case .unreadable: hubText("状态不可读", "State unavailable")
        case .unknown: hubText("未知", "Unknown")
        }
    }

    func updateStatus() {
        let previousStart = connectedAt
        status = manager?.connection.status ?? .invalid
        connectedAt = manager?.connection.connectedDate
        if status == .connected || status == .connecting || status == .reasserting {
            lastAttemptFailed = false
        }
        state = HubVPNState.resolve(
            extensionEmbedded: Self.providerIdentifier != nil,
            loadFailed: loadFailed,
            managerPresent: managerPresent,
            rawStatus: manager == nil ? nil : Int(status.rawValue),
            lastAttemptFailed: lastAttemptFailed
        )
        if !state.isActiveOrTransitioning {
            activeSettings = nil
        } else if activeSettings == nil, let generation = persistenceGeneration {
            activeSettings = HubLastAppliedChoice.restore(
                UserDefaults.standard.data(forKey: NetworkHubLocalSettings.lastAppliedChoice),
                generation: generation, ruleSources: settings.ruleSources)
        }
        if (status == .connected || status == .reasserting), persistenceGeneration != nil,
           !autoReconnectEnabled, !busy, !stopping, !loadFailed {
            enableAutoReconnectIfNeeded()
        }
        // A system restart while the app is suspended can present a new
        // connectedDate without delivering an intermediate disconnect.
        if state != .connected || previousStart != connectedAt {
            trafficRequest = nil
            clearTraffic(unavailable: false)
            if measurement != nil { measurementIsStale = true }
            hasMeasurementError = false
            measurementFailure = nil
        }
    }

    func start(
        settings newSettings: HubTunnelSessionSettings, node: HubNode?, automaticNodes: [HubNode],
        rules: String, filter: HubDNSFilter, presetFreeSubscriptionNodeIDs: Set<UUID> = [],
        origin: HubConnectionOrigin = .networkHub, allowLockedRestart: Bool = false
    ) async {
        guard !busy, !stopping, !enablingAutoReconnect else { return }
        guard let identifier = Self.providerIdentifier else {
            // Degraded/Free packages have no tunnel extension. Say what
            // is missing instead of silently doing nothing on Connect.
            state = .unsupported
            error = hubText("当前安装包不含 LilaShiftPacketTunnel 隧道扩展，无法在本机建立 VPN 连接。节点与订阅仍可导入和管理；需要使用带隧道扩展的完整包，并用带 packet-tunnel-provider（Network Extension）权限的证书与描述文件签名，免费 Apple ID（Personal Team）没有该权限。",
                            "This package does not contain the LilaShiftPacketTunnel extension, so no VPN connection can start on this device. Nodes and subscriptions can still be imported and managed. Use the complete package with the tunnel extension, signed with a certificate and profiles that grant packet-tunnel-provider (Network Extension). A free Apple ID (Personal Team) has no such entitlement.")
            return
        }
        guard let transition = HubVPNProfiles.reserve() else {
            error = hubText("另一个连接操作正在进行，请稍后重试。", "Another VPN operation is in progress. Try again shortly.")
            return
        }
        defer { HubVPNProfiles.release(transition) }
        reconnectWarning = nil
        let token = gate.begin()
        lifecycleEpoch += 1
        busy = true
        error = nil
        saveWarning = nil
        lastAttemptFailed = false
        defer { busy = false }
        do {
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            guard gate.isCurrent(token), !Task.isCancelled else { updateStatus(); return }
            localTunnelActive = HubVPNProfiles.loopbacks(all, identifier: identifier)
                .contains { HubVPNProfiles.running($0.connection.status) }
            guard !localTunnelActive else {
                error = hubText("内置回环正在使用。结束配对或定位后，先断开回环再连接上网 VPN。",
                                "Loopback is in use. Finish pairing or location, then disconnect loopback before starting VPN.")
                return
            }
        } catch {
            guard gate.isCurrent(token), !Task.isCancelled else { return }
            loadFailed = true
            updateStatus()
            self.error = hubText("未能核对系统 VPN 配置，请重新读取后再连接。", "VPN settings not confirmed. Refresh before connecting.")
            return
        }
        let diagnosticsSession = HubTunnelDiagnostics.newSessionCode()
        activeDiagnosticsSession = diagnosticsSession
        HubTunnelDiagnostics.record(session: diagnosticsSession, event: "userStart")
        let configuration: Data
        do {
            let downloaded: [HubTunnelRuleFeed] = newSettings.mode == .rules ? try await NetworkHubRequests.ruleFeeds(newSettings.ruleSources) : []
            guard gate.isCurrent(token), !Task.isCancelled else { updateStatus(); return }
            let builder = Task.detached(priority: .userInitiated) { () throws -> Data in
                try Task.checkCancellation()
                var feeds = downloaded
                if newSettings.mode == .rules {
                    // Bundled snapshots fill in for referenced feeds the
                    // user has not configured (notably the China GEOIP
                    // set "cn" used by the built-in default rules), so
                    // the default rules work fully offline on first
                    // launch. A configured source of the same name wins.
                    for name in HubTunnelConfiguration.referencedFeedNames(in: rules) {
                        guard feeds.count < 4,
                              !feeds.contains(where: { $0.name == name }),
                              let bundled = HubBundledRuleFeeds.feed(named: name) else { continue }
                        feeds.append(bundled)
                    }
                }
                return try HubTunnelConfiguration.make(
                    mode: newSettings.mode, node: node, dns: newSettings.dns, customRules: rules, filter: filter,
                    automaticNodes: automaticNodes, directResolver: newSettings.directDNS,
                    proxyResolver: newSettings.proxyDNS, ruleFeeds: feeds,
                    presetFreeSubscriptionNodeIDs: presetFreeSubscriptionNodeIDs
                )
            }
            configuration = try await withTaskCancellationHandler(operation: {
                try await builder.value
            }, onCancel: { builder.cancel() })
            guard gate.isCurrent(token), !Task.isCancelled else { updateStatus(); return }
        }
        catch {
            guard gate.isCurrent(token), !Task.isCancelled else { updateStatus(); return }
            lastAttemptFailed = true
            updateStatus()
            self.error = (error as? HubTunnelConfigurationError)?.localizedDescription ??
                (error as? HubError)?.localizedDescription ??
                hubText("无法读取规则来源或配置。", "Could not read the rule source or configuration.")
            return
        }

        // Verify the actual generated size against the delivery path
        // and publish to the shared container BEFORE disconnecting
        // any running tunnel: a configuration that cannot be started
        // complete must leave the previous connection untouched.
        let delivery = HubTunnelTransport.delivery(
            configurationBytes: configuration.count,
            sharedContainerAvailable: SharedTunnelConfiguration.isContainerAvailable)
        switch delivery {
        case .exceedsGeneratedLimit:
            lastAttemptFailed = true
            updateStatus()
            error = hubText(
                "生成的 VPN 配置为 \(configuration.count) 字节，超过上限 \(HubTunnelTransport.generatedByteLimit) 字节，未连接，现有连接未改动。请减少规则或规则集后重试。",
                "The generated VPN configuration is \(configuration.count) bytes, over the \(HubTunnelTransport.generatedByteLimit)-byte limit. Nothing was connected and any existing connection is untouched. Reduce the rules or rule sets and retry.")
            return
        case .sharedContainerUnavailable:
            lastAttemptFailed = true
            updateStatus()
            error = hubText(
                "生成的 VPN 配置为 \(configuration.count) 字节，超过启动参数上限 \(HubTunnelTransport.inlineByteLimit) 字节，且当前签名没有可用的 App Group 共享容器，无法完整启动，未连接，现有连接未改动。请使用带 App Group 权限的证书与描述文件签名，或减少规则。",
                "The generated VPN configuration is \(configuration.count) bytes, over the \(HubTunnelTransport.inlineByteLimit)-byte start-options limit, and this signing has no usable App Group container, so it cannot start complete. Nothing was connected and any existing connection is untouched. Sign with App Group entitlement or reduce the rules.")
            return
        case .inline, .sharedFile:
            break
        }
        let published: SharedTunnelConfiguration.Publication?
        do {
            published = try SharedTunnelConfiguration.publish(
                configuration, allowLockedRestart: allowLockedRestart && origin == .networkHub && delivery == .sharedFile)
        } catch let publishError {
            if delivery == .sharedFile {
                lastAttemptFailed = true
                updateStatus()
                self.error = hubText(
                    "无法把 \(configuration.count) 字节的 VPN 配置写入共享容器，未连接，现有连接未改动。请检查 App Group 权限与可用空间后重试。（系统原因：\(publishError.localizedDescription)）",
                    "The \(configuration.count)-byte VPN configuration could not be written to the shared container. Nothing was connected and any existing connection is untouched. Check the App Group entitlement and free space, then retry. (System reason: \(publishError.localizedDescription))")
                return
            }
            // Inline delivery still works, and the configuration is
            // also persisted in the saved profile below, so a system
            // restart (Settings switch, on-demand) resolves it from
            // the profile with no container at all. The container is
            // only a mirror for oversized configurations; its absence
            // on a re-signed install no longer disables revival, so
            // there is nothing to warn about here.
            published = nil
        }
        publication = published
        guard gate.isCurrent(token) else {
            SharedTunnelConfiguration.rollback(published)
            publication = nil
            updateStatus()
            return
        }

        // Switching nodes while connected: stop the running tunnel and
        // wait for iOS to report it down before starting with the new
        // configuration, instead of forcing a manual disconnect first.
        if let existing = manager, ![NEVPNStatus.disconnected, .invalid].contains(existing.connection.status) {
            // A matching on-demand rule can bring the OLD node back
            // before the replacement is even saved. Disarm it first.
            if existing.isOnDemandEnabled {
                do {
                    existing.isOnDemandEnabled = false
                    try await existing.saveToPreferences()
                    try await existing.loadFromPreferences()
                    guard !existing.isOnDemandEnabled else { throw HubError.storageFailure }
                    autoReconnectEnabled = false
                } catch {
                    SharedTunnelConfiguration.rollback(published)
                    publication = nil
                    self.error = hubText("未切换：请先在系统设置中关闭旧连接的按需连接。", "Switch cancelled. Turn off On Demand for the old connection in Settings first.")
                    return
                }
            }
            guard gate.isCurrent(token) else {
                SharedTunnelConfiguration.rollback(published)
                publication = nil
                return
            }
            existing.connection.stopVPNTunnel()
            for _ in 0..<50 {
                if [NEVPNStatus.disconnected, .invalid].contains(existing.connection.status) { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            updateStatus()
            // The user may have pressed Disconnect during the wait; that
            // final action wins and the switch must not reconnect.
            guard gate.isCurrent(token) else {
                SharedTunnelConfiguration.rollback(published)
                publication = nil
                return
            }
            guard [NEVPNStatus.disconnected, .invalid].contains(existing.connection.status) else {
                SharedTunnelConfiguration.rollback(published)
                publication = nil
                error = hubText("旧连接未能及时断开，未切换节点。请先断开后重试。",
                                "The previous connection did not stop in time, so the node was not switched. Disconnect and try again.")
                return
            }
        }

        do {
            let manager = self.manager ?? NETunnelProviderManager()
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = identifier
            proto.serverAddress = "LilaShift Network Hub"
            // Explicit, not left to any default: the tunnel must
            // survive sleep (the extension's own sleep/wake
            // handling manages the core across it), and a later
            // edit must not be able to flip this by accident.
            // disconnectOnSleep is a protocol-configuration
            // property (NEVPNProtocol); the extension's
            // NEPacketTunnelNetworkSettings has no such member, so
            // this is the only place it can be set for real.
            proto.disconnectOnSleep = false
            // Persist the configuration in the saved profile itself,
            // so a system-initiated start (the Settings switch, an
            // on-demand restart) can resolve it with no start options
            // and no App Group container. Inline configurations are
            // stored whole; oversized ones store the manifest that
            // names their container generation file. Without this, a
            // re-signed install whose signing carries no usable App
            // Group container could never be started from Settings
            // at all — the profile held nothing to start from.
            switch delivery {
            case .inline:
                proto.providerConfiguration = ["LilaShift.configuration": configuration as NSData]
                persistenceGeneration = published?.manifest.generation ?? UUID().uuidString
            case .sharedFile:
                if let manifest = published?.manifest.encoded() {
                    proto.providerConfiguration = ["LilaShift.configurationManifest": manifest as NSData]
                }
                persistenceGeneration = published?.manifest.generation
            case .exceedsGeneratedLimit, .sharedContainerUnavailable:
                persistenceGeneration = nil
            }
            // The origin marker rides along in every delivery
            // form so any later load can tell whose profile this
            // is (audit P2-6); the extension ignores unknown keys.
            var profileConfiguration = proto.providerConfiguration ?? [:]
            profileConfiguration[HubConnectionOrigin.providerConfigurationKey] = origin.rawValue
            profileConfiguration[HubVPNProfiles.generationKey] = persistenceGeneration
            proto.providerConfiguration = profileConfiguration
            manager.protocolConfiguration = proto
            manager.localizedDescription = "紫序 VPN · LilaShift"
            manager.isEnabled = true
            // The configuration was persisted above (the profile
            // itself, plus the App Group container when it accepted
            // the publication). On-demand is enabled only after the
            // tunnel reports connected (see waitForOutcome):
            // enabling it here makes iOS start the tunnel itself on
            // save, racing the manual start below; the second start
            // fails and iOS tears the connection down while it still
            // shows connecting.
            manager.isOnDemandEnabled = false
            do {
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
                guard manager.isEnabled, Self.restoredProfileGeneration(from: manager) == persistenceGeneration
                else { throw HubError.storageFailure }
                autoReconnectEnabled = false
            } catch {
                let rolledBack = SharedTunnelConfiguration.rollback(published)
                publication = nil
                lastAttemptFailed = true
                managerPresent = self.manager != nil
                updateStatus()
                self.error = hubText("VPN 设置保存失败，未启动连接。请检查描述文件中的网络扩展权限后重试。",
                                "VPN settings could not be saved, so the connection was not started. Check the Network Extension entitlement in the provisioning profiles, then retry.")
                    + (rolledBack ? "" : rollbackUnconfirmedNote)
                return
            }
            managerPresent = true
            loadFailed = false
            activeOrigin = origin
            guard gate.isCurrent(token) else {
                SharedTunnelConfiguration.rollback(published)
                publication = nil
                updateStatus()
                return
            }
            guard let session = manager.connection as? NETunnelProviderSession else {
                throw HubError.unavailable
            }
            self.manager = manager
            // Persist why this connection exists before it starts:
            // the intent record is what a later relaunch consults
            // to restore on-demand for a tunnel it did not start.
            // Written before startTunnel so the status observer can
            // never see the tunnel up ahead of the intent. The
            // wizard's profile records the opposite: its temporary
            // connection is never "wanted" (audit P2-6), and every
            // failure path below records the stop as well.
            recordConnectionIntent(
                wanted: origin == .networkHub, profileGeneration: persistenceGeneration)
            // Use the same data or manifest as the saved profile. The
            // system can start that profile later without launch options.
            if delivery == .inline {
                try session.startTunnel(options: [
                    "LilaShift.configuration": configuration as NSData,
                    "LilaShift.diagnosticsSession": diagnosticsSession as NSString,
                ])
            } else if let manifest = published?.manifest.encoded() {
                try session.startTunnel(options: [
                    "LilaShift.configurationManifest": manifest as NSData,
                    "LilaShift.diagnosticsSession": diagnosticsSession as NSString,
                ])
            } else {
                throw HubError.storageFailure
            }
            activeSettings = newSettings
            // Only remember an accepted start, never an in-progress node pick.
            // NE can still report disconnected at the first observation.
            let snapshot = HubLastAppliedChoice.encode(newSettings, generation: persistenceGeneration)
            UserDefaults.standard.set(snapshot, forKey: NetworkHubLocalSettings.lastAppliedChoice)
            remember(newSettings)
            flushRuleSources()
            updateStatus()
            await waitForOutcome(token: token)
        } catch {
            let rolledBack = SharedTunnelConfiguration.rollback(published)
            publication = nil
            recordConnectionIntent(wanted: false)
            activeSettings = nil
            lastAttemptFailed = true
            updateStatus()
            self.error = hubText("iOS 未能启动 VPN。请检查描述文件中获授权的网络扩展权限。",
                                 "iOS could not start the VPN. Check the Network Extension entitlement in the provisioning profiles.")
                + (rolledBack ? "" : rollbackUnconfirmedNote)
        }
    }

    /// Enable on-demand auto-reconnect after the tunnel reports
    /// connected, verifying by read-back. Saving is never silent:
    /// failure leaves the connection up but warns that it will not
    /// revive. Also runs when a slow tunnel connects after
    /// waitForOutcome gave up waiting.
    private func enableAutoReconnectIfNeeded() {
        guard let manager, let generation = persistenceGeneration,
              manager.isEnabled, !stopping, !enablingAutoReconnect,
              !loadFailed, !autoReconnectEnabled,
              let intent = loadConnectionIntent(),
              intent.profileGeneration == generation,
              Self.restoredProfileGeneration(from: manager) == generation,
              HubConnectionIntent.shouldArmOnDemand(
                  intent: intent, isWizardOrigin: activeOrigin == .unlockWizard,
                  tunnelActive: [.connected, .reasserting].contains(manager.connection.status),
                  onDemandEnabled: manager.isOnDemandEnabled)
        else { return }
        if autoReconnectAttemptGeneration != generation {
            autoReconnectAttemptGeneration = generation
            autoReconnectAttemptCount = 0
        }
        guard autoReconnectAttemptCount < Self.autoReconnectMaxAttempts else { return }
        enablingAutoReconnect = true
        let epoch = lifecycleEpoch
        reconnectTask = Task { @MainActor in
            defer {
                enablingAutoReconnect = false
                reconnectTask = nil
            }
            while self.autoReconnectAttemptCount < Self.autoReconnectMaxAttempts {
                guard self.lifecycleEpoch == epoch, !Task.isCancelled, self.manager === manager else { return }
                if autoReconnectAttemptCount > 0 {
                    do {
                        try await Task.sleep(for: .milliseconds(autoReconnectAttemptCount == 1 ? 1000 : 3000))
                    } catch { return }
                }
                guard self.lifecycleEpoch == epoch, !Task.isCancelled else { return }
                autoReconnectAttemptCount += 1
                do {
                    // Never trust the optimistic true left in memory by a failed
                    // save. Re-read preferences before every retry.
                    if autoReconnectAttemptCount > 1 { try await manager.loadFromPreferences() }
                    guard self.lifecycleEpoch == epoch, !Task.isCancelled, manager.isEnabled,
                          self.manager === manager, self.persistenceGeneration == generation,
                          Self.restoredProfileGeneration(from: manager) == generation,
                          self.loadConnectionIntent() == intent,
                          [.connected, .reasserting].contains(manager.connection.status)
                    else { return }
                    if !manager.isOnDemandEnabled {
                        manager.onDemandRules = [NEOnDemandRuleConnect()]
                        manager.isOnDemandEnabled = true
                        try await manager.saveToPreferences()
                        guard self.lifecycleEpoch == epoch else { return }
                        try await manager.loadFromPreferences()
                    }
                    guard self.lifecycleEpoch == epoch, self.manager === manager,
                          Self.restoredProfileGeneration(from: manager) == generation else { return }
                    guard manager.isEnabled, manager.isOnDemandEnabled else { throw HubError.storageFailure }
                    autoReconnectEnabled = true
                    reconnectWarning = nil
                    autoReconnectAttemptGeneration = nil
                    autoReconnectAttemptCount = 0
                    if let publication { SharedTunnelConfiguration.commit(publication) }
                    HubTunnelDiagnostics.record(session: activeDiagnosticsSession, event: "onDemandSaved",
                                                fields: ["enabled": "true", "result": "ok"])
                    updateStatus()
                    return
                } catch {
                    guard self.lifecycleEpoch == epoch else { return }
                    manager.isOnDemandEnabled = false
                    autoReconnectEnabled = false
                    HubTunnelDiagnostics.record(session: activeDiagnosticsSession, event: "onDemandSaved",
                                                fields: ["enabled": "true", "result": "failed"])
                }
            }
            reconnectWarning = hubText("系统尚未确认按需连接，请重试或检查 VPN 设置。",
                                       "On Demand was not confirmed. Retry or check VPN settings.")
        }
    }

    /// Explicit opt-in for profiles started from Settings and for a user
    /// retry after the bounded preference writes have been exhausted.
    func requestAutoReconnect() {
        guard !busy, !stopping, !enablingAutoReconnect, !loadFailed,
              activeOrigin == .networkHub, let manager, manager.isEnabled,
              [.connected, .reasserting].contains(manager.connection.status),
              let generation = Self.restoredProfileGeneration(from: manager) else { return }
        persistenceGeneration = generation
        recordConnectionIntent(wanted: true, profileGeneration: generation)
        autoReconnectAttemptCount = 0
        reconnectWarning = nil
        enableAutoReconnectIfNeeded()
    }

    /// startTunnel returning only means iOS accepted the request. Wait
    /// for the real outcome so a tunnel that immediately fails is
    /// reported as failed, never left looking connected. A slow tunnel
    /// still connecting after the wait keeps its truthful status.
    private func waitForOutcome(token: Int) async {
        var window = HubStartWindow()
        let began = ProcessInfo.processInfo.systemUptime
        for _ in 0..<75 {
            guard gate.isCurrent(token), !Task.isCancelled else { return }
            let current = manager?.connection.status ?? .invalid
            if current == .connected || current == .reasserting {
                enableAutoReconnectIfNeeded()
                HubTunnelDiagnostics.record(session: activeDiagnosticsSession,
                                            event: current == .connected ? "connected" : "reasserting")
                updateStatus()
                return
            }
            if window.confirmedFailure(rawStatus: Int(current.rawValue),
                                       elapsed: ProcessInfo.processInfo.systemUptime - began) {
                HubTunnelDiagnostics.record(
                    session: activeDiagnosticsSession, event: "startFailed",
                    fields: ["stage": "outcome"])
                recordConnectionIntent(wanted: false)
                activeSettings = nil
                lastAttemptFailed = true
                let rolledBack = SharedTunnelConfiguration.rollback(publication)
                publication = nil
                var disableFailed = false
                if let manager {
                    manager.isOnDemandEnabled = false
                    do {
                        try await manager.saveToPreferences()
                        autoReconnectEnabled = false
                    } catch {
                        disableFailed = true
                    }
                }
                updateStatus()
                let failureStage = HubTunnelDiagnostics.latestStartFailureStage(session: activeDiagnosticsSession)
                let stageCopy: String
                switch failureStage {
                case "resolve":
                    stageCopy = hubText("连接未能建立，已保持断开：隧道扩展没能取得一份有效配置（配置解析失败）。请在紫序里重新选一次节点再连接；反复出现请导出诊断日志反馈。",
                                        "The connection could not be established and remains disconnected: the tunnel extension could not resolve a valid configuration. Pick the node again in LilaShift and reconnect; if it keeps happening, export the diagnostics log when reporting it.")
                case "settings":
                    stageCopy = hubText("连接未能建立，已保持断开：系统拒绝了隧道网络设置。请确认本机 VPN 配置未被其它应用占用后重试；反复出现请重启设备再试。",
                                        "The connection could not be established and remains disconnected: iOS rejected the tunnel network settings. Make sure no other app holds this device's VPN configuration, then retry; if it keeps happening, restart the device.")
                case "core":
                    stageCopy = hubText("连接未能建立，已保持断开：代理核心启动失败，节点配置可能不受支持或已损坏。请换一个节点重试，或重新导入该节点。",
                                        "The connection could not be established and remains disconnected: the proxy core failed to start, so the node configuration may be unsupported or damaged. Try another node, or re-import this one.")
                default:
                    stageCopy = hubText("连接未能建立，已保持断开。请检查节点可用性与签名权限后重试。",
                                        "The connection could not be established and remains disconnected. Check the node and signing entitlements, then try again.")
                }
                error = stageCopy
                    + (disableFailed
                        ? hubText("另外，自动重连关闭保存失败，系统仍可能尝试自动重连；请在系统设置中关闭该 VPN 的按需连接。",
                                  " Also, saving auto-reconnect off failed and the system may still try to reconnect; turn off on-demand for this VPN in system settings.")
                        : "")
                    + (rolledBack ? "" : rollbackUnconfirmedNote)
                return
            }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
        guard gate.isCurrent(token), !Task.isCancelled else { return }
        updateStatus()
        // The final sleep can straddle the connected notification while
        // start() is still busy, when updateStatus alone won't arm the profile.
        if status == .connected || status == .reasserting {
            enableAutoReconnectIfNeeded()
        }
    }

    func stop() {
        // Invalidate any in-flight connect/switch first: Disconnect is
        // the user's final action and must not be overridden by an
        // attempt that is still downloading rules or waiting to start.
        gate.invalidate()
        lifecycleEpoch += 1
        let epoch = lifecycleEpoch
        lastAttemptFailed = false
        HubTunnelDiagnostics.record(session: activeDiagnosticsSession, event: "userStop")
        // The stop is the user's final word on intent, recorded
        // before any early return below can skip it.
        recordConnectionIntent(wanted: false)
        let arming = reconnectTask
        arming?.cancel()
        reconnectWarning = nil
        guard Self.providerIdentifier != nil else {
            state = .unsupported
            return
        }
        guard let manager else { updateStatus(); return }
        stopping = true
        // On-demand must be off before stopping, or iOS reconnects the
        // tunnel immediately after the manual disconnect. If saving
        // that fails the tunnel is still stopped (the user's action
        // wins). Preserve the file referenced by a daily profile so
        // Settings can still start it without the app or launch options.
        manager.isOnDemandEnabled = false
        // Invalidate the persisted-connection state synchronously, on
        // the spot: a .connected notification already queued, or an
        // auto-reconnect save still in flight, must find nothing left
        // to re-arm. Deferring this into the task below left a window
        // where a late callback re-enabled on-demand over the stop.
        // The intent record is cleared in the same breath, so a later
        // relaunch cannot mistake this stopped connection for one the
        // user still wants and re-arm it.
        publication = nil
        persistenceGeneration = nil
        autoReconnectAttemptGeneration = nil
        autoReconnectAttemptCount = 0
        Task { @MainActor in
            defer { if self.lifecycleEpoch == epoch { self.stopping = false } }
            await arming?.value
            // A newer connect (or stop) since this task was queued
            // owns the manager now; running any of this would stop
            // the new session's tunnel and clear its configuration.
            guard self.lifecycleEpoch == epoch else { return }
            var warnings: [String] = []
            do {
                if arming != nil { try await manager.loadFromPreferences() }
                guard self.lifecycleEpoch == epoch else { return }
                manager.isOnDemandEnabled = false
                try await manager.saveToPreferences()
                guard self.lifecycleEpoch == epoch else { return }
                try await manager.loadFromPreferences()
                guard !manager.isOnDemandEnabled else { throw HubError.storageFailure }
                autoReconnectEnabled = false
                HubTunnelDiagnostics.record(
                    session: self.activeDiagnosticsSession, event: "onDemandSaved",
                    fields: ["enabled": "false", "result": "ok"])
            } catch {
                HubTunnelDiagnostics.record(
                    session: self.activeDiagnosticsSession, event: "onDemandSaved",
                    fields: ["enabled": "false", "result": "failed"])
                warnings.append(hubText(
                    "关闭按需连接未获确认。请在系统 VPN 设置中关闭按需连接，以免再次连接。",
                    "Confirm On Demand is off in VPN settings to prevent an unexpected reconnect."))
            }
            guard self.lifecycleEpoch == epoch else { return }
            manager.connection.stopVPNTunnel()
            let profile = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
            let keepSharedFile = activeOrigin == .networkHub &&
                HubTunnelConfigurationManifest.decoded(from: profile?["LilaShift.configurationManifest"] as? Data) != nil
            if !keepSharedFile && !SharedTunnelConfiguration.clear() {
                warnings.append(hubText(
                    "共享容器中的 VPN 配置未能清除；如系统自动重连，请在系统设置中断开该 VPN。",
                    "The VPN configuration in the shared container could not be cleared; if the system reconnects, disconnect this VPN in system settings."))
            }
            if !warnings.isEmpty { saveWarning = warnings.joined(separator: "\n") }
            updateStatus()
        }
        updateStatus()
    }

    private func clearTraffic(unavailable: Bool) {
        uploaded = nil
        downloaded = nil
        flowWriteFailures = nil
        residentMemory = nil
        routeTraffic = nil
        lastSample = nil
        samples = []
        trafficUnavailable = unavailable
    }

    func readTraffic() async {
        guard state == .connected, let sessionStart = connectedAt, trafficRequest == nil,
              !Task.isCancelled else { return }
        let request = UUID()
        trafficRequest = request
        defer { if trafficRequest == request { trafficRequest = nil } }
        let data = await message(1)
        guard !Task.isCancelled, request == trafficRequest,
              state == .connected, connectedAt == sessionStart else { return }
        guard let data, let snapshot = try? JSONDecoder().decode(HubPacketTraffic.self, from: data) else {
            clearTraffic(unavailable: true)
            return
        }
        trafficUnavailable = false
        let now = ContinuousClock.now
        if let last = lastSample, let uploaded, let downloaded {
            let delta = last.duration(to: now).components
            let seconds = Double(delta.seconds) + Double(delta.attoseconds) / 1e18
            if let sample = HubTrafficSample.delta(uploaded: snapshot.uploaded, downloaded: snapshot.downloaded,
                                                  previousUp: uploaded, previousDown: downloaded,
                                                  seconds: seconds, date: Date()) {
                samples.append(sample)
                if samples.count > 60 { samples.removeFirst() }
            } else {
                samples = []
            }
        }
        uploaded = snapshot.uploaded
        downloaded = snapshot.downloaded
        flowWriteFailures = snapshot.flowWriteFailures
        residentMemory = snapshot.residentMemory
        routeTraffic = snapshot.routes
        lastSample = now
    }

    func pollVisibleTraffic() async {
        // Local extension counters only. Never launch an outbound probe.
        while !Task.isCancelled, state == .connected {
            await readTraffic()
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    func runProxyMeasurement() async {
        guard state == .connected, let sessionStart = connectedAt, !measuring else { return }
        measuring = true
        hasMeasurementError = false
        measurementFailure = nil
        defer { measuring = false }
        // Bounded wait: an extension that never answers must surface
        // as a timeout the user can retry, not a spinner forever.
        guard let data = await message(2, timeout: .seconds(25)),
              let result = try? JSONDecoder().decode(HubProxyMeasurement.self, from: data) else {
            if state == .connected, connectedAt == sessionStart {
                HubTunnelDiagnostics.record(
                    session: activeDiagnosticsSession, event: "probe",
                    fields: ["category": "noResponse"])
                hasMeasurementError = true
                if measurement != nil { measurementIsStale = true }
                measurementFailure = hubText(
                    "检测超时或扩展无响应。已保留上次结果（历史）；请间隔至少 15 秒重试。",
                    "The check timed out or the extension did not answer. The previous result is kept as history; wait at least 15 seconds and retry.")
            }
            return
        }
        // Whether the probe verified an egress is all the diagnostic
        // timeline may know; the address itself never enters it.
        guard state == .connected, connectedAt == sessionStart else { return }
        if let failure = result.failureText {
            HubTunnelDiagnostics.record(
                session: activeDiagnosticsSession, event: "probe",
                fields: ["category": result.error ?? "unclassified"])
            measurementFailure = result.detail.map { failure + "\n" + $0 } ?? failure
            hasMeasurementError = true
            if measurement != nil { measurementIsStale = true }
        } else if let milliseconds = result.verifiedLatency {
            HubTunnelDiagnostics.record(
                session: activeDiagnosticsSession, event: "probe",
                fields: ["category": "ok", "ms": String(Int(milliseconds))])
            measurement = result
            measurementAt = Date()
            measurementIsStale = false
        } else {
            HubTunnelDiagnostics.record(
                session: activeDiagnosticsSession, event: "probe",
                fields: ["category": "badResponse"])
            hasMeasurementError = true
            if measurement != nil { measurementIsStale = true }
        }
    }

    private func message(_ kind: UInt8, timeout: Duration = .seconds(5)) async -> Data? {
        guard let session = manager?.connection as? NETunnelProviderSession else { return nil }
        // Exactly-once resume across the reply/timeout race.
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Data?, Never>?
            func install(_ continuation: CheckedContinuation<Data?, Never>) {
                lock.withLock { self.continuation = continuation }
            }
            func resume(_ value: Data?) {
                let pending = lock.withLock { () -> CheckedContinuation<Data?, Never>? in
                    defer { continuation = nil }
                    return continuation
                }
                pending?.resume(returning: value)
            }
        }
        let box = Box()
        let timer = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { box.resume(nil) }
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            box.install(continuation)
            do {
                try session.sendProviderMessage(Data([kind])) { box.resume($0) }
            } catch {
                box.resume(nil)
            }
        }
    }

}

enum NetworkHubLocalSettings {
    static let rules = "LilaShift.NetworkHub.CustomRules.v1"
    static let allowLockedRestart = "LilaShift.NetworkHub.AllowLockedRestart.v1"
    static let dnsFilterEnabled = "LilaShift.NetworkHub.DNSFilterEnabled"
    static let dnsFilterAllow = "LilaShift.NetworkHub.DNSFilterAllow"
    static let dnsFilterDeny = "LilaShift.NetworkHub.DNSFilterDeny"
    static let tunnelSettings = "LilaShift.NetworkHub.TunnelSettings.v1"
    static let lastAppliedChoice = "LilaShift.NetworkHub.LastAppliedChoice.v1"

    static func eraseRoutingSettings() {
        let defaults = UserDefaults.standard
        for key in [rules, allowLockedRestart, dnsFilterEnabled, dnsFilterAllow, dnsFilterDeny, tunnelSettings, lastAppliedChoice] {
            defaults.removeObject(forKey: key)
        }
        HubRuleSourceKeychain.erase()
    }
}

/// Document picker for rule configuration files (.conf,
/// .sgmodule, Clash YAML, plain text). See the sheet call site
/// for why this is not SwiftUI's fileImporter.
struct HubRuleFilePicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let complete: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(complete: complete, cancel: { dismiss() })
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: ([URL]) -> Void
        let cancel: () -> Void
        init(complete: @escaping ([URL]) -> Void, cancel: @escaping () -> Void) {
            self.complete = complete
            self.cancel = cancel
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancel() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls)
            cancel()
        }
    }
}

/// One counter presentation for the hub and the connection page. Both
/// consume the same, session-bound readings from the controller.
struct HubLiveReadings: View {
    let tunnel: NetworkHubTunnelController
    @Environment(\.dynamicTypeSize) private var labelSize

    var body: some View {
        let latest = tunnel.latestLiveSample
        let latency = tunnel.state == .connected && !tunnel.measurementIsStale
            ? tunnel.measurement?.verifiedLatency : nil
        let layout = labelSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 12))
                                            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            reading(hubText("下载", "Download"), "arrow.down", latest.map { HubTrafficSample.rate($0.downloadPerSecond) })
            reading(hubText("上传", "Upload"), "arrow.up", latest.map { HubTrafficSample.rate($0.uploadPerSecond) })
            reading(hubText("上次延迟", "Last latency"), "waveform.path.ecg", latency.map { hubMilliseconds($0) })
        }
        .padding(.horizontal, 6).padding(.vertical, 15)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func reading(_ title: String, _ symbol: String, _ value: String?) -> some View {
        VStack(spacing: 8) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—").font(.subheadline.bold().monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

enum HubOrbitAction: Equatable {
    case wait, refresh, connect, disconnect, importNodes, chooseNodes, closeLoopback, unavailable

    static func resolve(_ state: HubVPNState, blocked: Bool, networkEnabled: Bool, ready: Bool,
                        localActive: Bool, settings: HubTunnelSessionSettings,
                        nodes: @autoclosure () -> [UUID]) -> Self {
        guard state != .unsupported else { return .unavailable }
        guard !blocked else { return .wait }
        switch state {
        case .connected: return .disconnect
        case .unknown, .unreadable: return .refresh
        case .connecting, .disconnecting, .reasserting: return .wait
        case .unsupported: return .unavailable
        default: break
        }
        if localActive { return .closeLoopback }
        guard networkEnabled else { return .unavailable }
        guard ready else { return .wait }
        if settings.mode == .direct { return .connect }
        let ids = Set(nodes())
        if settings.automatic {
            guard ids.count >= 2 else { return .importNodes }
            if settings.hasValidSelection && ids.intersection(settings.candidateIDs).count >= 2 { return .connect }
        } else {
            guard !ids.isEmpty else { return .importNodes }
            if let id = settings.nodeID, ids.contains(id) { return .connect }
        }
        return .chooseNodes
    }
}

extension NetworkHubTunnelController {
    /// Both power controls pass the same rules, filter and enabled node snapshot to start.
    func launchLibrary(_ requested: HubTunnelSessionSettings, model: NetworkHubModel, rules: String,
                       filter: HubDNSFilter, allowLockedRestart: Bool) {
        var settings = requested
        let nodes = model.nodes
        let candidates = settings.automatic ? nodes.filter { settings.candidateIDs.contains($0.id) } : []
        if settings.automatic { settings.candidateIDs = candidates.map(\.id) }
        let node = nodes.first { $0.id == settings.nodeID }
        let preset = model.library.presetFreeSubscriptionNodeIDs
        guard settings.hasValidSelection, settings.mode == .direct || settings.automatic || node != nil else {
            error = hubText("节点已变化，请重新选择。", "Node list changed. Choose again.")
            return
        }
        Task {
            await start(settings: settings, node: node, automaticNodes: candidates,
                        rules: rules.isEmpty ? HubDefaultRules.rulesText : rules, filter: filter,
                        presetFreeSubscriptionNodeIDs: preset,
                        allowLockedRestart: allowLockedRestart && settings.mode == .rules)
        }
    }
}

struct NetworkHubTunnelView: View {
    let model: NetworkHubModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var otaCenter = OTAUpdateCenter.shared
    let tunnel: NetworkHubTunnelController
    /// Seeded from the controller's persisted settings so leaving and
    /// re-entering (or relaunching while connected) shows the real
    /// mode, node, DNS and automatic selection, not form defaults.
    @State private var form: HubTunnelSessionSettings
    @State private var choosingNodes = false
    @State private var addingNodes = false
    @AppStorage(NetworkHubLocalSettings.allowLockedRestart) private var allowLockedRestart = false
    @State private var importingRuleFile = false
    @State private var ruleImportMessage: String?
    @State private var pendingPartialImport: PendingRuleImport?
    @State private var previousRules: String?
    @State private var ruleJob: Task<Void, Never>?
    @State private var ruleJobID = UUID()
    @State private var lastSkipDetails: [String] = []
    @State private var showsSkipDetails = false

    private struct PendingRuleImport {
        let original: String
        let result: HubRuleConfigImportResult
        let report: HubRuleCapacityReport
    }
    @AppStorage(NetworkHubLocalSettings.rules) private var rules = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterEnabled) private var filterEnabled = false
    @AppStorage(NetworkHubLocalSettings.dnsFilterAllow) private var allow = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterDeny) private var deny = ""

    init(model: NetworkHubModel, tunnel: NetworkHubTunnelController) {
        self.model = model
        self.tunnel = tunnel
        _form = State(initialValue: tunnel.settings)
    }

    var body: some View {
        Form {
            if tunnel.hasWizardConfiguration {
                wizardConfigurationSection
            }
            if Self.providerIsEmbedded {
                connectionSection
                if canConnect, !tunnel.busy, form.mode == .rules {
                    Section {
                        Toggle(LilaCopy.localized("锁屏时允许大配置重连", "Allow large profiles to restart while locked"),
                               isOn: $allowLockedRestart)
                    } footer: {
                        Text(LilaCopy.localized(
                            "下次连接时应用。开启后，设备重启并首次解锁后，即使再次锁屏，隧道也能读取包含节点凭据的共享配置。默认关闭；小配置不受影响。",
                            "Applies on the next connection. After the first unlock following a restart, the tunnel can read the shared profile, including node credentials, even while locked. Off by default. Small profiles are unaffected."))
                    }
                }
                priorityRulesSection
                filterSection
            } else {
                missingExtensionSection
            }
            trafficSection
            measurementSection
            Text(hubText("VPN 连接需要主应用与隧道扩展都用带 packet-tunnel-provider（Network Extension）权限的证书与描述文件签名，且两者的包名与描述文件一致；免费 Apple ID（Personal Team）没有该权限，无法启动内置 VPN。加密解析器可看到查询域名。用于建立连接的 DNS 查询可能联系 Cloudflare，智能分流使用可识别的域名和地址。",
                         "The VPN requires both the app and the tunnel extension to be signed with a certificate and profiles granting packet-tunnel-provider (Network Extension), with matching bundle identifiers. A free Apple ID (Personal Team) has no such entitlement and cannot start the built-in VPN. The selected resolvers see DNS names, and bootstrap queries can contact Cloudflare. Rules use observable domains and addresses."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .navigationTitle(hubText("VPN 连接", "VPN connection"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addingNodes) { NetworkHubImportView(model: model) }
        .sheet(isPresented: $choosingNodes) {
            HubTunnelNodePicker(nodes: model.nodes, multiple: pickerMultiple, selected: $form.nodeID,
                                candidates: candidateBinding)
        }
        .sheet(isPresented: $importingRuleFile) {
            // SwiftUI fileImporter greys out .conf/.sgmodule on
            // device even with public.item (same failure as .p12
            // in SigningView); UIDocumentPicker in copy mode with
            // public.item lets every file be picked, and
            // importRuleFile validates size, encoding and text content.
            HubRuleFilePicker { urls in importRuleFile(.success(urls)) }
        }
        .sheet(isPresented: $showsSkipDetails) {
            NavigationStack {
                List(Array(lastSkipDetails.enumerated()), id: \.offset) { _, detail in
                    Text(detail).font(.footnote)
                }
                .navigationTitle(hubText("跳过明细", "Skipped rules"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(hubText("完成", "Done")) { showsSkipDetails = false }
                    }
                }
            }
        }
        .confirmationDialog(
            hubText("导入预览 · 仅替换分流规则", "Preview · Replace routing rules only"),
            isPresented: Binding(
                get: { pendingPartialImport != nil },
                set: { if !$0 { pendingPartialImport = nil } }),
            titleVisibility: .visible, presenting: pendingPartialImport
        ) { pending in
            Button(hubText("确认替换", "Replace rules"), role: .destructive) {
                guard pending.original == rules, canConnect, !tunnel.busy, form.mode == .rules else {
                    ruleImportMessage = hubText("配置或连接状态已变化，请重新导入。", "Settings changed. Preview the file again.")
                    return
                }
                previousRules = rules
                applyImport(pending.result, report: pending.report)
                pendingPartialImport = nil
            }
            Button(hubText("取消，保留原有规则", "Cancel, keep existing rules"), role: .cancel) {
                pendingPartialImport = nil
                ruleImportMessage = hubText("已取消导入，原有规则未改动。",
                                            "Import cancelled; existing rules were left unchanged.")
            }
        } message: { pending in
            Text(importSummary(pending.result, report: pending.report, partial: true))
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await tunnel.refreshFromSystem() }
            }
        }
        .onChange(of: form) { _, updated in
            // After app relaunch, replacing the saved baseline as the user
            // picks a node made every switch look like a no-op.
            guard configurationPanel == .edit else { return }
            tunnel.remember(updated)
        }
        .onChange(of: tunnel.activeSettings) { _, applied in
            if let applied, !choosingNodes { form = applied }
        }
        .onDisappear {
            tunnel.flushRuleSources()
            cancelRuleJob()
        }
        .onAppear {
            // Another entry point may have changed the connection while
            // this page was away; resync the form with reality.
            if !tunnel.busy { form = tunnel.activeSettings ?? tunnel.settings }
            Task { await tunnel.refreshFromSystem() }
        }
        .task(id: scenePhase == .active && tunnel.state == .connected) {
            guard scenePhase == .active else { return }
            await tunnel.pollVisibleTraffic()
        }
    }

    /// The saved profile is the unlock wizard's temporary
    /// download configuration (audit P2-6): say so plainly and
    /// offer the one-tap way back. Disconnect here disarms
    /// on-demand, stops the tunnel and clears the shared
    /// configuration — the same recovery the wizard's third
    /// step performs — and the next connection from this page
    /// saves a Network Hub profile again.
    @ViewBuilder private var wizardConfigurationSection: some View {
        Section(hubText("解锁向导的临时配置", "Unlock wizard's temporary configuration")) {
            Label(hubText("当前保存的 VPN 配置来自解锁向导，是给苹果下载模型用的临时规则（只有苹果下载流量走代理），不是你在本页保存的日常配置。",
                          "The saved VPN configuration comes from the unlock wizard: temporary rules for Apple's model downloads (only Apple's download traffic is proxied), not the everyday configuration you save on this page."),
                  systemImage: "exclamationmark.triangle")
            Button(hubText("断开并恢复", "Disconnect and restore"), systemImage: "stop.circle") {
                tunnel.stop()
            }
            .disabled(tunnel.busy)
        }
    }

    @ViewBuilder private var missingExtensionSection: some View {
        Section(hubText("系统 VPN", "System VPN")) {
            Label(hubText("此包未包含隧道扩展", "No tunnel extension in this package"), systemImage: "lock.shield")
            Text(hubText("当前安装包不含 LilaShiftPacketTunnel 隧道扩展，节点与订阅可以导入和管理，但无法在本机建立 VPN 连接。需要使用带隧道扩展的完整包，并用带 packet-tunnel-provider（Network Extension）权限的证书与描述文件签名；免费 Apple ID（Personal Team）没有该权限，无法启动内置 VPN。",
                         "This package does not contain the LilaShiftPacketTunnel extension. Nodes and subscriptions can be imported and managed, but no VPN connection can start on this device. Use the complete package with the tunnel extension, signed with a certificate and profiles that grant packet-tunnel-provider (Network Extension). A free Apple ID (Personal Team) has no such entitlement and cannot start the built-in VPN."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // One power action for this whole screen. Re-check on tap so an
    // asynchronous state change cannot turn an intended start into a stop.
    private var launchAllowed: Bool {
        canConnect && !tunnel.busy && !tunnel.stopping && !tunnel.enablingAutoReconnect &&
        ruleJob == nil && form.hasValidSelection && (form.mode == .direct || selectionExists) &&
        otaCenter.remoteFeatureEnabled(OTAFeatureFlagKey.networkHub)
    }

    private var stopAllowed: Bool {
        tunnel.state.isActiveOrTransitioning && !tunnel.stopping && tunnel.state != .disconnecting
    }

    private var setupAction: HubVPNState.SetupAction? {
        tunnel.state.setupAction(
            idle: !tunnel.busy && !tunnel.stopping && !tunnel.enablingAutoReconnect && ruleJob == nil,
            networkEnabled: otaCenter.remoteFeatureEnabled(OTAFeatureFlagKey.networkHub),
            libraryReady: model.loaded && !model.busy, requiresNode: form.mode != .direct,
            automatic: form.automatic, nodeCount: model.nodes.count,
            validSelection: form.hasValidSelection && selectionExists)
    }

    private func setupTitle(_ action: HubVPNState.SetupAction) -> String {
        switch action {
        case .refreshStatus: return LilaCopy.localized("重新读取系统 VPN 状态", "Refresh system VPN status")
        case .importNodes:
            return form.automatic
                ? LilaCopy.localized("导入节点 · 自动优选至少需要两个", "Import nodes · automatic mode needs two")
                : LilaCopy.localized("导入节点或订阅", "Import nodes or a subscription")
        case .chooseNodes: return LilaCopy.localized("选择可用节点", "Choose available nodes")
        }
    }

    private var connectionHeader: some View {
        let connected = tunnel.state == .connected
        let recovering = tunnel.state == .reasserting
        let pending = recovering || tunnel.state == .connecting || tunnel.stopping || tunnel.state == .disconnecting
        let stoppingIntent = stopAllowed
        let setup = setupAction
        let action = setup.map { setupTitle($0) } ??
            (stoppingIntent ? hubText("断开", "Disconnect") : hubText("连接", "Connect"))
        let auto = tunnel.autoReconnectText
        return VStack(spacing: 10) {
            Button {
                if stoppingIntent {
                    if stopAllowed { tunnel.stop() }
                } else if let setup {
                    guard setupAction == setup else { return }
                    switch setup {
                    case .refreshStatus: Task { await tunnel.refreshFromSystem() }
                    case .importNodes: addingNodes = true
                    case .chooseNodes: choosingNodes = true
                    }
                } else if launchAllowed {
                    startConnection(with: form)
                }
            } label: {
                LilaVPNOrbit(connected: connected, pending: pending,
                             symbol: stoppingIntent ? "stop.fill" : (setup == nil ? "power" : "chevron.right"))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(stoppingIntent ? !stopAllowed : (!launchAllowed && setup == nil))
            .accessibilityIdentifier("vpn-power")
            .accessibilityLabel(action)
            .accessibilityValue(tunnel.statusText)
            Text(tunnel.statusText)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("vpn-connection-state")
            if recovering {
                Text(hubText("正在等待网络或验证出口，请稍候。", "Waiting for a network or verifying the route."))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let setup {
                Text(setupTitle(setup))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Label(hubText("按需重连", "On Demand") + " · " + auto, systemImage: "arrow.clockwise")
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            HubLiveReadings(tunnel: tunnel)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
    }

    private var configurationPanel: HubVPNConfigurationPanel {
        .resolve(tunnel.state, busy: tunnel.busy || tunnel.stopping,
                 confirmed: tunnel.activeSettings != nil)
    }

    @ViewBuilder private var connectionSection: some View {
        Section { connectionHeader }
        Section(hubText("系统 VPN", "System VPN")) {
            if configurationPanel != .unavailable, let warning = tunnel.reconnectWarning {
                Label(warning, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
            }
            if (tunnel.state == .connected || tunnel.state == .reasserting),
               !tunnel.hasWizardConfiguration, !tunnel.autoReconnectEnabled,
               !tunnel.enablingAutoReconnect, !tunnel.stopping {
                Button(hubText("启用按需重连", "Enable On Demand"), systemImage: "arrow.clockwise.circle") {
                    tunnel.requestAutoReconnect()
                }.disabled(tunnel.busy)
            }
            if !otaCenter.remoteFeatureEnabled(OTAFeatureFlagKey.networkHub) {
                Text(hubText("网络中心已被远程停用，暂时无法建立新连接。已保存的节点与规则不受影响。",
                             "Network Hub has been remotely disabled; new connections are unavailable. Saved nodes and rules are unaffected."))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if configurationPanel == .edit {
                Picker(hubText("模式", "Mode"), selection: $form.mode) {
                    Text(hubText("智能分流", "Rules")).tag(HubTunnelMode.rules)
                    Text(hubText("全局代理", "Global proxy")).tag(HubTunnelMode.proxy)
                    Text(hubText("全局直连", "Global direct")).tag(HubTunnelMode.direct)
                }
                Picker(hubText("加密 DNS", "Encrypted DNS"), selection: $form.dns) {
                    ForEach(HubTunnelDNS.allCases) { transport in Text(transport.label).tag(transport) }
                }
                if form.mode != .proxy {
                    dnsPicker(hubText("直连 DNS", "Direct DNS"), selection: $form.directDNS)
                    Text(hubText("直连 DNS 不走代理，国内网络下海外 DNS 不可达时会自动改用 AliDNS；海外 DNS 仍可用于代理 DNS。",
                                 "Direct DNS bypasses the proxy; overseas providers unreachable on mainland networks fall back to AliDNS. They remain available for proxy DNS."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if form.mode != .direct {
                    dnsPicker(hubText("代理 DNS", "Proxy DNS"), selection: $form.proxyDNS)
                    Toggle(hubText("自动优选与故障切换", "Automatic selection and failover"), isOn: $form.automatic)
                    Button(form.automatic ? hubText("选择候选节点", "Choose candidate nodes") : hubText("选择节点", "Choose a node")) {
                        choosingNodes = true
                    }
                    if form.automatic {
                        Text(hubText("已选", "Selected") + " \(validCandidates.count) / 8")
                        Text(hubText("自动模式通过候选代理访问 gstatic.com 做 HTTPS 可达性检测，比较延迟并使用 100 毫秒容差。",
                                     "Automatic mode tests HTTPS reachability through your candidate proxies at gstatic.com. It compares latency with a 100 ms tolerance."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let selected = selectedNode {
                        Text(selected.displayName).privacySensitive()
                    } else if form.nodeID != nil {
                        Text(hubText("上次选择的节点已不在资料库中，请重新选择。",
                                     "The previously selected node is no longer in the library. Choose another node."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else if configurationPanel == .unavailable {
                if let error = tunnel.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(LilaCopy.localized("尚未确认系统 VPN 状态，重查后再选择连接方式。",
                                            "Confirm system VPN status before choosing a mode."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                NavigationLink { SigningHealthView() } label: {
                    Label(LilaCopy.localized("检查签名与 VPN 权限", "Check signing & VPN access"),
                          systemImage: "checkmark.shield")
                }
                .accessibilityIdentifier("vpn-check-signing")
            } else if configurationPanel == .current || configurationPanel == .lastSaved {
                activeSummary
                if tunnel.state == .connected {
                    if displayedSettings.allowsNodeSwitch {
                        Button(displayedSettings.automatic
                               ? hubText("选择要切换的候选节点", "Choose candidate nodes to switch to")
                               : hubText("选择要切换的节点", "Choose a node to switch to")) {
                            choosingNodes = true
                        }.disabled(tunnel.busy)
                        if displayedSettings.automatic {
                            Text(hubText("已选", "Selected") + " \(validCandidates.count) / 8")
                        } else if let selected = selectedNode {
                            Text(selected.displayName).privacySensitive()
                            if let latency = HubNodePresentation.tcpSample(selected) {
                                Text(latency).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button(hubText("切换节点并重新连接", "Switch node and reconnect"), systemImage: "arrow.triangle.2.circlepath") {
                            guard tunnel.state == .connected, !tunnel.busy, !tunnel.stopping,
                                  !tunnel.enablingAutoReconnect, selectionExists, selectionChanged else { return }
                            // The confirmed baseline (or explicitly labeled legacy
                            // fallback) never changes when only the draft changes.
                            if displayedSettings.automatic {
                                startConnection(with: displayedSettings.replacingCandidates(validCandidates.map(\.id)))
                            } else if let nodeID = form.nodeID {
                                startConnection(with: displayedSettings.replacingNode(nodeID))
                            }
                        }.disabled(tunnel.busy || tunnel.enablingAutoReconnect || tunnel.stopping || !selectionExists || !selectionChanged)
                        if !selectionChanged && selectionExists {
                            Text(configurationPanel == .current
                                 ? LilaCopy.localized("与当前选择相同，请先选择其他节点。", "Choose a different node to switch.")
                                 : LilaCopy.localized("请选择不同于上次保存的节点。", "Choose a node different from the last saved selection."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(hubText("全局直连不使用节点，没有可切换的节点。如需改用代理模式，请先断开再重新连接。",
                                     "Global direct uses no node, so there is nothing to switch. Disconnect first to reconnect in a proxy mode."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if tunnel.busy || configurationPanel == .checking { ProgressView() }
            if configurationPanel != .unavailable, let error = tunnel.error {
                Text(error).foregroundStyle(.secondary)
            }
            if let warning = tunnel.saveWarning {
                Text(warning).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// What the live connection is actually using, shown on re-entry
    /// instead of whatever the form happened to default to.
    @ViewBuilder private var activeSummary: some View {
        let active = displayedSettings
        let confirmed = configurationPanel == .current
        if !confirmed {
            Label(LilaCopy.localized("仅显示本机上次保存的选择，当前配置尚未核对。切换时将使用下方设置。",
                                     "Showing the last saved choices, not a verified live profile. Switching uses these settings."),
                  systemImage: "clock.arrow.circlepath")
                .font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("vpn-last-saved-warning")
        }
        LabeledContent(confirmed ? hubText("当前模式", "Current mode") : LilaCopy.localized("已存模式", "Saved mode"),
                       value: modeLabel(active.mode))
            .accessibilityIdentifier("vpn-profile-mode")
        LabeledContent(hubText("加密 DNS", "Encrypted DNS"), value: active.dns.label)
        if active.mode != .direct {
            if active.automatic {
                LabeledContent(hubText("自动优选", "Automatic selection"),
                               value: hubText("已选", "Selected") + " \(active.candidateIDs.count) / 8")
            } else if let nodeID = active.nodeID {
                if let node = model.nodes.first(where: { $0.id == nodeID }) {
                    LabeledContent(confirmed ? hubText("当前节点", "Current node") : LilaCopy.localized("已存节点", "Saved node"),
                                   value: node.displayName)
                        .privacySensitive()
                } else {
                    Text(model.loaded && !model.busy && model.error == nil
                         ? LilaCopy.localized("节点已不在资料库，切换前请重新选择。", "Node not found in the library. Choose a different node to switch.")
                         : LilaCopy.localized("尚未从资料库确认节点。", "Node details have not been confirmed."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var displayedSettings: HubTunnelSessionSettings {
        tunnel.activeSettings ?? tunnel.settings
    }

    private var pickerMultiple: Bool {
        tunnel.state == .connected ? displayedSettings.automatic : form.automatic
    }

    private var candidateBinding: Binding<Set<UUID>> {
        Binding(
            get: { Set(form.candidateIDs) },
            set: { form.candidateIDs = $0.sorted { $0.uuidString < $1.uuidString } }
        )
    }

    private var selectedNode: HubNode? {
        model.nodes.first { $0.id == form.nodeID }
    }

    private var validCandidates: [HubNode] {
        model.nodes.filter { form.candidateIDs.contains($0.id) }
    }

    private var selectionExists: Bool {
        if form.mode == .direct { return true }
        return pickerMultiple || form.automatic ? validCandidates.count >= 2 : selectedNode != nil
    }

    private var selectionChanged: Bool {
        HubVPNConfigurationPanel.selectionChanged(active: displayedSettings, nodeID: form.nodeID,
                                                   candidates: validCandidates.map(\.id))
    }

    private func modeLabel(_ mode: HubTunnelMode) -> String {
        switch mode {
        case .rules: hubText("智能分流", "Rules")
        case .proxy: hubText("全局代理", "Global proxy")
        case .direct: hubText("全局直连", "Global direct")
        }
    }

    private func startConnection(with requested: HubTunnelSessionSettings) {
        let filter = HubDNSFilter(enabled: filterEnabled, allowedDomains: allow, blockedDomains: deny)
        tunnel.launchLibrary(requested, model: model, rules: effectiveRules,
                             filter: filter, allowLockedRestart: allowLockedRestart)
    }

    /// The rules a connection actually uses: the user's custom rules
    /// when they have imported or written any, and the bundled
    /// default rule set (converted from the maintained Shadowrocket
    /// configuration) while the editor is still empty.
    private var effectiveRules: String {
        rules.isEmpty ? HubDefaultRules.rulesText : rules
    }

    private func importRuleFile(_ result: Result<[URL], Error>) {
        switch result {
        case let .failure(error):
            if (error as? CocoaError)?.code != .userCancelled {
                ruleImportMessage = hubText("无法打开所选文件，请重新选择。",
                                            "Could not open that file. Choose it again.")
            }
        case let .success(urls):
            guard let url = urls.first else { return }
            startRuleJob {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try NetworkHubVault.read(url, limit: HubTunnelTransport.ruleTextByteLimit, cancellable: true)
                return try HubRuleConfigImporter.decodeFile(data)
            }
        }
    }

    private func importRules(from text: String) {
        startRuleJob { text }
    }

    private func cancelRuleJob() {
        ruleJobID = UUID()
        ruleJob?.cancel()
        ruleJob = nil
    }

    /// Never parse YAML/JSON or generate a large configuration on the UI
    /// thread. Record a snapshot so stale results cannot overwrite edits.
    private func startRuleJob(_ read: @escaping @Sendable () throws -> String) {
        cancelRuleJob()
        let job = ruleJobID
        let original = rules
        let settings = form
        let filter = HubDNSFilter(enabled: filterEnabled, allowedDomains: allow, blockedDomains: deny)
        let shared = SharedTunnelConfiguration.isContainerAvailable
        ruleImportMessage = nil
        lastSkipDetails = []
        pendingPartialImport = nil
        ruleJob = Task { @MainActor in
            defer { if ruleJobID == job { ruleJob = nil } }
            let worker = Task.detached(priority: .userInitiated) { () throws -> (HubRuleConfigImportResult, HubRuleCapacityReport?) in
                try Task.checkCancellation()
                let text = try read()
                guard text.utf8.count <= HubTunnelTransport.ruleTextByteLimit else { throw HubError.tooLarge }
                let result = HubRuleConfigImporter.parse(text)
                try Task.checkCancellation()
                guard result.importedCount > 0, result.referencedFeedNames.count <= 4 else { return (result, nil) }
                let report = try HubTunnelConfiguration.capacityReport(
                    customRules: result.rulesText, filter: filter, node: nil, automaticNodes: [],
                    dns: settings.dns, directResolver: settings.directDNS, proxyResolver: settings.proxyDNS,
                    referenceFeedCount: result.referencedFeedNames.count, sharedContainerAvailable: shared)
                return (result, report)
            }
            do {
                let (result, report) = try await withTaskCancellationHandler(operation: {
                    try await worker.value
                }, onCancel: { worker.cancel() })
                guard ruleJobID == job, !Task.isCancelled else { return }
                guard original == rules, settings == form, canConnect, !tunnel.busy else {
                    ruleImportMessage = hubText("配置已变化，请重新导入。", "Settings changed. Please import again.")
                    return
                }
                previewRules(result, report: report)
            } catch {
                guard ruleJobID == job, !Task.isCancelled else { return }
                if case HubError.tooLarge = error {
                    ruleImportMessage = hubText("文件或解码文本超过 4 MiB，原有规则未变。", "File or decoded text exceeds 4 MiB. Rules unchanged.")
                } else {
                    ruleImportMessage = hubText("读取或校验失败。请检查文件权限、UTF-8 或带标记的 UTF-16 编码及规则格式。原有规则未变。",
                                                "Read or validation failed. Check access, UTF-8 or BOM-marked UTF-16 encoding, and rule syntax. Rules unchanged.")
                }
            }
        }
    }

    private func previewRules(_ result: HubRuleConfigImportResult, report: HubRuleCapacityReport?) {
        guard result.importedCount > 0 else {
            lastSkipDetails = result.skippedDetails
            ruleImportMessage = LilaCopy.localized(
                "未找到可导入的规则，原有规则未改动（跳过 \(result.skippedCount) 条：不支持 \(result.unsupportedTypeCount)、无效 \(result.invalidCount)、重复 \(result.duplicateCount)）。支持 [Rule]、[filter_local]、YAML rules 列表、规则 JSON 和纯规则文本。",
                "No importable rules found; existing rules were left unchanged (\(result.skippedCount) skipped: \(result.unsupportedTypeCount) unsupported, \(result.invalidCount) invalid, \(result.duplicateCount) duplicates). Supports [Rule], [filter_local], YAML rules lists, rule JSON, and plain rule text.")
            return
        }
        guard result.referencedFeedNames.count <= 4 else {
            ruleImportMessage = hubText(
                "未导入，原有规则未改动：规则引用了 \(result.referencedFeedNames.count) 个规则集（\(result.referencedFeedNames.joined(separator: "、"))），最多支持 4 个规则集来源。",
                "Not imported; existing rules were left unchanged: the rules reference \(result.referencedFeedNames.count) rule sets (\(result.referencedFeedNames.joined(separator: ", "))), and at most 4 rule-set sources are supported.")
            return
        }
        guard let report else { return }
        guard report.isUsable else {
            let reasonChinese = report.delivery == .exceedsGeneratedLimit
                ? "超过生成配置上限 \(HubTunnelTransport.generatedByteLimit) 字节"
                : "超过启动参数上限 \(HubTunnelTransport.inlineByteLimit) 字节且当前签名没有可用的 App Group 共享容器"
            let reasonEnglish = report.delivery == .exceedsGeneratedLimit
                ? "over the \(HubTunnelTransport.generatedByteLimit)-byte generated-configuration limit"
                : "over the \(HubTunnelTransport.inlineByteLimit)-byte start-options limit with no usable App Group container in this signing"
            ruleImportMessage = hubText(
                "未导入，原有规则未改动：\(result.importedCount) 条规则生成的 VPN 配置约 \(report.generatedBytes) 字节，\(reasonChinese)，无法完整使用。请减少规则，或使用带 App Group 权限的签名。",
                "Not imported; existing rules were left unchanged: \(result.importedCount) rules generate a VPN configuration of about \(report.generatedBytes) bytes, \(reasonEnglish), so it cannot be used complete. Reduce the rules or sign with App Group entitlement.")
            return
        }
        lastSkipDetails = result.skippedDetails
        pendingPartialImport = PendingRuleImport(original: rules, result: result, report: report)
    }

    private func applyImport(_ result: HubRuleConfigImportResult, report: HubRuleCapacityReport) {
        rules = result.rulesText
        lastSkipDetails = result.skippedDetails
        var message = importSummary(result, report: report, partial: false)
        message += " " + hubText("下次连接时使用。", "Applies on the next connection.")
        // A selected node that cannot
        // convert is a separate problem and is reported as one —
        // it no longer masquerades as a rule-import failure.
        if let node = selectedNode, let issue = HubTunnelConfiguration.conversionIssue(for: node, origin: model.library.origin(of: node)) {
            message += hubText("另：当前节点「\(node.displayName)」暂时无法连接（\(issue)），与本次导入无关，规则已保存。",
                               " Separately: the current node “\(node.displayName)” cannot connect yet (\(issue)); that is unrelated to this import and the rules are saved.")
        }
        ruleImportMessage = message
    }

    private func importSummary(
        _ result: HubRuleConfigImportResult, report: HubRuleCapacityReport, partial: Bool
    ) -> String {
        let formatChinese: String
        let formatEnglish: String
        switch result.sourceFormat {
        case .shadowrocketSurge:
            formatChinese = "[Rule] 配置"
            formatEnglish = "a [Rule] configuration"
        case .clashYAML:
            formatChinese = "YAML 规则配置"
            formatEnglish = "a YAML rules file"
        case .plainText:
            formatChinese = "纯规则文本"
            formatEnglish = "plain rule text"
        case .quantumultX:
            formatChinese = "[filter_local] 配置"
            formatEnglish = "a [filter_local] configuration"
        case .singBoxJSON:
            formatChinese = "规则 JSON"
            formatEnglish = "a rule JSON document"
        }
        var chinese = partial && result.truncatedCapacityCount == 0
            ? "将从\(formatChinese)保留 \(result.importedCount) 条规则。不会导入节点或替换订阅"
            : partial
            ? "从\(formatChinese)只能保留前 \(result.importedCount) 条规则，另有 \(result.truncatedCapacityCount) 条因 20000 条/4 MiB 上限无法导入。确认后将替换原有规则；取消则保留原有规则"
            : "已从\(formatChinese)导入 \(result.importedCount) 条规则"
        var english = partial && result.truncatedCapacityCount == 0
            ? "Keep \(result.importedCount) rules from \(formatEnglish). Nodes and subscriptions will not be changed"
            : partial
            ? "Only the first \(result.importedCount) rules from \(formatEnglish) fit; \(result.truncatedCapacityCount) more exceed the 20,000-rule / 4 MiB limit. Confirming replaces the existing rules; cancelling keeps them"
            : "Imported \(result.importedCount) rules from \(formatEnglish)"
        if result.skippedCount > 0 {
            chinese += "；跳过 \(result.skippedCount) 条（不支持类型 \(result.unsupportedTypeCount)、无效 \(result.invalidCount)、重复 \(result.duplicateCount)、位于 FINAL 之后 \(result.truncatedAfterFinalCount)、容量截断 \(result.truncatedCapacityCount)）"
            english += "; skipped \(result.skippedCount) (\(result.unsupportedTypeCount) unsupported types, \(result.invalidCount) invalid, \(result.duplicateCount) duplicates, \(result.truncatedAfterFinalCount) after FINAL, \(result.truncatedCapacityCount) capacity-truncated)"
        }
        if result.mappedPolicyCount > 0 {
            let names = result.mappedPolicies.prefix(5).joined(separator: "、")
            let moreChinese = result.mappedPolicies.count > 5 ? " 等 \(result.mappedPolicies.count) 个" : ""
            let moreEnglish = result.mappedPolicies.count > 5 ? ", \(result.mappedPolicies.count) in total" : ""
            chinese += "；\(result.mappedPolicyCount) 条策略已映射（\(names)\(moreChinese)：节点组等映射为 PROXY，REJECT 类映射为 REJECT）"
            english += "; \(result.mappedPolicyCount) policies mapped (\(names)\(moreEnglish): groups map to PROXY, REJECT variants to REJECT)"
        }
        if result.referenceCount > 0 {
            chinese += "；\(result.referenceCount) 条 GEOIP/GEOSITE/RULE-SET 规则需要在下方配置同名规则集来源（\(result.referencedFeedNames.joined(separator: "、"))），否则连接会失败（GEOIP 的 cn 中国地址集已内置，无需配置）"
            english += "; \(result.referenceCount) GEOIP/GEOSITE/RULE-SET rules need a rule-set source of the same name below (\(result.referencedFeedNames.joined(separator: ", "))), or connecting will fail (the China GEOIP set “cn” is built in)"
        }
        if !result.ignoredSections.isEmpty {
            chinese += "；文件中的 \(result.ignoredSections.joined(separator: "、")) 等非规则段未导入"
            english += "; non-rule sections (\(result.ignoredSections.joined(separator: ", "))) were not imported"
        }
        let deliveryChinese = report.needsSharedFile
            ? "经共享容器完整交付" : "可直接启动"
        let deliveryEnglish = report.needsSharedFile
            ? "delivered complete via the shared container" : "starts inline"
        chinese += "；生成的 VPN 配置约 \(report.generatedBytes) 字节\(report.isEstimate ? "（含规则集预留估算）" : "")，\(deliveryChinese)"
        english += "; the generated VPN configuration is about \(report.generatedBytes) bytes\(report.isEstimate ? " (including rule-set reserve)" : ""), \(deliveryEnglish)"
        return hubText(chinese + "。", english + ".")
    }

    @ViewBuilder private var priorityRulesSection: some View {
        if form.mode == .rules, canConnect, !tunnel.busy {
            Section(hubText("优先规则", "Priority rules")) {
                TextEditor(text: Binding(get: { rules }, set: { value in
                    if HubDefaultRules.isBundledOrNearCopy(value) {
                        // The bundled set is a factory asset: it never
                        // enters the editable store. Collapsing to the
                        // sentinel keeps the built-in in force without
                        // persisting a modifiable / exportable copy.
                        if rules != "" {
                            previousRules = nil
                            rules = ""
                        }
                        ruleImportMessage = hubText("这是内置默认规则本身，不能在此编辑或导出；连接时会自动使用它。要定制请导入自己的配置文件，或输入不同的规则。",
                                                    "That is the bundled default rule set itself; it cannot be edited or exported here. Connections use it automatically. Import your own configuration file, or type different rules, to customise.")
                    } else if rules != value {
                        previousRules = nil
                        rules = value
                    }
                })).frame(minHeight: 110)
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel(hubText("自定义规则", "Custom rules"))
                    .onAppear {
                        // Legacy stores may hold a copied bundled set
                        // (older builds copied it on "restore"). Collapse
                        // it back to the sentinel on sight.
                        if HubDefaultRules.isBundledOrNearCopy(rules) { rules = "" }
                    }
                if rules.isEmpty {
                    Text(hubText("当前未设置自定义规则，连接时将使用内置默认分流规则（国内直连、海外分流，含中国地址集与全局兜底）；导入或输入自己的规则后以自己的为准。GEOIP 的 cn 中国地址集已内置，离线可用。",
                                 "No custom rules are set; connections use the built-in default split-routing rules (China direct, overseas via proxy, with the China address set and a global fallback). Importing or typing your own rules replaces them. The China GEOIP set “cn” is built in and works offline."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(hubText("导入规则配置文件", "Import rule configuration file"), systemImage: "document") {
                    importingRuleFile = true
                }
                Button(hubText("从剪贴板导入规则", "Import rules from clipboard"), systemImage: "clipboard") {
                    if let text = UIPasteboard.general.string,
                       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        importRules(from: text)
                    } else {
                        ruleImportMessage = hubText("剪贴板中没有可导入的文本。请先复制规则配置内容。",
                                                    "The clipboard has no text to import. Copy a rule configuration first.")
                    }
                }
                if ruleJob != nil {
                    ProgressView(hubText("正在解析并检查容量…", "Parsing and checking capacity…"))
                    Button(hubText("取消导入", "Cancel import")) { cancelRuleJob() }
                }
                if let previous = previousRules {
                    Button(hubText("撤销上次替换", "Undo last replacement"), systemImage: "arrow.uturn.backward") {
                        rules = previous
                        previousRules = nil
                        lastSkipDetails = []
                        ruleImportMessage = hubText("已撤销，恢复替换前的规则。", "Previous rules restored.")
                    }.disabled(ruleJob != nil)
                }
                if let ruleImportMessage {
                    Text(ruleImportMessage).font(.footnote).foregroundStyle(.secondary).privacySensitive()
                }
                if !lastSkipDetails.isEmpty {
                    Button(hubText("查看上次导入的跳过明细（\(lastSkipDetails.count) 条）", "View the last import's skipped rules (\(lastSkipDetails.count))"), systemImage: "list.bullet.clipboard") {
                        showsSkipDetails = true
                    }
                }
                Button(hubText("恢复默认规则", "Restore the default rules"), systemImage: "arrow.counterclockwise") {
                    previousRules = rules
                    lastSkipDetails = []
                    // Sentinel, not a copy: the bundled text never
                    // enters the editable store (see
                    // HubDefaultRulesLock), so restoring cannot turn
                    // the factory set into editable / exportable text.
                    rules = ""
                    ruleImportMessage = hubText("已恢复为内置默认规则（共 \(HubDefaultRules.ruleCount) 条）。",
                                                "Restored the built-in default rules (\(HubDefaultRules.ruleCount) rules).")
                }
                Text(LilaCopy.localized(
                    "可读取 [Rule]、[filter_local]、YAML rules 列表、规则 JSON 和纯文本。最多 20,000 条、4 MiB。确认后仅替换分流规则，节点组映射为 PROXY，拒绝策略映射为 REJECT；不支持的条目会列在跳过明细中。",
                    "Import [Rule], [filter_local], YAML rules, rule JSON, or text. Limit: 20,000 rules and 4 MiB. Only routing rules are replaced. Groups map to PROXY, deny policies to REJECT. See skipped items for unsupported rules."))
                    .font(.footnote).foregroundStyle(.secondary)
                Text("DOMAIN-SUFFIX, example.net, DIRECT\nIP-CIDR6, fd00::/8, DIRECT")
                    .font(.caption).foregroundStyle(.secondary)
                Text(hubText("按行匹配域名、关键词、CIDR 和规则集。用 DIRECT、PROXY 或 REJECT，FINAL 位于末尾。",
                             "Match domains, keywords, CIDRs and rule sets in order. Use DIRECT, PROXY or REJECT. FINAL goes last."))
                    .font(.footnote).foregroundStyle(.secondary)
                domainEditor(hubText("HTTPS 规则集来源", "HTTPS rule-set sources"), value: $form.ruleSources)
                    .privacySensitive()
                Text("feed=https://example.net/rules.json\nRULE-SET, feed, DIRECT")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(LilaCopy.localized("连接时从来源下载规则集（规则 JSON 或 classical/domain/ipcidr 文本与 YAML 载荷）。GEOIP 引用 CIDR 规则集，GEOSITE 引用域名规则集。GEOIP 的 cn 中国地址集已内置：未配置同名来源时用内置快照，离线可用。来源可看到本次请求的出口 IP。",
                             "Connect downloads these rule sets (rule JSON or classical/domain/ipcidr text and YAML payloads). GEOIP references CIDRs and GEOSITE references domains. The China GEOIP set “cn” is built in: without a configured source of the same name the bundled snapshot is used and works offline. The source can see the request’s egress IP."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var filterSection: some View {
        if canConnect, !tunnel.busy {
            Section(hubText("DNS 域名过滤", "DNS domain filtering")) {
                Toggle(hubText("启用自定义过滤", "Use custom filtering"), isOn: $filterEnabled)
                if filterEnabled {
                    domainEditor(hubText("白名单", "Allow list"), value: $allow)
                    domainEditor(hubText("黑名单", "Block list"), value: $deny)
                    Text(hubText("每行一个域名。规则匹配该域名及其子域名，白名单和关键服务优先。",
                                 "Use one domain per line. Entries match the domain and its subdomains. Allow-listed and critical services take priority."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var trafficSection: some View {
        if tunnel.state == .connected {
            Section(hubText("本次连接的隧道流量", "Tunnel traffic this session")) {
                if let bytes = tunnel.uploaded { LabeledContent(hubText("上传", "Upload"), value: formatted(bytes)) }
                if let bytes = tunnel.downloaded { LabeledContent(hubText("下载", "Download"), value: formatted(bytes)) }
                if let failures = tunnel.flowWriteFailures, failures > 0 {
                    LabeledContent(hubText("系统写回失败批次", "System write failures (batches)"), value: failures.formatted())
                }
                if let bytes = tunnel.residentMemory {
                    LabeledContent(hubText("扩展驻留内存", "Extension resident memory"), value: formatted(bytes))
                }
                if let routes = tunnel.routeTraffic {
                    LabeledContent(hubText("直连载荷 ↑ / ↓", "Direct payload ↑ / ↓"),
                                   value: formatted(routes.directUpload) + " / " + formatted(routes.directDownload))
                    LabeledContent(hubText("代理载荷 ↑ / ↓", "Proxy payload ↑ / ↓"),
                                   value: formatted(routes.proxyUpload) + " / " + formatted(routes.proxyDownload))
                    LabeledContent(hubText("已放行的规则命中", "Accepted rule matches"), value: routes.routeMatches.formatted())
                    if let dropped = routes.droppedPackets, dropped > 0 {
                        LabeledContent(hubText("隧道队列丢包", "Tunnel queue drops"), value: dropped.formatted())
                    }
                }
                if let since = tunnel.connectedAt {
                    LabeledContent(hubText("已连接", "Connected for")) {
                        Text(since, style: .timer).monospacedDigit()
                    }
                }
                if tunnel.trafficUnavailable {
                    Label(LilaCopy.localized("未收到本次流量读数，正在重试。", "No traffic sample received. Retrying."),
                          systemImage: "arrow.clockwise")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if tunnel.latestLiveSample != nil {
                    Chart(tunnel.samples) { point in
                        LineMark(x: .value("Time", point.date), y: .value("Bytes per second", point.uploadPerSecond))
                            .foregroundStyle(by: .value("Direction", hubText("上传", "Upload")))
                        LineMark(x: .value("Time", point.date), y: .value("Bytes per second", point.downloadPerSecond))
                            .foregroundStyle(by: .value("Direction", hubText("下载", "Download")))
                    }
                    .frame(minHeight: 150)
                    .accessibilityLabel(hubText("本次隧道流量速率图", "Tunnel traffic rates for this session"))
                }
            }
        }
    }

    @ViewBuilder private var measurementSection: some View {
        if tunnel.state == .connected {
            Section(hubText("真实代理路径", "Proxy outbound")) {
                Text(hubText("测量会通过所选代理请求 ipify.org。该服务可看到代理出口 IP。",
                             "The measurement uses the selected proxy to contact ipify.org, which can see the proxy egress IP."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("检测代理出口与耗时", "Measure proxy egress and latency")) {
                    Task { await tunnel.runProxyMeasurement() }
                }.disabled(tunnel.measuring)
                if tunnel.measuring { ProgressView() }
                if let result = tunnel.measurement, let address = result.address,
                   let milliseconds = result.milliseconds {
                    LabeledContent(hubText("代理出口 IP", "Proxy egress IP"), value: address).privacySensitive()
                    LabeledContent(hubText("HTTPS 耗时", "HTTPS latency"), value: hubMilliseconds(milliseconds))
                    if let at = tunnel.measurementAt {
                        LabeledContent(
                            tunnel.measurementIsStale
                                ? hubText("历史结果（最近成功）", "Historical result (last success)")
                                : hubText("最近成功", "Last success"),
                            value: at.formatted(date: .abbreviated, time: .standard))
                    }
                }
                if tunnel.hasMeasurementError {
                    Text(tunnel.measurementFailure ?? hubText(
                        "检测未取得结果。请确认已使用代理并间隔至少 15 秒重试。",
                        "No measurement was returned. Confirm a proxy is active and wait at least 15 seconds between checks."))
                        .font(.footnote).privacySensitive()
                }
            }
        }
    }

    private func dnsPicker(_ label: String, selection: Binding<HubTunnelDNSProvider>) -> some View {
        Picker(label, selection: selection) {
            ForEach(HubTunnelDNSProvider.allCases) { provider in Text(provider.rawValue).tag(provider) }
        }
    }

    private func domainEditor(_ label: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.subheadline)
            TextEditor(text: value).frame(minHeight: 76)
                .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel(label)
        }
    }

    static var providerIsEmbedded: Bool { NetworkHubTunnelController.providerIdentifier != nil }

    private var canConnect: Bool {
        switch tunnel.state {
        case .notConfigured, .disconnected, .failed: true
        case .unsupported, .connecting, .connected, .reasserting,
             .disconnecting, .unreadable, .unknown: false
        }
    }

    private func formatted(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .binary)
    }
}


struct HubTunnelNodePicker: View {
    let nodes: [HubNode]
    let multiple: Bool
    @Binding var selected: UUID?
    @Binding var candidates: Set<UUID>
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(nodes.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }) { node in
                    let chosen = multiple ? candidates.contains(node.id) : selected == node.id
                    Button {
                        if multiple {
                            if chosen { candidates.remove(node.id) }
                            else { candidates.insert(node.id) }
                        } else {
                            selected = node.id
                            dismiss()
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.displayName)
                                if let latency = HubNodePresentation.tcpSample(node) {
                                    Text(latency).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                    }
                    .accessibilityAddTraits(chosen ? [.isSelected] : [])
                    .disabled(multiple && !chosen && candidates.count >= 8)
                    .privacySensitive()
                }
            }
            .searchable(text: $query)
            .navigationTitle(multiple ? hubText("候选节点", "Candidate nodes") : hubText("选择节点", "Choose a node"))
            .toolbar {
                Button(hubText("完成", "Done")) { dismiss() }
            }
        }
    }
}


/// Local-only diagnostic timeline for tunnel lifecycle events,
/// written by the app; the packet tunnel extension carries a mirror
/// implementation (TunnelDiagnosticLog in PacketTunnelProvider.swift)
/// writing the same file, and the constants and field allow-list
/// must stay in sync (pinned by
/// tests/VPNBackgroundStabilityWiringTests.py).
///
/// The timeline exists so a background tunnel death can be
/// attributed from evidence — user intent, on-demand save outcomes,
/// start outcomes, probe categories — instead of guessed at. It is
/// stored only on device in the shared container, never transmitted,
/// and field keys are allow-listed so no address, domain,
/// configuration content, credential or subscription data can enter
/// it. When no container resolves the app side simply drops events;
/// the extension still keeps its own copy.
enum HubTunnelDiagnostics {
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

    private static let queue = DispatchQueue(label: "LilaShift.NetworkHub.diagnostics")

    static func newSessionCode() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    static func record(session: String?, event: String, fields: [String: String] = [:]) {
        let code = session ?? "-"
        queue.async {
            guard let directory = storeDirectory else { return }
            let url = directory.appendingPathComponent(fileName)
            let now = Date().timeIntervalSince1970
            let line = encodedLine(
                actor: "app", session: code, event: event, fields: fields,
                now: now, uptime: ProcessInfo.processInfo.systemUptime)
            let existing = (try? String(contentsOf: url, encoding: .utf8))?
                .split(separator: "\n", omittingEmptySubsequences: true).map(String.init) ?? []
            let trimmed = trimmedLines(existing: existing, appending: line, now: now)
            try? (trimmed.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// The stage of the newest extension-side start failure
    /// recorded for this session ("resolve", "settings" or
    /// "core"), or nil when the extension recorded none the app
    /// can see. The extension already classifies every start
    /// failure by stage in this same timeline; the failure copy
    /// reads it back instead of guessing from the outside.
    /// Best-effort: the extension writes asynchronously, so a
    /// just-failed start may not be visible yet — callers fall
    /// back to the generic copy on nil.
    static func latestStartFailureStage(session: String?) -> String? {
        guard let session, let directory = storeDirectory else { return nil }
        let url = directory.appendingPathComponent(fileName)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).reversed() {
            let line = String(line)
            guard line.contains("\"actor\":\"ext\""),
                  line.contains("\"session\":\"\(session)\""),
                  line.contains("\"event\":\"startFailed\""),
                  let stageRange = line.range(of: "\"stage\":\"") else { continue }
            let rest = line[stageRange.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { continue }
            return String(rest[..<end])
        }
        return nil
    }

    private static var storeDirectory: URL? {
        InstalledAppGroups.tunnelContainers.first
    }

    /// Pure trimming shared with the tests: drop expired lines, then
    /// the oldest lines until both caps hold.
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
}

/// Mirror of the extension's helper: configurations too large for
/// start options, and the last user-started configuration for
/// on-demand restarts, live in the shared App Group container.
///
/// Publishing writes a new generation file first and only then
/// atomically replaces the manifest pointer, so a failed write
/// leaves the previous usable configuration exactly as it was.
/// Rollback restores the previous pointer; commit removes stale
/// generation files. Every failure is thrown or returned, never
/// swallowed: the caller decides whether inline delivery can still
/// proceed and tells the user what will not work.
enum SharedTunnelConfiguration {
    struct Publication {
        let manifest: HubTunnelConfigurationManifest
        /// Pointer contents before this publication, for rollback.
        let previousPointer: Data?
        /// The container this publication actually landed in.
        let container: URL
    }

    /// Every candidate container, in resolution order. A group can
    /// resolve (the system returns a URL) yet refuse writes — the
    /// classic re-signed install, where the container belongs to a
    /// different app identity — so resolution alone never proved
    /// usability; publish tries each candidate until a full
    /// write + verify succeeds, and the extension scans the same
    /// list when reviving.
    private static var candidateContainers: [URL] {
        InstalledAppGroups.tunnelContainers
    }

    static var isContainerAvailable: Bool { !candidateContainers.isEmpty }

    /// Shared generation files may contain credentials. Require atomic
    /// publication with explicit data protection; the caller can still
    /// use inline delivery when the shared container is unavailable.
    private static func write(_ data: Data, to url: URL, allowLockedRestart: Bool = false) throws {
        if allowLockedRestart {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    /// Write `data` as a new generation and publish its manifest.
    /// Throws without touching the previous pointer when the
    /// container is unavailable or any write/verify step fails.
    static func publish(_ data: Data, allowLockedRestart: Bool = false) throws -> Publication {
        let candidates = candidateContainers
        guard !candidates.isEmpty else { throw HubError.storageFailure }
        guard (1...HubTunnelTransport.generatedByteLimit).contains(data.count) else {
            throw HubError.tooLarge
        }
        let manifest = HubTunnelConfigurationManifest(
            generation: UUID().uuidString, byteCount: data.count)
        guard let manifestData = manifest.encoded() else { throw HubError.storageFailure }
        var lastError: Error = HubError.storageFailure
        for containerURL in candidates {
            let fileURL = containerURL.appendingPathComponent(manifest.fileName)
            let pointerURL = containerURL.appendingPathComponent(
                HubTunnelConfigurationManifest.pointerFileName)
            let previousPointer = try? Data(contentsOf: pointerURL)
            do {
                try write(data, to: fileURL, allowLockedRestart: allowLockedRestart)
                // Read back and verify size before publishing the pointer:
                // the extension will reject a mismatch, so fail here
                // while the previous configuration is still intact.
                let written = try Data(contentsOf: fileURL)
                guard manifest.accepts(written), written == data else { throw HubError.storageFailure }
                try write(manifestData, to: pointerURL, allowLockedRestart: allowLockedRestart)
                return Publication(manifest: manifest, previousPointer: previousPointer,
                                   container: containerURL)
            } catch {
                lastError = error
                try? FileManager.default.removeItem(at: fileURL)
                continue
            }
        }
        throw lastError
    }

    /// Restore the pointer that preceded a failed start and remove
    /// the failed generation file. Returns whether every step
    /// landed: a rollback that itself fails leaves the container
    /// between two configurations, which must never stay silent
    /// (audit P2-15) — failures are logged here, and callers on
    /// an error-surfacing path append the unconfirmed-rollback
    /// note to what the user is told.
    @discardableResult
    static func rollback(_ publication: Publication?) -> Bool {
        guard let publication else { return true }
        let containerURL = publication.container
        let pointerURL = containerURL.appendingPathComponent(
            HubTunnelConfigurationManifest.pointerFileName)
        var landed = true
        if let previous = publication.previousPointer {
            do { try write(previous, to: pointerURL) }
            catch {
                landed = false
                LilaLog.io.error("tunnel rollback: restoring the previous configuration pointer failed: \(error.localizedDescription, privacy: .public)")
            }
        } else {
            do { try FileManager.default.removeItem(at: pointerURL) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain
                && error.code == NSFileNoSuchFileError {
                // No pointer existed before this publication and
                // none exists now: the pre-start state is reached.
            } catch {
                landed = false
                LilaLog.io.error("tunnel rollback: removing the configuration pointer failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        do {
            try FileManager.default.removeItem(
                at: containerURL.appendingPathComponent(publication.manifest.fileName))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain
            && error.code == NSFileNoSuchFileError {
            // The generation file never landed; nothing to remove.
        } catch {
            landed = false
            LilaLog.io.error("tunnel rollback: removing the failed generation file failed: \(error.localizedDescription, privacy: .public)")
        }
        return landed
    }

    /// After a successful start, remove generation files the current
    /// pointer does not name (including the legacy single file).
    static func commit(_ publication: Publication?) {
        let keep = publication?.manifest.fileName
        for containerURL in candidateContainers {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: containerURL, includingPropertiesForKeys: nil) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                let isGeneration = name.hasPrefix("lilashift-tunnel-configuration-")
                    && name.hasSuffix(".json")
                    && name != HubTunnelConfigurationManifest.pointerFileName
                // Only the container the publication landed in keeps
                // its current generation; generations anywhere else
                // are stale by definition.
                let isKept = publication != nil && containerURL == publication!.container && name == keep
                if (isGeneration && !isKept)
                    || name == HubTunnelConfigurationManifest.legacyFileName {
                    try? FileManager.default.removeItem(at: entry)
                }
            }
        }
    }

    /// Remove the pointer and every generation file. False when
    /// anything could not be removed, so the caller can warn that a
    /// system revive might still find a configuration.
    @discardableResult
    static func clear() -> Bool {
        var cleared = true
        for containerURL in candidateContainers {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: containerURL, includingPropertiesForKeys: nil) else { cleared = false; continue }
            for entry in entries where entry.lastPathComponent.hasPrefix("lilashift-tunnel-configuration") {
                do { try FileManager.default.removeItem(at: entry) }
                catch { cleared = false }
            }
        }
        return cleared
    }
}

/// The single VPN state reader for surfaces outside the network hub
/// (home screen, auto restore). It reads the same saved
/// NETunnelProviderManager configuration for our provider and
/// resolves through the same HubVPNState rules as the hub, instead
/// of NEVPNManager.shared(), which describes a different (personal
/// VPN) configuration and made the surfaces disagree.
@MainActor
enum HubVPNStateReader {
    static func current() async -> HubVPNState {
        guard let identifier = NetworkHubTunnelController.providerIdentifier else {
            return .unsupported
        }
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            let manager = HubVPNProfiles.proxies(managers, identifier: identifier).first
            return HubVPNState.resolve(
                extensionEmbedded: true,
                managerPresent: manager != nil,
                rawStatus: manager.map { Int($0.connection.status.rawValue) })
        } catch {
            return .unreadable
        }
    }

    static func currentText() async -> String {
        switch await current() {
        case .unsupported: hubText("此包不支持 VPN", "VPN unsupported in this package")
        case .notConfigured: hubText("未配置", "Not configured")
        case .disconnected: hubText("未连接", "Not connected")
        case .connecting: hubText("连接中", "Connecting")
        case .connected: hubText("已连接", "Connected")
        case .reasserting: hubText("恢复中", "Reconnecting")
        case .disconnecting: hubText("断开中", "Disconnecting")
        case .failed: hubText("连接失败", "Connection failed")
        case .unreadable: hubText("未读取到", "Unavailable")
        case .unknown: hubText("未知", "Unknown")
        }
    }
}
