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
    @State private var showsImport = false
    @State private var showsSharedPreview = false
    @State private var confirmsSharedDiscard = false
    @State private var hasLoadedTunnel = false
    @ObservedObject private var otaCenter = OTAUpdateCenter.shared
    @State private var choosingNodes = false
    @State private var confirmEndLoopback = false
    @State private var endingLoopback = false

    var body: some View {
        let overview = model.overview
        List {
            if NetworkHubTunnelView.providerIsEmbedded {
                Section {
                    orbit
                        .listRowBackground(Color.clear)
                    NavigationLink(value: NetworkHubPage.tunnel) {
                        Label(hubText("VPN 连接", "VPN connection"), systemImage: "lock.shield")
                            .font(.subheadline.bold()).foregroundStyle(LilaColors.selectedInk)
                    }
                    .accessibilityIdentifier("network-vpn-controls")
                    if let error = tunnel.error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                // Degraded packages ship without the packet-tunnel
                // extension. Say so in place instead of silently hiding
                // the VPN entry, and state the signing requirement.
                Section {
                    Label(hubText("节点与订阅", "Nodes and subscriptions"), systemImage: "network")
                        .accessibilityIdentifier("network-no-tunnel")
                    Text(hubText("此包未包含隧道扩展，可导入和管理节点配置。", "Import and manage configurations here. This build has no local VPN tunnel."))
                        .font(.subheadline)
                    Text(hubText("如需连接，请使用完整包及具备 packet-tunnel-provider 权限的证书和描述文件。免费 Apple ID（Personal Team）没有该权限。",
                                 "To connect, use the full package and signing material with the packet-tunnel-provider entitlement. A free Personal Team does not have it."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                overviewCard(overview)
                    .listRowBackground(LilaColors.secondarySurface)
                    .accessibilityIdentifier("network-overview")
                if NetworkHubTunnelView.providerIsEmbedded && tunnel.state != .connected &&
                    (tunnel.state.isActiveOrTransitioning || tunnel.autoReconnectEnabled) {
                    Button(hubText("断开 VPN", "Disconnect VPN"), systemImage: "stop.circle", role: .destructive) {
                        tunnel.stop()
                    }.disabled(tunnel.state == .disconnecting || tunnel.stopping)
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
                if model.sharingUnavailable {
                    Label(LilaCopy.localized("分享收件箱暂不可用。请核对主程序和分享扩展的共享组，下拉重试。仍可直接导入文件。",
                                             "Share inbox unavailable. Check the app and share extension groups and pull to retry. Direct file import still works."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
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
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .navigationTitle(hubText("网络中心", "Network Hub"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("network-hub")
        .sheet(isPresented: $showsImport) { NetworkHubImportView(model: model) }
        .sheet(isPresented: $choosingNodes) {
            HubTunnelNodePicker(nodes: model.nodes, multiple: tunnel.settings.automatic,
                selected: Binding(get: { tunnel.settings.nodeID }, set: { id in
                    guard let id, !tunnel.busy, !tunnel.state.isActiveOrTransitioning else { return }
                    tunnel.remember(tunnel.settings.replacingNode(id))
                }), candidates: Binding(get: { Set(tunnel.settings.candidateIDs) }, set: { ids in
                    guard !tunnel.busy, !tunnel.state.isActiveOrTransitioning else { return }
                    var next = tunnel.settings
                    next.candidateIDs = ids.sorted { $0.uuidString < $1.uuidString }
                    tunnel.remember(next)
                }))
        }
        .confirmationDialog(hubText("断开紫序内置回环？", "Disconnect built-in loopback?"),
                            isPresented: $confirmEndLoopback, titleVisibility: .visible) {
            Button(hubText("断开回环", "Disconnect loopback"), role: .destructive) { endLoopback() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(hubText("这会中断使用本机通道的操作。结束定位与配对后再断开。", "This interrupts local services. Finish location and pairing first."))
        }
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
        .task(id: isSelected && scenePhase == .active && tunnel.state == .connected) {
            guard isSelected, scenePhase == .active else { return }
            await tunnel.pollVisibleTraffic()
        }
        .refreshable {
            if NetworkHubTunnelView.providerIsEmbedded {
                await tunnel.refreshFromSystem()
            }
            if !Task.isCancelled { await model.refreshAndWait() }
        }
        .modifier(HubFeedback(model: model))
    }

    private func overviewCard(_ overview: HubLibraryOverview?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                BrandMark(size: 36)
                Text(LilaCopy.localized("紫序网络", "LilaShift Network")).font(.headline)
                Spacer(minLength: 0)
                if NetworkHubTunnelView.providerIsEmbedded {
                    Text(vpnStatus)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(tunnel.state == .connected ? LilaColors.brand : LilaColors.muted)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel(hubText("系统 VPN", "System VPN") + " · " + vpnStatus)
                }
            }
            if NetworkHubTunnelView.providerIsEmbedded && tunnel.state == .connected {
                HubLiveReadings(tunnel: tunnel)
                    .accessibilityIdentifier("network-live-traffic")
            }
            HubFact(hubText("当前网络", "Network path"), model.path)
            if NetworkHubTunnelView.providerIsEmbedded {
                HubFact(hubText("自动重连", "Auto-reconnect"), tunnel.autoReconnectText)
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
                HubFact(hubText("上次测得的出口 IP", "Last measured egress IP"), measuredFamilies)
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

    private var orbitAction: HubOrbitAction {
        HubOrbitAction.resolve(tunnel.state,
            blocked: !isSelected || scenePhase != .active || endingLoopback || tunnel.busy ||
                tunnel.stopping || tunnel.enablingAutoReconnect,
            networkEnabled: otaCenter.remoteFeatureEnabled(OTAFeatureFlagKey.networkHub),
            ready: model.loaded && !model.busy, localActive: tunnel.localTunnelActive,
            settings: tunnel.settings, nodes: model.nodes.map(\.id))
    }

    private func controlTitle(_ action: HubOrbitAction) -> String {
        switch action {
        case .connect: return hubText("轻点星标连接", "Tap the star to connect")
        case .disconnect: return hubText("轻点星标断开", "Tap the star to disconnect")
        case .refresh: return hubText("轻点重新读取系统 VPN", "Tap to refresh system VPN")
        case .importNodes: return hubText("导入节点或订阅", "Import nodes or subscriptions")
        case .chooseNodes: return hubText("选择节点", "Choose nodes")
        case .closeLoopback: return hubText("内置回环使用中 · 轻点管理", "Loopback active · Tap to manage")
        case .wait: return hubText("正在更新…", "Updating…")
        case .unavailable: return hubText("当前连接功能不可用", "Connection unavailable")
        }
    }

    private var orbit: some View {
        let action = orbitAction
        return VStack(spacing: 8) {
            Button { perform(action) } label: {
                LilaVPNOrbit(connected: tunnel.state == .connected, pending: action == .wait,
                    symbol: action == .disconnect ? "stop.fill" : (action == .connect ? "power" : "chevron.right"))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(action == .wait || action == .unavailable)
            .accessibilityLabel(controlTitle(action))
            .accessibilityValue(vpnStatus)
            .accessibilityIdentifier("network-vpn-power")
            Text(vpnStatus).font(.title2.bold()).foregroundStyle(LilaColors.ink)
            Text(controlTitle(action)).font(.subheadline.bold()).foregroundStyle(LilaColors.selectedInk)
            if action == .connect, tunnel.settings.mode == .direct {
                Text(hubText("全局直连 · 不经代理节点", "Direct mode · no proxy node")).font(.footnote)
            } else if action == .connect || action == .disconnect {
                if let node = model.nodes.first(where: { $0.id == (tunnel.activeSettings ?? tunnel.settings).nodeID }),
                   !(tunnel.activeSettings ?? tunnel.settings).automatic {
                    Text(node.displayName).lineLimit(2).font(.footnote).foregroundStyle(.secondary).privacySensitive()
                }
            } else if action != .closeLoopback {
                Text(vpnHint).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, 8)
    }

    private func perform(_ command: HubOrbitAction) {
        guard command == orbitAction else { return }
        switch command {
        case .connect:
            let defaults = UserDefaults.standard
            tunnel.launchLibrary(tunnel.settings, model: model,
                rules: defaults.string(forKey: NetworkHubLocalSettings.rules) ?? "",
                filter: HubDNSFilter(enabled: defaults.bool(forKey: NetworkHubLocalSettings.dnsFilterEnabled),
                    allowedDomains: defaults.string(forKey: NetworkHubLocalSettings.dnsFilterAllow) ?? "",
                    blockedDomains: defaults.string(forKey: NetworkHubLocalSettings.dnsFilterDeny) ?? ""),
                allowLockedRestart: defaults.bool(forKey: NetworkHubLocalSettings.allowLockedRestart))
        case .disconnect: tunnel.stop()
        case .refresh: Task { await tunnel.refreshFromSystem() }
        case .importNodes: showsImport = true
        case .chooseNodes: choosingNodes = true
        case .closeLoopback: confirmEndLoopback = true
        case .wait, .unavailable: break
        }
    }

    private func endLoopback() {
        guard orbitAction == .closeLoopback else { return }
        endingLoopback = true
        Task {
            defer { endingLoopback = false }
            do {
                try await DVTLocationViewModel.BuiltInLoopback.disconnect()
                tunnel.error = nil
            } catch { tunnel.error = DVTLocationViewModel.BuiltInLoopback.describe(error) }
            await tunnel.refreshFromSystem()
        }
    }

    private var vpnHint: String {
        switch tunnel.state {
        case .unreadable, .unknown:
            return hasLoadedTunnel
                ? LilaCopy.localized("点按重查系统 VPN，确认安装包的签名权限。", "Tap to recheck VPN status and verify app entitlements.")
                : LilaCopy.localized("正在读取系统 VPN 设置…", "Reading system VPN settings…")
        case .reasserting:
            return LilaCopy.localized("正在等待网络恢复或验证出口。", "Waiting for a network or verifying the route.")
        case .connecting: return LilaCopy.localized("正在建立连接，点按查看进度。", "Connecting. Tap to see progress.")
        case .disconnecting: return LilaCopy.localized("正在关闭连接和按需重连。", "Stopping VPN and On Demand.")
        case .connected: return LilaCopy.localized("点按查看连接详情或切换节点。", "Tap for connection details or to switch nodes.")
        case .failed: return LilaCopy.localized("点按查看连接错误并重试。", "Tap to review the error and retry.")
        case .unsupported: return LilaCopy.localized("此安装包可导入节点与订阅，未包含 VPN 扩展。", "This package supports nodes and subscriptions but has no VPN extension.")
        case .notConfigured, .disconnected:
            return hubText("导入订阅，一键连接，随时切换", "Import a subscription, connect in one tap, switch anytime")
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
