// SPDX-License-Identifier: GPL-3.0-only
import NetworkExtension
import NetworkHubCore
import SwiftUI
import UIKit

struct NetworkHubView: View {
    let model: NetworkHubModel
    var isSelected = true
    var showsCatalog = false
    @State private var tunnel = NetworkHubTunnelController()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsImport = false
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
            if model.loaded {
                model.runDueRefresh()
            } else {
                model.open()
            }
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
            if phase == .active && isSelected {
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

    private func overviewCard(_ overview: HubLibraryOverview?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(LilaCopy.localized("网络概览", "Network overview"), systemImage: "network")
                .font(.headline)
            HubFact(hubText("当前网络", "Network path"), model.path)
            if NetworkHubTunnelView.providerIsEmbedded {
                HubFact(hubText("系统 VPN", "System VPN"), vpnStatus)
                if tunnel.status == .connected, let date = tunnel.connectedAt {
                    HubFact(LilaCopy.localized("连接时间", "Connected since"),
                            date.formatted(date: .abbreviated, time: .shortened))
                }
            } else {
                Text(hubText("基础兼容模式", "Basic compatibility mode"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if model.ipCheckedAt != nil {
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
                        Text(summary.details).font(.footnote).foregroundStyle(.secondary)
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

    private var vpnStatus: String {
        if tunnel.error != nil && tunnel.status == .invalid { return hubText("未知", "Unknown") }
        if !hasLoadedTunnel { return LilaCopy.localized("读取中", "Loading") }
        return tunnel.statusText
    }

    private var measuredFamilies: String {
        switch (model.publicIPv4 != nil, model.publicIPv6 != nil) {
        case (true, true): "IPv4 · IPv6"
        case (true, false): "IPv4"
        case (false, true): "IPv6"
        case (false, false): LilaCopy.localized("未获取到地址", "No address returned")
        }
    }

    private func label(_ title: String, icon: String, count: Int?) -> some View {
        LabeledContent {
            if let count { Text(count, format: .number).foregroundStyle(.secondary) }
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
                Text(value).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                Text(value).foregroundStyle(.secondary)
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
                        .font(.footnote).foregroundStyle(.secondary)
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
