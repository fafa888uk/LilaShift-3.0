// SPDX-License-Identifier: GPL-3.0-only
import Charts
import CoreImage.CIFilterBuiltins
import NetworkHubCore
import SwiftUI
import UIKit

enum HubNodePresentation {
    static func tcpSample(_ node: HubNode) -> String? {
        guard let sample = node.samples.last else { return nil }
        return "TCP · " + (node.currentTCPLatency.map(hubMilliseconds) ?? hubFailure(sample.failure))
    }

    /// Allow only aggregate measurements and a closed format enum. Do not
    /// interpolate the name, group, server, URL, configuration or identifiers.
    static func redactedSummary(_ node: HubNode) -> String {
        let summary = HubStability(samples: node.samples)
        var lines = ["LilaShift · " + LilaCopy.localized("节点摘要", "Node summary"),
                     LilaCopy.localized("格式", "Format") + " · " + node.format.rawValue,
                     LilaCopy.localized("TCP 样本数", "TCP samples") + " · \(summary.attempts)"]
        if let median = summary.median {
            lines.append(LilaCopy.localized("TCP 建连中位数", "Median TCP connect time") + " · " + hubMilliseconds(median))
        }
        return lines.joined(separator: "\n")
    }

    static func visibleSelection(_ ids: Set<UUID>, in nodes: [HubNode]) -> Set<UUID> {
        ids.isEmpty ? [] : ids.intersection(nodes.lazy.map(\.id))
    }
}

