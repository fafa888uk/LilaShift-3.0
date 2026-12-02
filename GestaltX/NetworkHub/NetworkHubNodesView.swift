// SPDX-License-Identifier: GPL-3.0-only
import Charts
import CoreImage.CIFilterBuiltins
import NetworkHubCore
import SwiftUI

struct NetworkHubNodesView: View {
    let model: NetworkHubModel
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var reachableOnly = false
    @State private var group = ""
    @State private var sort = "name"
    @State private var selected: Set<UUID> = []
    @State private var confirmsDeletion = false

    private var visible: [HubNode] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.nodes.filter { node in
            (!favoritesOnly || node.favorite)
                && (!reachableOnly || node.samples.last?.milliseconds != nil)
                && (group.isEmpty || group == node.group)
                && (needle.isEmpty || node.displayName.localizedCaseInsensitiveContains(needle)
                    || node.scheme.localizedCaseInsensitiveContains(needle) || node.host.localizedCaseInsensitiveContains(needle))
        }.sorted { lhs, rhs in
            if sort == "latency" {
                let left = lhs.samples.last?.milliseconds ?? .infinity
                let right = rhs.samples.last?.milliseconds ?? .infinity
                if left != right { return left < right }
            } else if sort == "protocol", lhs.scheme != rhs.scheme { return lhs.scheme < rhs.scheme }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    var body: some View {
        let nodes = visible
        List(selection: $selected) {
            if nodes.isEmpty {
                ContentUnavailableView(hubText("暂无匹配节点", "No matching nodes"), systemImage: "circle.dotted")
            }
            ForEach(nodes) { node in
                NavigationLink {
                    NetworkHubNodeView(model: model, nodeID: node.id)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            if node.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityHidden(true) }
                            Text(node.displayName).font(.headline).lineLimit(2)
                        }
                        Text(node.scheme.uppercased() + " · " + node.host)
                            .foregroundStyle(.secondary).font(.caption).lineLimit(1)
                    }
                    .privacySensitive()
                    if let sample = node.samples.last {
                        Spacer()
                        Text(sample.milliseconds.map(hubMilliseconds) ?? hubFailure(sample.failure))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .tag(node.id)
            }
        }
        .searchable(text: $query, prompt: hubText("搜索名称、协议或服务器", "Search name, protocol, or host"))
        .navigationTitle(hubText("节点", "Nodes"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu(hubText("筛选", "Filter"), systemImage: "line.3.horizontal.decrease") {
                    Toggle(hubText("仅收藏", "Favorites only"), isOn: $favoritesOnly)
                    Toggle(hubText("最近 TCP 可达", "Recently TCP-reachable"), isOn: $reachableOnly)
                    Picker(hubText("分组", "Group"), selection: $group) {
                        Text(hubText("全部分组", "All groups")).tag("")
                        ForEach(Array(Set(model.nodes.compactMap(\.group))).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    Picker(hubText("排序", "Sort"), selection: $sort) {
                        Text(hubText("名称", "Name")).tag("name")
                        Text(hubText("延迟", "Latency")).tag("latency")
                        Text(hubText("协议", "Protocol")).tag("protocol")
                    }
                }
                EditButton()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !nodes.isEmpty {
                HStack {
                    Button(hubText("服务器 TCP 测速", "Measure server TCP"), systemImage: "timer") {
                        model.probe(selected.isEmpty ? nodes : nodes.filter { selected.contains($0.id) })
                    }.disabled(model.busy || (!selected.isEmpty && !nodes.contains(where: { selected.contains($0.id) })))
                    Spacer()
                    if !selected.isEmpty {
                        Button(hubText("删除所选", "Delete selected"), systemImage: "trash", role: .destructive) {
                            confirmsDeletion = true
                        }.disabled(model.busy)
                    }
                }.padding().background(.regularMaterial)
            }
        }
        .confirmationDialog(hubText("删除所选节点？", "Delete selected nodes?"), isPresented: $confirmsDeletion,
                            titleVisibility: .visible) {
            Button(hubText("删除", "Delete"), role: .destructive) {
                model.removeNodes(selected)
                selected = []
            }
        }
        .modifier(HubFeedback(model: model))
    }
}

private struct NetworkHubNodeView: View {
    let model: NetworkHubModel
    let nodeID: UUID
    @State private var showsEditor = false
    @State private var confirmsExport = false
    @State private var showsQR = false

    var body: some View {
        List {
            if let node {
                Section(hubText("服务器", "Server")) {
                    LabeledContent(hubText("地址", "Address"), value: node.host)
                    LabeledContent(hubText("端口", "Port"), value: String(node.port))
                    LabeledContent(hubText("协议", "Protocol"), value: node.scheme.uppercased())
                    if let group = node.group { LabeledContent(hubText("分组", "Group"), value: group) }
                    Button(hubText("测试 TCP 连接", "Test TCP connection"), systemImage: "timer") { model.probe([node]) }
                        .disabled(model.busy)
                }.privacySensitive()
                Section(hubText("服务器 TCP 历史", "Server TCP history")) {
                    let summary = HubStability(samples: node.samples)
                    Text(hubText("服务器 TCP 建连时间。代理端到端延迟尚不可测。", "Measures TCP connection time to the server. Proxy end-to-end latency is unavailable."))
                        .font(.footnote).foregroundStyle(.secondary)
                    LabeledContent(hubText("样本数", "Samples"), value: String(summary.attempts))
                    if let rate = summary.successRate {
                        LabeledContent(hubText("建连成功率", "Connection success"), value: rate.formatted(.percent.precision(.fractionLength(0))))
                    }
                    if let median = summary.median {
                        LabeledContent(hubText("中位延迟", "Median"), value: hubMilliseconds(median))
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
                        LabeledContent(last.date.formatted(date: .abbreviated, time: .standard),
                                       value: last.milliseconds.map(hubMilliseconds) ?? hubFailure(last.failure))
                    }
                }
                Section(hubText("导出到兼容客户端", "Export to compatible client")) {
                    Button(hubText("分享节点配置", "Share node configuration"), systemImage: "square.and.arrow.up") { confirmsExport = true }
                    if node.format == .uri && node.configuration.utf8.count <= 1800 {
                        Button(hubText("显示节点二维码", "Show node QR code"), systemImage: "qrcode") { showsQR = true }
                    }
                    Text(hubText("导出的节点可能包含密码或私钥。请只分享给信任的接收方。", "Exported nodes may include passwords or private keys. Share only with a trusted recipient."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(node?.displayName ?? hubText("节点", "Node"))
        .toolbar { Button(hubText("编辑", "Edit")) { showsEditor = true }.disabled(model.busy || node == nil) }
        .sheet(isPresented: $showsEditor) { if let node { NetworkHubNodeEditor(model: model, node: node) } }
        .sheet(isPresented: $showsQR) {
            if let node { NetworkHubNodeQR(payload: node.configuration) }
        }
        .confirmationDialog(hubText("导出含凭据的配置？", "Export configuration with credentials?"), isPresented: $confirmsExport, titleVisibility: .visible) {
            Button(hubText("继续导出", "Export configuration")) { if let node { model.exportNode(node) } }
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
    @State private var submitted = false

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
                TextField(hubText("分组", "Group"), text: $group)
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
            .navigationTitle(hubText("编辑节点", "Edit node"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(hubText("取消", "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(hubText("保存", "Save")) {
                        submitted = true
                        model.saveNode(id: node.id, name: name, group: group, favorite: favorite,
                                       configuration: editingConfig && config != node.export ? config : nil, original: node)
                    }.disabled(model.busy)
                }
            }
            .onChange(of: model.changeToken) { _, _ in if submitted { dismiss() } }
            .modifier(HubFeedback(model: model))
        }
    }
}

private struct NetworkHubNodeQR: View {
    let payload: String
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: 300).padding(16).background(.white)
                        .accessibilityLabel(hubText("含凭据的节点二维码", "Node QR code containing credentials"))
                } else {
                    Text(hubText("二维码无法生成", "QR code unavailable"))
                }
                Text(hubText("此二维码包含节点凭据。", "This QR code contains node credentials."))
            }
            .padding().privacySensitive()
            .navigationTitle(hubText("节点二维码", "Node QR code"))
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
