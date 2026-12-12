// SPDX-License-Identifier: GPL-3.0-only
import NetworkExtension
import NetworkHubCore
import SwiftUI

struct NetworkHubView: View {
    let model: NetworkHubModel
    var isSelected = true
    var showsCatalog = false
    @State private var tunnel = NetworkHubTunnelController()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsImport = false
    @State private var hasLoadedTunnel = false

    var body: some View {
        List {
            Section {
                GlassCard(tint: GlassTokens.heroTint) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(modeTitle, systemImage: "network")
                            .font(.title3.bold())
                        Text(modeDescription)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if NetworkHubTunnelView.providerIsEmbedded {
                            LabeledContent(hubText("系统 VPN", "System VPN"), value: tunnel.statusText)
                        }
                        LabeledContent(hubText("当前网络", "Network path"), value: model.path)
                        if let ip = model.publicIPv4 ?? model.publicIPv6 {
                            LabeledContent(hubText("已测出口 IP", "Measured egress IP"), value: ip.address)
                        }
                    }
                    .padding(GlassTokens.cardPadding)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            if NetworkHubTunnelView.providerIsEmbedded {
                Section {
                    NavigationLink(value: NetworkHubPage.tunnel) {
                        Label(hubText("代理连接", "Proxy connection"), systemImage: "lock.shield")
                    }
                    if tunnel.status == .connected || tunnel.status == .connecting || tunnel.status == .reasserting {
                        Button(hubText("断开 VPN", "Disconnect VPN"), systemImage: "stop.circle", role: .destructive) {
                            tunnel.stop()
                        }
                    }
                }
            }
            Section(hubText("资料库", "Library")) {
                if model.sharedConfiguration != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(hubText("共享配置待导入", "Shared configuration waiting"), systemImage: "square.and.arrow.down")
                        HStack {
                            Button(hubText("导入配置", "Import configuration")) { model.acceptSharedConfiguration() }
                            Spacer()
                            Button(hubText("丢弃", "Discard"), role: .destructive) { model.discardSharedConfiguration() }
                        }.buttonStyle(.borderless)
                    }.disabled(model.busy || !model.loaded)
                }
                NavigationLink(value: NetworkHubPage.subscriptions) {
                    label(hubText("我的订阅", "Subscriptions"), icon: "tray.full", count: model.library.subscriptions.count)
                }
                NavigationLink(value: NetworkHubPage.nodes) {
                    label(hubText("节点", "Nodes", localizationKey: "Network Nodes Label"), icon: "point.3.connected.trianglepath.dotted", count: model.nodes.count)
                }
                Button { showsImport = true } label: {
                    Label(hubText("导入节点或订阅", "Import nodes or subscription"), systemImage: "plus.circle")
                }
                .disabled(model.busy || !model.loaded)
            }
            Section(hubText("检测与数据", "Diagnostics and data")) {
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
                    NavigationLink(value: NetworkHubCatalogPage.tools) {
                        Label(AL("Network Tools Catalog"), systemImage: "square.grid.2x2")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("网络中心", "Network Hub"))
        .accessibilityIdentifier("network-hub")
        .navigationDestination(for: NetworkHubPage.self) { page in
            Group {
                switch page {
                case .subscriptions: NetworkHubSubscriptionsView(model: model)
                case .nodes: NetworkHubNodesView(model: model)
                case .services: NetworkHubServicesView(model: model)
                case .ip: NetworkHubIPView(model: model)
                case .dns: NetworkHubDNSView()
                case .events: NetworkHubEventView(model: model)
                case .backup: NetworkHubBackupView(model: model, stopTunnel: tunnel.stop)
                case .tunnel: NetworkHubTunnelView(model: model, tunnel: tunnel)
                case .bandwidth: NetworkHubBandwidthView()
                }
            }
            .scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
        }
        .sheet(isPresented: $showsImport) { NetworkHubImportView(model: model) }
        .task(id: isSelected) {
            guard isSelected else { return }
            model.open()
            if hasLoadedTunnel {
                tunnel.updateStatus()
            } else {
                await tunnel.load()
                if !Task.isCancelled { hasLoadedTunnel = true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            tunnel.updateStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.findSharedConfiguration()
                model.runDueRefresh()
                tunnel.updateStatus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SharedNetworkInbox.notification)) { _ in
            model.findSharedConfiguration()
        }
        .refreshable { await model.refreshAndWait() }
        .modifier(HubFeedback(model: model))
    }

    private var modeTitle: String {
        NetworkHubTunnelView.providerIsEmbedded
            ? hubText("网络中心", "Network Hub")
            : hubText("基础兼容模式", "Basic compatibility mode")
    }

    private var modeDescription: String {
        NetworkHubTunnelView.providerIsEmbedded
            ? hubText("代理连接取决于 iOS 授权。你也可以独立管理订阅和检测网络。", "iOS provisioning controls proxy access. Subscription management and network checks work independently.")
            : hubText("可管理订阅、检测网络并导出节点。", "Manage subscriptions, test the network, and export nodes.")
    }

    private func label(_ title: String, icon: String, count: Int) -> some View {
        LabeledContent {
            Text(count, format: .number).foregroundStyle(.secondary)
        } label: {
            Label(title, systemImage: icon)
        }
    }
}

enum NetworkHubCatalogPage: Hashable { case tools }

private enum NetworkHubPage: String, Identifiable, Hashable {
    case subscriptions, nodes, services, ip, dns, events, backup, tunnel, bandwidth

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
        case .tunnel: hubText("代理连接", "Proxy connection")
        case .bandwidth: hubText("HTTPS 带宽测试", "HTTPS bandwidth")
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
                        }
                    }
                    .padding(12)
                    .background(.regularMaterial)
                } else if let error = model.error {
                    HStack(alignment: .top) {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .accessibilityIdentifier("network-hub-error")
                        Spacer()
                        Button(hubText("关闭", "Dismiss"), systemImage: "xmark") { model.error = nil }
                            .labelStyle(.iconOnly)
                    }
                    .padding(12)
                    .background(.regularMaterial)
                } else if let notice = model.notice {
                    HStack {
                        Text(notice).font(.footnote)
                        Spacer()
                        Button(hubText("关闭", "Dismiss"), systemImage: "xmark") { model.notice = nil }
                            .labelStyle(.iconOnly)
                    }
                    .padding(12)
                    .background(.regularMaterial)
                }
            }

    }
}

struct HubExportSheet: ViewModifier {
    let model: NetworkHubModel

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { model.protectedExport != nil }, set: { if !$0 { model.cleanExport() } }
        )) {
            if let url = model.protectedExport {
                NavigationStack {
                    List {
                        if let key = model.backupKey, url.pathExtension == "lilanetbackup" {
                            Section(hubText("恢复密钥", "Recovery key")) {
                                Text(key).font(.callout.monospaced()).textSelection(.enabled)
                                    .privacySensitive()
                                Text(hubText("请将密钥与备份文件分开保存。", "Store the recovery key separately from the backup file."))
                                    .font(.footnote)
                            }
                        }
                        ShareLink(item: url) { Label(hubText("保存或分享文件", "Save or share file"), systemImage: "square.and.arrow.up") }
                    }
                    .navigationTitle(hubText("导出", "Export"))
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(hubText("完成", "Done")) { model.cleanExport() }
                        }
                    }
                }
                .onDisappear { model.backupKey = nil }
            }
        }
    }
}