struct NetworkHubNodesView: View {
    let model: NetworkHubModel
    var tunnel: NetworkHubTunnelController?
    /// The same persisted rule/filter storage the tunnel page and
    /// the hub quick card read, so switching to the recommended node
    /// from here starts from identical inputs.
    @AppStorage(NetworkHubLocalSettings.rules) private var storedRules = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterEnabled) private var storedFilterEnabled = false
    @AppStorage(NetworkHubLocalSettings.dnsFilterAllow) private var storedFilterAllow = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterDeny) private var storedFilterDeny = ""
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var reachableOnly = false
    @State private var group = ""
    @AppStorage(HubNodeListSettings.sortKey) private var sort = HubNodeQuery.Sort.name
    @State private var selected: Set<UUID> = []
    @State private var pendingDeletion: Set<UUID> = []
    @State private var projection = HubNodeProjectionSession()
    @State private var latestCompletedText = ""

    private var identity: HubNodeProjectionSession.Identity {
        .init(query: HubNodeQuery(text: query, favoritesOnly: favoritesOnly, reachableOnly: reachableOnly,
                                  group: group, sort: sort), revision: model.nodeLibraryRevision)
    }

    @MainActor
    private func refresh(_ requested: HubNodeProjectionSession.Identity) async {
        guard !Task.isCancelled, requested == identity else { return }
        let ticket = projection.begin(requested)
        do {
            let text = requested.query.text
            if !text.isEmpty && text != latestCompletedText {
                // Cancelled by the next input, filter, revision, or page disappearance.
                try await Task.sleep(nanoseconds: SearchDebouncer.defaultDelayNanoseconds)
            }
            try Task.checkCancellation()
            guard requested == identity else { return }
            let result = try await model.projectNodes(requested.query)
            if projection.finish(.ready(result), ticket: ticket, current: identity) {
                latestCompletedText = text
            }
        } catch is CancellationError {
            // Never turn cancellation or an obsolete revision into an error row.
        } catch {
            projection.finish(.failed, ticket: ticket, current: identity)
        }
    }

    var body: some View {
        let key = identity
        let phase = projection.phase(for: key)
        let nodes: [HubNode]
        let groups: [String]
        if case let .ready(result) = phase {
            nodes = result.nodes
            groups = result.groups
        } else {
            nodes = []
            groups = []
        }
        let visible = HubNodePresentation.visibleSelection(selected, in: nodes)
        let selection = Binding<Set<UUID>>(get: { visible }, set: { ids in
            // Ignore transient empty lists while a refresh or sort is in flight.
            guard key == identity, case .ready = projection.phase(for: key) else { return }
            selected.subtract(visible)
            selected.formUnion(ids)
        })
        return List(selection: selection) {
            switch phase {
            case .loading:
                ProgressView(hubText("正在加载节点", "Loading nodes"))
            case .failed:
                ContentUnavailableView(hubText("无法加载节点", "Could not load nodes"), systemImage: "exclamationmark.circle")
            case .ready where nodes.isEmpty:
                ContentUnavailableView(hubText("暂无匹配节点", "No matching nodes"), systemImage: "circle.dotted")
            case .ready:
                EmptyView()
            }
            if case .ready = phase {
                recommendationSection
            }
            ForEach(nodes) { node in
                NavigationLink {
                    NetworkHubNodeView(model: model, nodeID: node.id)
                } label: {
                    HubNodeListLabel(node: node).equatable()
                }
                .tag(node.id)
                .contextMenu {
                    if let link = HubShareLink.uri(for: node) {
                        Button(hubText("复制节点链接", "Copy node link"), systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = link
                            model.notice = hubText("已复制节点链接（标准 URI，可粘贴到小火箭等客户端导入）",
                                                   "Node link copied (standard URI; paste into Shadowrocket or another client to import)")
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .task(id: key) { await refresh(key) }
        .onDisappear {
            // SwiftUI cancels .task; invalidate the ticket independently of worker cooperation.
            projection.invalidate()
            latestCompletedText = ""
        }
        .searchable(text: $query, prompt: hubText("搜索名称、协议或服务器", "Search name, protocol, or host"))
        .navigationTitle(hubText("节点", "Nodes", localizationKey: "Network Nodes Label"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu(hubText("筛选", "Filter"), systemImage: "line.3.horizontal.decrease") {
                    if !selected.isEmpty {
                        Button(LilaCopy.localized("清除选择", "Clear selection")) { selected.removeAll() }
                    }
                    Toggle(hubText("仅收藏", "Favorites only"), isOn: $favoritesOnly)
                    Toggle(hubText("最近 TCP 可达", "Recently TCP-reachable"), isOn: $reachableOnly)
                    Picker(hubText("分组", "Group"), selection: $group) {
                        Text(hubText("全部分组", "All groups")).tag("")
                        if !group.isEmpty && !groups.contains(group) { Text(group).tag(group) }
                        ForEach(groups, id: \.self) { Text($0).tag($0) }
                    }
                    Picker(hubText("排序", "Sort"), selection: $sort) {
                        Text(hubText("名称", "Name")).tag(HubNodeQuery.Sort.name)
                        Text(LilaCopy.localized("TCP 建连时间", "TCP connect time")).tag(HubNodeQuery.Sort.latency)
                        Text(hubText("协议", "Protocol", localizationKey: "Network Protocol Label")).tag(HubNodeQuery.Sort.protocolName)
                    }
                }
                EditButton()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !nodes.isEmpty { nodeActions(key: key, nodes: nodes, visible: visible) }
        }
        .confirmationDialog(
            hubText("删除所选节点？", "Delete selected nodes?"),
            isPresented: Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } }),
            titleVisibility: .visible, presenting: pendingDeletion
        ) { ids in
            Button(hubText("删除", "Delete") + " · \(ids.count)", role: .destructive) {
                guard !model.busy, !ids.isEmpty else { return }
                model.removeNodes(ids)
                selected.subtract(ids)
            }
        }
        .modifier(HubFeedback(model: model))
    }

    /// Smart pick over the whole library's measured history: the
    /// recommendation itself plus, when this package can actually
    /// connect, a one-tap switch that reuses the tunnel controller
    /// with only the node changed (mode, DNS, rules and filter come
    /// from the live or persisted settings, exactly like the tunnel
    /// page's own switch action).
    @ViewBuilder private var recommendationSection: some View {
        if let recommendation = HubNodeRecommendation.recommend(nodes: model.nodes) {
            Section(hubText("智能优选", "Recommended node")) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(recommendation.node.displayName, systemImage: "star.circle")
                        .font(.headline)
                        .privacySensitive()
                    Text(hubText("TCP 建连中位数", "Median TCP connect") + " · " + hubMilliseconds(recommendation.medianMilliseconds)
                         + " · " + hubText("成功率", "Success") + " "
                         + recommendation.successRate.formatted(.percent.precision(.fractionLength(0))))
                        .font(.subheadline).foregroundStyle(LilaColors.muted)
                    if let date = recommendation.lastTestedAt {
                        Text(hubText("最后测速", "Last measured") + " · "
                             + date.formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                    if let tunnel {
                        let active = tunnel.activeSettings
                        let switchable = active?.allowsNodeSwitch == true
                        let alreadyCurrent = switchable && active?.automatic == false
                            && active?.nodeID == recommendation.node.id
                        if alreadyCurrent {
                            Text(hubText("推荐节点已是当前连接节点。", "The recommended node is already the connected node."))
                                .font(.footnote).foregroundStyle(LilaColors.muted)
                        } else {
                            Button(switchable
                                   ? hubText("切换到推荐节点并重新连接", "Switch to the recommended node and reconnect")
                                   : hubText("用推荐节点连接", "Connect with the recommended node"),
                                   systemImage: "arrow.triangle.2.circlepath") {
                                switchToRecommended(recommendation, tunnel: tunnel)
                            }
                            .disabled(model.busy || tunnel.busy)
                        }
                        if let error = tunnel.error {
                            Text(error).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func switchToRecommended(_ recommendation: HubNodeRecommendation, tunnel: NetworkHubTunnelController) {
        // A live connection that allows switching keeps every other
        // choice (the tunnel page's switch semantics); anything else
        // starts from the persisted form. Global direct has no node,
        // so it falls back to rules mode with the recommendation.
        var base = tunnel.activeSettings?.allowsNodeSwitch == true
            ? (tunnel.activeSettings ?? tunnel.settings) : tunnel.settings
        if base.mode == .direct { base.mode = .rules }
        let settings = base.replacingNode(recommendation.node.id)
        let filter = HubDNSFilter(enabled: storedFilterEnabled,
                                  allowedDomains: storedFilterAllow, blockedDomains: storedFilterDeny)
        let effectiveRules = storedRules.isEmpty ? HubDefaultRules.rulesText : storedRules
        let node = recommendation.node
        Task {
            await tunnel.start(settings: settings, node: node, automaticNodes: [],
                               rules: effectiveRules, filter: filter,
                               presetFreeSubscriptionNodeIDs: model.library.presetFreeSubscriptionNodeIDs)
        }
    }

    private func nodeActions(
        key: HubNodeProjectionSession.Identity, nodes: [HubNode], visible: Set<UUID>
    ) -> some View {
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button(LilaCopy.localized("测量 TCP 建连时间", "Measure TCP connect time"), systemImage: "timer") {
                guard key == identity, case .ready = projection.phase(for: key) else { return }
                model.probe(selected.isEmpty ? nodes : nodes.filter { visible.contains($0.id) })
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .disabled(model.busy || (!selected.isEmpty && visible.isEmpty))
            if !visible.isEmpty {
                Button(hubText("删除所选", "Delete selected") + " · \(visible.count)",
                       systemImage: "trash", role: .destructive) {
                    pendingDeletion = visible
                }
                .frame(minHeight: 44)
                .disabled(model.busy)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(LilaColors.secondarySurface)
    }
}

private struct HubNodeListLabel: View, Equatable {
    let name: String
    let endpoint: String
    let favorite: Bool
    let sampleText: String?

    init(node: HubNode) {
        name = node.displayName
        endpoint = node.scheme.uppercased() + " · " + node.host
        favorite = node.favorite
        sampleText = HubNodePresentation.tcpSample(node)
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    if favorite { Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityHidden(true) }
                    Text(name).font(.headline).lineLimit(2)
                }
                Text(endpoint).foregroundStyle(LilaColors.muted).font(.caption).lineLimit(1)
            }
            .privacySensitive()
            if let sampleText {
                Spacer()
                Text(sampleText).font(.caption.monospacedDigit()).foregroundStyle(LilaColors.muted)
            }
        }
    }
}

private struct NetworkHubNodeView: View {
    let model: NetworkHubModel
    let nodeID: UUID
    @State private var showsEditor = false
    private enum Disclosure { case saveFile, showQR }
    @State private var requestedDisclosure: Disclosure?
    @State private var showsQR = false

    var body: some View {
        List {
            if let node {
                Section(hubText("服务器", "Server")) {
                    LabeledContent(hubText("地址", "Address"), value: node.host)
                    LabeledContent(hubText("端口", "Port"), value: String(node.port))
                    LabeledContent(hubText("协议", "Protocol", localizationKey: "Network Protocol Label"), value: node.scheme.uppercased())
                    if let group = node.group { LabeledContent(hubText("分组", "Group"), value: group) }
                    if let issue = HubTunnelConfiguration.conversionIssue(for: node, origin: model.library.origin(of: node)) {
                        // Protocols the bundled core cannot run
                        // (SSR, Hysteria v1, …) imported and probed
                        // like healthy nodes until connect time.
                        // Name the blocker on the node itself so
                        // it is never mistaken for a usable node.
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    let warnings = HubTunnelConfiguration.conversionWarnings(for: node)
                    if !warnings.isEmpty {
                        // Unknown-but-harmless fields the converter
                        // drops: the node still connects, but the
                        // user can see exactly what was ignored.
                        Label(hubText("已忽略不兼容字段：\(warnings.joined(separator: "、"))（不影响连接）",
                                      "Ignored incompatible fields: \(warnings.joined(separator: ", ")) (connection unaffected)"),
                              systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    let notices = HubTunnelConfiguration.conversionNotices(for: node, origin: model.library.origin(of: node))
                    if !notices.isEmpty {
                        // The one scoped conversion allowance (preset
                        // Hysteria2 insecure): the node connects, and
                        // the notice says exactly what was allowed.
                        Label(notices.joined(separator: " "), systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(hubText("测试 TCP 连接", "Test TCP connection"), systemImage: "timer") { model.probe([node]) }
                        .disabled(model.busy)
                }.privacySensitive()
                Section(hubText("服务器 TCP 历史", "Server TCP history")) {
                    let summary = HubStability(samples: node.samples)
                    Text(hubText("服务器 TCP 建连时间。代理端到端延迟尚不可测。", "Measures TCP connection time to the server. Proxy end-to-end latency is unavailable."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    LabeledContent(hubText("样本数", "Samples"), value: String(summary.attempts))
                    if let rate = summary.successRate {
                        LabeledContent(hubText("建连成功率", "Connection success"), value: rate.formatted(.percent.precision(.fractionLength(0))))
                    }
                    if let median = summary.median {
                        HubFact(LilaCopy.localized("TCP 建连中位数", "Median TCP connect time"), hubMilliseconds(median))
                    }
                    if let jitter = summary.jitter {
                        LabeledContent(hubText("相邻成功样本的延迟变化", "Mean change between successful samples"), value: hubMilliseconds(jitter))
                    }
                    if node.samples.contains(where: { $0.milliseconds != nil }) {
                        Chart(node.samples) { sample in
                            if let latency = sample.milliseconds {
                                PointMark(x: .value("Time", sample.date), y: .value("Milliseconds", latency))
                            }
                        }.frame(height: 120)
                    }
                    if let last = node.samples.last {
                        LabeledContent(hubText("最后测速", "Last measured"),
                                       value: last.date.formatted(date: .abbreviated, time: .standard)
                                           + " · " + (last.milliseconds.map(hubMilliseconds) ?? hubFailure(last.failure)))
                    }
                }
                Section(hubText("导出到兼容客户端", "Export to compatible client")) {
                    if let link = HubShareLink.uri(for: node) {
                        Button(hubText("复制节点链接（标准 URI）", "Copy node link (standard URI)"), systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = link
                            model.notice = hubText("已复制节点链接（标准 URI，可粘贴到小火箭等客户端导入）",
                                                   "Node link copied (standard URI; paste into Shadowrocket or another client to import)")
                        }
                    } else {
                        Text(hubText("这个节点的存储格式无法生成标准链接，可用下方的文件导出。",
                                     "This node's stored format cannot be expressed as a standard link; use the file export below."))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                    ShareLink(item: HubNodePresentation.redactedSummary(node)) {
                        Label(LilaCopy.localized("分享脱敏摘要", "Share redacted summary"), systemImage: "square.and.arrow.up")
                    }
                    Text(LilaCopy.localized("摘要只包含配置格式和 TCP 统计。", "The summary includes only the format and TCP statistics."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button(LilaCopy.localized("存储完整配置到文件", "Save full configuration to Files"),
                           systemImage: "folder") { requestedDisclosure = .saveFile }
                    // QR export mirrors the import pipeline: the payload
                    // is the single standard link HubShareLink produces,
                    // which the import classifier accepts back as-is.
                    // Over-capacity content is named and offered as a
                    // text share — never truncated into a partial code.
                    switch HubQRExport.payload(for: node) {
                    case .link:
                        Button(hubText("导出二维码", "Export QR code"), systemImage: "qrcode") {
                            requestedDisclosure = .showQR
                        }
                    case let .tooLong(link, bytes):
                        Text(hubText("链接共 \(bytes) 字节，超过二维码容量上限 \(HubQRExport.byteCapacity) 字节，无法生成完整二维码（不会截断）。请改用文本分享。",
                                     "The link is \(bytes) bytes, over the \(HubQRExport.byteCapacity)-byte QR capacity, so no complete QR code can be generated (nothing is truncated). Use text sharing instead."))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                        ShareLink(item: link) {
                            Label(hubText("分享链接文本", "Share link as text"), systemImage: "square.and.arrow.up")
                        }
                    case .notExpressible:
                        Text(hubText("这个节点无法生成标准链接，因此没有可导出的二维码；可用上方的文件导出。",
                                     "This node cannot be expressed as a standard link, so there is no QR code to export; use the file export above."))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(node?.displayName ?? hubText("节点", "Node"))
        .toolbar { Button(hubText("编辑", "Edit")) { showsEditor = true }.disabled(model.busy || node == nil) }
        .sheet(isPresented: $showsEditor) { if let node { NetworkHubNodeEditor(model: model, node: node) } }
        .sheet(isPresented: $showsQR) {
            if let node, case let .link(link) = HubQRExport.payload(for: node) {
                NetworkHubQRCodeSheet(payload: link,
                                      title: hubText("节点二维码", "Node QR code"),
                                      warning: hubText("此二维码包含节点凭据。", "This QR code contains node credentials."))
            }
        }
        .confirmationDialog(
            LilaCopy.localized("完整配置可能包含密码或私钥", "The full configuration may contain credentials"),
            isPresented: Binding(get: { requestedDisclosure != nil }, set: { if !$0 { requestedDisclosure = nil } }),
            titleVisibility: .visible, presenting: requestedDisclosure
        ) { action in
            switch action {
            case .saveFile:
                Button(LilaCopy.localized("选择文件夹", "Choose folder")) {
                    if let node { model.exportNode(node) }
                }
            case .showQR:
                Button(hubText("显示节点二维码", "Show node QR code")) { showsQR = true }
            }
        } message: { action in
            switch action {
            case .saveFile:
                Text(LilaCopy.localized("文件未经加密，请选择私密位置。", "The file is unencrypted. Choose a private location."))
            case .showQR:
                Text(LilaCopy.localized("请确保周围的人无法拍摄或扫描此码。", "Anyone who can scan the code can read the configuration."))
            }
        }
        .modifier(HubExportSheet(model: model))
        .modifier(HubFeedback(model: model))
    }

    private var node: HubNode? { model.nodes.first { $0.id == nodeID } }
}

private struct NetworkHubNodeEditor: View {
    let model: NetworkHubModel
    let node: HubNode
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var group: String
    @State private var favorite: Bool
    @State private var config = ""
    @State private var editingConfig = false
    @State private var submitted: UUID?

    init(model: NetworkHubModel, node: HubNode) {
        self.model = model
        self.node = node
        _name = State(initialValue: node.customName ?? "")
        _group = State(initialValue: node.group ?? "")
        _favorite = State(initialValue: node.favorite)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(hubText("自定义名称", "Custom name"), text: $name, prompt: Text(node.name))
                    .privacySensitive()
                TextField(hubText("分组", "Group"), text: $group).privacySensitive()
                Toggle(hubText("收藏", "Favorite"), isOn: $favorite)
                if editingConfig {
                    TextEditor(text: $config).frame(minHeight: 180).font(.body.monospaced()).privacySensitive()
                        .accessibilityLabel(hubText("节点配置", "Node configuration"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text(hubText("远程订阅更新时可能恢复源节点。", "A remote subscription refresh may restore the source node."))
                        .font(.footnote)
                } else {
                    Button(hubText("显示并编辑节点配置", "Reveal and edit node configuration")) {
                        config = node.export
                        editingConfig = true
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
            .navigationTitle(hubText("编辑节点", "Edit node"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(hubText("取消", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(hubText("保存", "Save")) {
                        submitted = model.saveNode(
                            id: node.id, name: name, group: group, favorite: favorite,
                            configuration: editingConfig && config != node.export ? config : nil, original: node
                        )
                    }.disabled(model.busy)
                }
            }
            .onChange(of: model.lastSuccessfulOperationID) { _, id in
                if let submitted, id == submitted { dismiss() }
            }
            .modifier(HubFeedback(model: model))
        }
    }
}

/// Shared QR sheet for node and subscription link export
/// (CoreImage generation, same as the previous node-only sheet).
struct NetworkHubQRCodeSheet: View {
    let payload: String
    let title: String
    let warning: String
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: 300).padding(16).background(.white)
                        .accessibilityLabel(hubText("含凭据的二维码", "QR code containing credentials"))
                } else {
                    Text(hubText("二维码无法生成", "QR code unavailable"))
                }
                Text(warning)
                Text(hubText("用紫序「导入」页的扫码或粘贴即可导回，二维码内容就是链接原文。",
                             "Scan or paste it back on LilaShift's Import page; the code carries the link text itself."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
            }
            .padding().privacySensitive()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LilaAuroraBackground())
            .navigationTitle(title)
            .toolbar { Button(hubText("完成", "Done")) { dismiss() } }
            .task {
                let filter = CIFilter.qrCodeGenerator()
                filter.message = Data(payload.utf8)
                if let output = filter.outputImage, let bitmap = CIContext().createCGImage(output, from: output.extent) {
                    image = UIImage(cgImage: bitmap)
                }
            }
        }
    }
}
