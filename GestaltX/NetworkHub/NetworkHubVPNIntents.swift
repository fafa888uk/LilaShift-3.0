// SPDX-License-Identifier: GPL-3.0-only
// VPN App Intents (roadmap item 28, Shortcuts side): connect,
// disconnect and switch-node actions that drive the exact same
// pipeline as the Network Hub pages — NetworkHubTunnelController
// .start/.stop with the persisted session settings, the stored
// custom rules (or the bundled default rules), the stored DNS
// filter and the local node library. Nothing here re-implements
// connection logic, and every outcome is reported from the
// controller's real state/error after the call, never assumed.
//
// Widget note: this package has no WidgetKit extension target
// (targets are the app, the packet tunnel, the share extension
// and the two test bundles), so no home-screen widget is shipped
// by this change. A widget needs a new app-extension target — an
// Xcode project-structure change — and is recorded as not done
// rather than faked. These intents are the App Intents surface a
// future widget target would reuse.
import AppIntents
import Foundation
import NetworkHubCore

@MainActor
enum HubVPNIntentCore {
    /// Connect with the last used (persisted) session settings —
    /// the same selection the hub's quick-connect card uses.
    static func connect() async -> String {
        let tunnel = NetworkHubTunnelController()
        await tunnel.load()
        if tunnel.state == .connected {
            return LilaCopy.localized(
                "VPN 已经连接（\(currentNodeText(tunnel: tunnel, model: nil))）。",
                "The VPN is already connected (\(currentNodeText(tunnel: tunnel, model: nil))).")
        }
        if tunnel.state.isActiveOrTransitioning {
            return LilaCopy.localized(
                "VPN 正在连接或断开中（状态：\(tunnel.statusText)），未重复发起连接。",
                "The VPN is already connecting or disconnecting (state: \(tunnel.statusText)); no second attempt was started.")
        }
        let model = NetworkHubModel()
        do {
            try await model.loadLocalLibrary()
        } catch {
            return LilaCopy.localized(
                "连接未发起：节点资料库读取失败，请打开紫序网络中心检查资料库。",
                "Not connected: the node library could not be read. Open LilaShift's Network Hub to check the library.")
        }
        let settings = tunnel.settings
        guard selectionExists(settings, model: model) else {
            return LilaCopy.localized(
                "连接未发起：尚未选择可用节点（或自动优选候选不足）。请先在紫序 VPN 连接页选择节点。",
                "Not connected: no usable node is selected yet (or too few automatic candidates). Choose a node on LilaShift's VPN page first.")
        }
        return await start(settings: settings, model: model, tunnel: tunnel)
    }

    static func disconnect() async -> String {
        let tunnel = NetworkHubTunnelController()
        await tunnel.load()
        if tunnel.state == .unsupported {
            return LilaCopy.localized(
                "当前安装包不含隧道扩展，没有可断开的 VPN 连接。",
                "This package has no tunnel extension, so there is no VPN connection to disconnect.")
        }
        guard tunnel.state.isActiveOrTransitioning || tunnel.state == .connected else {
            return LilaCopy.localized(
                "VPN 当前未连接（状态：\(tunnel.statusText)），无需断开。",
                "The VPN is not connected (state: \(tunnel.statusText)); nothing to disconnect.")
        }
        tunnel.stop()
        // stop() is synchronous up to the preferences save; give the
        // system status a brief moment to settle so the report is
        // the observed state, not the hope.
        for _ in 0..<10 {
            if tunnel.state == .disconnected || tunnel.state == .notConfigured { break }
            try? await Task.sleep(for: .milliseconds(200))
            tunnel.updateStatus()
        }
        if let error = tunnel.error {
            return LilaCopy.localized("断开未完成：\(error)", "Disconnect did not finish: \(error)")
        }
        return LilaCopy.localized(
            "已发起断开，当前状态：\(tunnel.statusText)。",
            "Disconnect requested; current state: \(tunnel.statusText).")
    }

    /// Switch the connection to one library node, preserving every
    /// other session choice (HubTunnelSessionSettings.replacingNode),
    /// through the same start path the tunnel page's switch uses —
    /// the controller stops the running tunnel itself when needed.
    static func switchNode(to nodeID: UUID) async -> String {
        let model = NetworkHubModel()
        do {
            try await model.loadLocalLibrary()
        } catch {
            return LilaCopy.localized(
                "切换未执行：节点资料库读取失败，请打开紫序网络中心检查资料库。",
                "Not switched: the node library could not be read. Open LilaShift's Network Hub to check the library.")
        }
        guard let node = model.nodes.first(where: { $0.id == nodeID }) else {
            return LilaCopy.localized(
                "切换未执行：没有找到这个节点，它可能已被删除或所在订阅已停用。",
                "Not switched: that node was not found; it may have been deleted or its subscription disabled.")
        }
        let tunnel = NetworkHubTunnelController()
        await tunnel.load()
        if tunnel.state == .unsupported {
            return LilaCopy.localized(
                "当前安装包不含隧道扩展，无法切换节点连接。",
                "This package has no tunnel extension, so the node cannot be switched.")
        }
        let base = tunnel.activeSettings ?? tunnel.settings
        if base.mode == .direct {
            return LilaCopy.localized(
                "切换未执行：当前为全局直连模式，不使用节点。请先在紫序 VPN 连接页改为规则或全局代理模式。",
                "Not switched: global-direct mode uses no node. Switch to rules or global-proxy mode on LilaShift's VPN page first.")
        }
        return await start(settings: base.replacingNode(node.id), model: model, tunnel: tunnel)
    }

