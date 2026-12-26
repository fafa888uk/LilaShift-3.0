// SPDX-License-Identifier: GPL-3.0-only
import NetworkExtension
import NetworkHubCore
import SwiftUI
import UIKit

@MainActor
struct NetworkHubView: View {
    @Environment(\.wifiDestination) private var wifiDestination
    @Environment(\.doctorSection) private var doctorSection
    let model: NetworkHubModel
    var isSelected = true
    var showsCatalog = false
    let tunnel: NetworkHubTunnelController

    init(model: NetworkHubModel, isSelected: Bool = true, showsCatalog: Bool = false,
         tunnel: NetworkHubTunnelController) {
        self.model = model
        self.isSelected = isSelected
        self.showsCatalog = showsCatalog
        self.tunnel = tunnel
    }

    init(model: NetworkHubModel, isSelected: Bool = true, showsCatalog: Bool = false) {
        self.init(model: model, isSelected: isSelected, showsCatalog: showsCatalog,
                  tunnel: NetworkHubTunnelController())
    }
    @Environment(\.scenePhase) private var scenePhase
    /// The same persisted rule/filter storage the tunnel page's
    /// connect action reads (shared UserDefaults keys), so the
    /// first-screen quick switch starts from the identical inputs.
    @AppStorage(NetworkHubLocalSettings.rules) private var quickRules = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterEnabled) private var quickFilterEnabled = false
    @AppStorage(NetworkHubLocalSettings.dnsFilterAllow) private var quickFilterAllow = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterDeny) private var quickFilterDeny = ""
    @State private var showsImport = false
    @State private var showsSharedPreview = false
    @State private var confirmsSharedDiscard = false
    @State private var hasLoadedTunnel = false

    var body: some View {
        let overview = model.overview
        List {
            Section {
                overviewCard(overview)
                    .listRowBackground(LilaColors.secondarySurface)
                    .accessibilityIdentifier("network-overview")
            }
            if NetworkHubTunnelView.providerIsEmbedded {
                Section {
                    tunnelQuickCard
                        .listRowBackground(LilaColors.secondarySurface)
                        .accessibilityIdentifier("network-tunnel-quick")
                    NavigationLink(value: NetworkHubPage.tunnel) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(hubText("VPN 连接", "VPN connection"), systemImage: "lock.shield")
                            Text(hubText("导入订阅，一键连接，随时切换", "Import a subscription, connect in one tap, switch anytime"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                // Degraded packages ship without the packet-tunnel
                // extension. Say so in place instead of silently hiding
                // the VPN entry, and state the signing requirement.
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(hubText("VPN 连接（此包未包含隧道扩展）", "VPN connection (no tunnel extension in this package)"),
                              systemImage: "lock.shield")
                        Text(hubText("导入订阅，一键连接，随时切换", "Import a subscription, connect in one tap, switch anytime"))
                            .font(.footnote)
                    }
                    .foregroundStyle(.secondary)
                    Text(hubText("当前安装包不含 LilaShiftPacketTunnel 隧道扩展，节点与订阅可以导入和管理，但无法在本机建立 VPN 连接。需要使用带隧道扩展的完整包，并用带 packet-tunnel-provider（Network Extension）权限的证书与描述文件签名；免费 Apple ID（Personal Team）没有该权限，无法启动内置 VPN。",
                                 "This package does not contain the LilaShiftPacketTunnel extension. Nodes and subscriptions can be imported and managed, but no VPN connection can start on this device. Use the complete package with the tunnel extension, signed with a certificate and profiles that grant packet-tunnel-provider (Network Extension). A free Apple ID (Personal Team) has no such entitlement and cannot start the built-in VPN."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section(hubText("资料库", "Library")) {
                if model.sharedConfiguration != nil || model.sharedRoutedConfiguration != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        // Tapping the card opens a preview; importing and
                        // discarding stay on their own buttons, and discard
                        // asks first — a stray tap must not lose the file.
                        Button { showsSharedPreview = true } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(hubText("共享配置待导入", "Shared configuration waiting"), systemImage: "square.and.arrow.down")
                                Text(hubText("点按查看详情", "Tap to preview"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        HStack {
                            Button(hubText("导入配置", "Import configuration")) { model.acceptSharedConfiguration() }
                            Spacer()
                            Button(hubText("丢弃", "Discard"), role: .destructive) { confirmsSharedDiscard = true }
                        }.buttonStyle(.borderless)
                    }
                    .disabled(model.busy || !model.loaded)
                    .confirmationDialog(hubText("丢弃这份共享配置？", "Discard this shared configuration?"),
                                        isPresented: $confirmsSharedDiscard, titleVisibility: .visible) {
                        Button(hubText("丢弃", "Discard"), role: .destructive) { model.discardSharedConfiguration() }
                        Button(hubText("取消", "Cancel"), role: .cancel) {}
                    } message: {
                        Text(hubText("丢弃后无法恢复，需要回到原软件重新分享一次。", "It cannot be recovered; share it again from the original app."))
                    }
                }
                NavigationLink(value: NetworkHubPage.subscriptions) {
                    label(hubText("我的订阅", "Subscriptions"), icon: "tray.full", count: overview?.subscriptions)
                }
                .accessibilityIdentifier("network-route-subscriptions")
                NavigationLink(value: NetworkHubPage.nodes) {
                    label(hubText("节点", "Nodes", localizationKey: "Network Nodes Label"), icon: "point.3.connected.trianglepath.dotted", count: overview?.enabledNodes)
                }
                .disabled(!model.loaded)
                .accessibilityIdentifier("network-route-nodes")
                Button { showsImport = true } label: {
                    Label(hubText("导入节点或订阅", "Import nodes or subscription"), systemImage: "plus.circle")
                }
                .disabled(model.busy || !model.loaded)
            }
            if let doctorSection { doctorSection() }
            Section(hubText("检测与数据", "Diagnostics and data")) {
                if let wifiDestination {
                    NavigationLink { wifiDestination() } label: { Label(AL("wifi.title"), systemImage: "qrcode") }
                }
                NavigationLink(value: NetworkHubPage.bandwidth) {
                    Label(hubText("HTTPS 带宽测试", "HTTPS bandwidth"), systemImage: "gauge.with.dots.needle.50percent")
                }
                ForEach(NetworkHubPage.diagnosticPages) { page in
                    NavigationLink(value: page) { Label(page.title, systemImage: page.symbol) }
                        .accessibilityIdentifier("network-route-" + page.rawValue)
                }
            }
            if showsCatalog {
                Section {
                    NavigationLink(value: NetworkHubPage.tools) {
                        Label(AL("Network Tools Catalog"), systemImage: "square.grid.2x2")
                    }
                }
            }
        }
        .lilaContentWidth()
        .lilaRefreshRateHint()
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("网络中心", "Network Hub"))
        .accessibilityIdentifier("network-hub")
        .sheet(isPresented: $showsImport) { NetworkHubImportView(model: model) }
        .sheet(isPresented: $showsSharedPreview) {
            NavigationStack {
                List {
                    if let routed = model.sharedRoutedConfiguration {
                        LabeledContent(hubText("文件名", "File name"), value: routed.name)
                        LabeledContent(hubText("大小", "Size"),
                                       value: ByteCountFormatter.string(fromByteCount: Int64(routed.byteCount), countStyle: .file))
                        LabeledContent(hubText("接收时间", "Received"),
                                       value: routed.created.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        Text(hubText("这份共享配置经过密封保存，正文会在导入时才读取，无法提前预览。确认无误可直接导入；不想要了，用卡片上的「丢弃」（会先二次确认）。",
                                     "This shared configuration is stored sealed; its content is only read during import and cannot be previewed. Import it if it looks right, or use Discard on the card (it asks for confirmation first)."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Button(hubText("导入配置", "Import configuration")) {
                            showsSharedPreview = false
                            model.acceptSharedConfiguration()
                        }
                        .disabled(model.busy || !model.loaded)
                    }
                }
                .navigationTitle(hubText("共享配置待导入", "Shared configuration waiting"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(hubText("关闭", "Close")) { showsSharedPreview = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: isSelected) {
            guard isSelected else { return }
            if model.loaded {
                model.runDueRefresh()
            } else {
                model.open()
            }
            if hasLoadedTunnel {
                await tunnel.refreshFromSystem()
            } else {
                await tunnel.load()
                if !Task.isCancelled { hasLoadedTunnel = true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            tunnel.updateStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && isSelected {
                model.findSharedConfiguration()
                model.runDueRefresh()
                Task { await tunnel.refreshFromSystem() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SharedNetworkInbox.notification)) { _ in
            model.findSharedConfiguration()
        }
        .refreshable { await model.refreshAndWait() }
        .modifier(HubFeedback(model: model))
    }

    private func overviewCard(_ overview: HubLibraryOverview?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(LilaCopy.localized("网络概览", "Network overview"), systemImage: "network")
                .font(.headline)
            HubFact(hubText("当前网络", "Network path"), model.path)
            if NetworkHubTunnelView.providerIsEmbedded {
                HubFact(hubText("系统 VPN", "System VPN"), vpnStatus)
                HubFact(hubText("自动重连", "Auto-reconnect"),
                        tunnel.autoReconnectEnabled
                            ? hubText("已开启", "On") : hubText("未开启", "Off"))
                if tunnel.state == .connected, let date = tunnel.connectedAt {
                    HubFact(LilaCopy.localized("连接时间", "Connected since"),
                            date.formatted(date: .abbreviated, time: .shortened))
                }
            } else {
                Text(hubText("基础兼容模式", "Basic compatibility mode"))
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
            }
            if let measuredFamilies = model.measuredFamilies {
                // The address itself is only shown in the IP details screen.
                HubFact(hubText("已测出口 IP", "Measured egress IP"), measuredFamilies)
            }
            Divider()
            if let overview {
                HubFact(LilaCopy.localized("可刷新订阅", "Refreshable subscriptions"),
                        overview.enabledSources.formatted())
                if let summary = model.refreshSummary, summary.total > 0 {
                    HubFact(summary.title, summary.finishedAt.formatted(date: .abbreviated, time: .shortened))
                    if summary.outcome != .success || summary.skippedEntries > 0 {
                        Text(summary.details).font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                } else if let last = overview.lastSuccessfulRefresh {
                    HubFact(hubText("上次成功更新", "Last successful refresh"),
                            last.formatted(date: .abbreviated, time: .shortened))
                }
                let failures = model.failedSubscriptionIDs.count
                if failures > 0 {
                    Label(LilaCopy.localized("可在“我的订阅”重试", "Retry in Subscriptions") + " · \(failures)",
                          systemImage: "exclamationmark.circle")
                        .font(.footnote.bold())
                }
            } else {
                HubLibraryLoading(model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    /// First-screen tunnel card: status, current node and the
    /// connect/disconnect switch live here instead of only behind
    /// the tunnel page. Both buttons call the existing tunnel
    /// controller (`stop()` / `start(settings:…)`); the start inputs
    /// mirror NetworkHubTunnelView.startConnection exactly — the
    /// controller's persisted settings, the same shared rule/filter
    /// storage and the same default-rules fallback — so the quick
    /// switch cannot diverge from the tunnel page's connect action.
    @ViewBuilder private var tunnelQuickCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(hubText("VPN 连接", "VPN connection"), systemImage: "lock.shield")
                .font(.headline)
            HubFact(hubText("连接状态", "Connection status"), vpnStatus)
            HubFact(hubText("当前节点", "Current node"), quickCurrentNodeText)
                .privacySensitive()
            if tunnel.state.isActiveOrTransitioning {
                Button(hubText("断开 VPN", "Disconnect VPN"), systemImage: "stop.circle", role: .destructive) {
                    tunnel.stop()
                }
                .disabled(tunnel.state == .disconnecting || tunnel.busy)
            } else if quickCanConnect {
                Button(hubText("连接 VPN", "Connect VPN"), systemImage: "power") {
                    startQuickConnection()
                }
                .disabled(tunnel.busy || !model.loaded || !quickSelectionExists)
                if !quickSelectionExists {
                    Text(hubText("尚未选择可用节点，请先在 VPN 连接页选择节点后再连接。",
                                 "No usable node is selected yet. Choose a node on the VPN connection page first."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
            if let error = tunnel.error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            if let warning = tunnel.saveWarning {
                Text(warning).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    /// The states the tunnel page itself offers Connect in.
    private var quickCanConnect: Bool {
        switch tunnel.state {
        case .notConfigured, .disconnected, .failed: true
        default: false
        }
    }

    private var quickSettings: HubTunnelSessionSettings {
        tunnel.activeSettings ?? tunnel.settings
    }

    private var quickCurrentNodeText: String {
        let settings = quickSettings
        if settings.mode == .direct {
            return hubText("全局直连（不使用节点）", "Global direct (no node)")
        }
        if settings.automatic {
            return hubText("自动优选", "Automatic selection")
                + " · \(settings.candidateIDs.count) / 8"
        }
        if let nodeID = settings.nodeID,
           let node = model.nodes.first(where: { $0.id == nodeID }) {
            return node.displayName
        }
        return hubText("未选择节点", "No node selected")
    }

    private var quickSelectionExists: Bool {
        let settings = tunnel.settings
        if settings.mode == .direct { return true }
        if settings.automatic {
            return model.nodes.filter { settings.candidateIDs.contains($0.id) }.count >= 2
        }
        return settings.nodeID != nil
            && model.nodes.contains { $0.id == settings.nodeID }
    }

    private func startQuickConnection() {
        var settings = tunnel.settings
        let filter = HubDNSFilter(enabled: quickFilterEnabled,
                                  allowedDomains: quickFilterAllow,
                                  blockedDomains: quickFilterDeny)
        let candidates = settings.automatic
            ? model.nodes.filter { settings.candidateIDs.contains($0.id) } : []
        if settings.automatic { settings.candidateIDs = candidates.map(\.id) }
        let node = model.nodes.first { $0.id == settings.nodeID }
        let effectiveRules = quickRules.isEmpty ? HubDefaultRules.rulesText : quickRules
        Task {
            await tunnel.start(settings: settings, node: node, automaticNodes: candidates,
                               rules: effectiveRules, filter: filter,
                               presetFreeSubscriptionNodeIDs: model.library.presetFreeSubscriptionNodeIDs)
        }
    }

    private var vpnStatus: String {
        if !hasLoadedTunnel && tunnel.state == .unreadable {
            return LilaCopy.localized("读取中", "Loading")
        }
        return tunnel.statusText
    }

    private func label(_ title: String, icon: String, count: Int?) -> some View {
        LabeledContent {
            if let count { Text(count, format: .number).foregroundStyle(LilaColors.muted) }
        } label: {
            Label(title, systemImage: icon)
        }
        .frame(minHeight: 44)
    }
}

/// Let long localized values and accessibility text wrap onto their own line.
struct HubFact: View {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(name).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                Text(value).foregroundStyle(LilaColors.muted).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                Text(value).foregroundStyle(LilaColors.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct HubLibraryLoading: View {
    let model: NetworkHubModel

    var body: some View {
        if model.busy {
            ProgressView(hubText("读取本地资料", "Loading local data"))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(LilaCopy.localized("尚未读取网络资料", "Network library not loaded")).font(.subheadline)
                Button(LilaCopy.localized("重新读取", "Try loading again"), systemImage: "arrow.clockwise") {
                    model.open()
                }
                .frame(minHeight: 44)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("network-library-retry")
            }
        }
    }
}

enum NetworkHubPage: String, Identifiable, Hashable, Codable {
    case subscriptions, nodes, services, ip, dns, events, backup, tunnel, bandwidth, tools

    static let diagnosticPages: [Self] = [.services, .ip, .dns, .events, .backup]
    var id: Self { self }

    var title: String {
        switch self {
        case .subscriptions: hubText("我的订阅", "Subscriptions")
        case .nodes: hubText("节点", "Nodes", localizationKey: "Network Nodes Label")
        case .services: hubText("AI 与服务检测", "AI and service checks")
        case .ip: hubText("公网 IP 与网络", "Public IP and network")
        case .dns: hubText("DNS 解析检测", "DNS resolver checks")
        case .events: hubText("网络日志", "Network activity")
        case .backup: hubText("备份与隐私", "Backup and privacy")
        case .tunnel: hubText("VPN 连接", "VPN connection")
        case .bandwidth: hubText("HTTPS 带宽测试", "HTTPS bandwidth")
        case .tools: AL("Network Tools Catalog")
        }
    }

    var symbol: String {
        switch self {
        case .subscriptions: "tray.full"
        case .nodes: "point.3.connected.trianglepath.dotted"
        case .services: "waveform.path.ecg"
        case .ip: "globe"
        case .dns: "server.rack"
        case .events: "list.bullet.rectangle"
        case .backup: "lock.shield"
        case .tunnel: "lock.shield"
        case .bandwidth: "gauge.with.dots.needle.50percent"
        case .tools: "square.grid.2x2"
        }
    }
}

struct HubFeedback: ViewModifier {
    let model: NetworkHubModel

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let activity = model.activity {
                    HStack {
                        ProgressView()
                        VStack(alignment: .leading) {
                            Text(activity).font(.subheadline)
                                .accessibilityIdentifier("network-active-operation")
                            if let progress = model.progress { Text(progress).font(.caption.monospacedDigit()) }
                        }
                        Spacer()
                        if model.canCancelOperation {
                            Button(hubText("取消", "Cancel")) { model.cancel() }
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityIdentifier("network-cancel-operation")
                        }
                    }
                    .padding(12)
                    .background(LilaColors.secondarySurface)
                } else if let error = model.error {
                    HStack(alignment: .top) {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .accessibilityIdentifier("network-hub-error")
                        Spacer()
                        Button(hubText("关闭", "Dismiss"), systemImage: "xmark") { model.error = nil }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .padding(12)
                    .background(LilaColors.secondarySurface)
                } else if let notice = model.notice {
                    HStack {
                        Text(notice).font(.footnote)
                        Spacer()
                        Button(hubText("关闭", "Dismiss"), systemImage: "xmark") { model.notice = nil }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .padding(12)
                    .background(LilaColors.secondarySurface)
                }
            }

    }
}

struct HubExportSheet: ViewModifier {
    let model: NetworkHubModel

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { model.protectedExport != nil }, set: { if !$0 { model.cleanExport() } }
        ), onDismiss: {
            model.cleanExport()
            model.backupKey = nil
        }) {
            if let export = model.protectedExport {
                if let url = export.shareableURL {
                    shareSheet(url: url)
                } else {
                    HubConfigurationFilePicker(file: export.fileURL)
                }
            }
        }
    }

    private func shareSheet(url: URL) -> some View {
        NavigationStack {
            List {
                if let key = model.backupKey, url.pathExtension == "lilanetbackup" {
                    Section(hubText("恢复密钥", "Recovery key")) {
                        Text(key).font(.callout.monospaced()).textSelection(.enabled)
                            .privacySensitive()
                        Text(hubText("请将密钥与备份文件分开保存。", "Store the recovery key separately from the backup file."))
                            .font(.footnote)
                    }
                } else {
                    Text(LilaCopy.localized("诊断文件只包含时间、事件类型和数量。",
                                            "Diagnostics include only timestamps, event types and counts."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                ShareLink(item: url) { Label(hubText("保存或分享文件", "Save or share file"), systemImage: "square.and.arrow.up") }
            }
            .scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
            .navigationTitle(hubText("导出", "Export"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(hubText("完成", "Done")) { model.cleanExport() }
                }
            }
        }
    }
}

private struct HubConfigurationFilePicker: UIViewControllerRepresentable {
    let file: URL
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let dismiss: DismissAction
        init(_ dismiss: DismissAction) { self.dismiss = dismiss }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { dismiss() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { dismiss() }
    }
}