    // MARK: - Shared start (mirrors the hub quick-connect card)

    private static func selectionExists(_ settings: HubTunnelSessionSettings, model: NetworkHubModel) -> Bool {
        if settings.mode == .direct { return true }
        if settings.automatic {
            return model.nodes.filter { settings.candidateIDs.contains($0.id) }.count >= 2
        }
        return settings.nodeID != nil && model.nodes.contains { $0.id == settings.nodeID }
    }

    private static func start(
        settings input: HubTunnelSessionSettings, model: NetworkHubModel,
        tunnel: NetworkHubTunnelController
    ) async -> String {
        var settings = input
        let defaults = UserDefaults.standard
        let filter = HubDNSFilter(
            enabled: defaults.bool(forKey: NetworkHubLocalSettings.dnsFilterEnabled),
            allowedDomains: defaults.string(forKey: NetworkHubLocalSettings.dnsFilterAllow) ?? "",
            blockedDomains: defaults.string(forKey: NetworkHubLocalSettings.dnsFilterDeny) ?? "")
        let candidates = settings.automatic
            ? model.nodes.filter { settings.candidateIDs.contains($0.id) } : []
        if settings.automatic { settings.candidateIDs = candidates.map(\.id) }
        let node = model.nodes.first { $0.id == settings.nodeID }
        let storedRules = defaults.string(forKey: NetworkHubLocalSettings.rules) ?? ""
        let rules = storedRules.isEmpty ? HubDefaultRules.rulesText : storedRules
        await tunnel.start(settings: settings, node: node, automaticNodes: candidates,
                           rules: rules, filter: filter,
                           presetFreeSubscriptionNodeIDs: model.library.presetFreeSubscriptionNodeIDs)
        if let error = tunnel.error {
            return LilaCopy.localized("连接未建立：\(error)", "Connection not established: \(error)")
        }
        if tunnel.state == .connected {
            return LilaCopy.localized(
                "VPN 已连接（\(currentNodeText(tunnel: tunnel, model: model))）。",
                "VPN connected (\(currentNodeText(tunnel: tunnel, model: model))).")
        }
        return LilaCopy.localized(
            "连接已发起，当前状态：\(tunnel.statusText)。最终结果以系统 VPN 状态为准。",
            "Connection started; current state: \(tunnel.statusText). The system VPN state is the final word.")
    }

    private static func currentNodeText(tunnel: NetworkHubTunnelController, model: NetworkHubModel?) -> String {
        let settings = tunnel.activeSettings ?? tunnel.settings
        if settings.mode == .direct {
            return hubText("全局直连（不使用节点）", "Global direct (no node)")
        }
        if settings.automatic {
            return hubText("自动优选", "Automatic selection")
        }
        if let nodeID = settings.nodeID,
           let node = model?.nodes.first(where: { $0.id == nodeID }) {
            return node.displayName
        }
        return hubText("未选择节点", "No node selected")
    }
}

// MARK: - Node entity for the switch action

struct HubNodeEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "VPN Node"
    static let defaultQuery = HubNodeEntityQuery()

    var id: UUID
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

/// Named distinctly from NetworkHubCore's HubNodeQuery (the node
/// list projection query): a same-named type in the app module
/// would shadow the core one for every app-target file.
struct HubNodeEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [HubNodeEntity] {
        let wanted = Set(identifiers)
        return try await Self.libraryNodes()
            .filter { wanted.contains($0.id) }
            .map { HubNodeEntity(id: $0.id, name: $0.displayName) }
    }

    func suggestedEntities() async throws -> [HubNodeEntity] {
        try await Self.libraryNodes().map { HubNodeEntity(id: $0.id, name: $0.displayName) }
    }

    @MainActor
    fileprivate static func libraryNodes() async throws -> [HubNode] {
        let model = NetworkHubModel()
        try await model.loadLocalLibrary()
        return model.nodes
    }
}

// MARK: - Intents

struct ConnectVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect VPN"
    static let description = IntentDescription(
        "Connect LilaShift's built-in VPN with the last used node and settings, through the same tunnel pipeline as the Network Hub pages.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await HubVPNIntentCore.connect()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct DisconnectVPNIntent: AppIntent {
    static let title: LocalizedStringResource = "Disconnect VPN"
    static let description = IntentDescription(
        "Disconnect LilaShift's built-in VPN. Reports the observed system state afterwards, not just the request.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await HubVPNIntentCore.disconnect()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct SwitchVPNNodeIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch VPN Node"
    static let description = IntentDescription(
        "Switch LilaShift's VPN connection to another node from the library, keeping mode, DNS and rules. In global-direct mode it refuses and says why.")
    static let openAppWhenRun = false

    @Parameter(title: "Node")
    var node: HubNodeEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Switch VPN to \(\.$node)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await HubVPNIntentCore.switchNode(to: node.id)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
