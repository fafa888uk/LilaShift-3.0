// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI

struct NetworkHubSubscriptionsView: View {
    let model: NetworkHubModel
    @State private var edit: HubSubscription?
    @State private var showsImport = false
    @State private var remove: UUID?

    var body: some View {
        List {
            NetworkHubQuotaReminderControl(model: model)
            if model.library.subscriptions.isEmpty {
                ContentUnavailableView(hubText("暂无订阅", "No subscriptions"), systemImage: "tray",
                                       description: Text(hubText("使用添加按钮导入 URL、节点或本地文件。", "Add a URL, node link, or local file.")))
            }
            ForEach(model.library.subscriptions) { subscription in
                Button { edit = subscription } label: { row(subscription) }.foregroundStyle(.primary)
                    .swipeActions {
                        Button(role: .destructive) { remove = subscription.id } label: {
                            Label(hubText("删除", "Delete"), systemImage: "trash")
                        }
                        if subscription.enabled && subscription.source != nil {
                            Button { model.updateSubscription(subscription.id) } label: {
                                Label(hubText("更新", "Refresh"), systemImage: "arrow.clockwise")
                            }.tint(.indigo)
                        }
                    }
                    .disabled(model.busy)
            }
        }
        .navigationTitle(hubText("我的订阅", "Subscriptions"))
        .refreshable { await model.refreshAndWait() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(hubText("全部更新", "Refresh all"), systemImage: "arrow.clockwise") { model.updateAll() }
                    .disabled(model.busy || !model.library.subscriptions.contains(where: { $0.enabled && $0.source != nil }))
                Button(hubText("添加", "Add"), systemImage: "plus") { showsImport = true }
                    .disabled(model.busy || !model.loaded)
            }
        }
        .confirmationDialog(hubText("删除订阅及其节点？", "Delete this subscription and its nodes?"), isPresented: Binding(
            get: { remove != nil }, set: { if !$0 { remove = nil } }
        ), titleVisibility: .visible) {
            Button(hubText("删除", "Delete"), role: .destructive) {
                if let id = remove { model.removeSubscription(id) }
                remove = nil
            }
        }
        .sheet(item: $edit) { NetworkHubSubscriptionEditor(model: model, subscription: $0) }
        .sheet(isPresented: $showsImport) { NetworkHubImportView(model: model) }
        .modifier(HubFeedback(model: model))
    }

    private func row(_ subscription: HubSubscription) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(subscription.name).font(.headline).privacySensitive()
            Text("\(subscription.nodes.count) " + hubText("个节点", "nodes", localizationKey: "Network Node Count Unit") + (subscription.enabled ? "" : " · " + hubText("已停用", "Disabled")))
                .foregroundStyle(.secondary)
            if let source = subscription.source {
                Text(source.host ?? "HTTPS").font(.caption).foregroundStyle(.secondary).privacySensitive()
                LabeledContent(hubText("剩余流量", "Remaining"), value: bytes(subscription.quota.remaining))
                LabeledContent(hubText("到期时间", "Expires"), value: subscription.quota.expiration?.formatted(date: .abbreviated, time: .omitted) ?? unknown)
                if let expires = subscription.quota.expiration, expires < Date() {
                    Label(hubText("已过期", "Expired"), systemImage: "calendar.badge.exclamationmark").foregroundStyle(.orange)
                } else if let bytes = subscription.quota.remaining, let total = subscription.quota.total, bytes <= total / 10 {
                    Label(hubText("剩余流量不足", "Low remaining data"), systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
                if let updated = subscription.updated {
                    LabeledContent(hubText("上次成功更新", "Last successful refresh"), value: updated.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .font(.subheadline)
        .padding(.vertical, 4)
    }

    private var unknown: String { hubText("未知", "Unknown") }
    private func bytes(_ amount: UInt64?) -> String {
        guard let amount else { return unknown }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: amount), countStyle: .file)
    }
}

private struct NetworkHubSubscriptionEditor: View {
    let model: NetworkHubModel
    let subscription: HubSubscription
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var source: String
    @State private var userAgent: String
    @State private var enabled: Bool
    @State private var interval: Int
    @State private var submitted: UUID?
    @State private var confirmsRemoval = false

    private var intervals: [Int] {
        var choices = [1, 6, 12, 24, 48, 168]
        if let current = subscription.autoRefreshHours, !choices.contains(current) { choices.append(current) }
        return choices.sorted()
    }

    init(model: NetworkHubModel, subscription: HubSubscription) {
        self.model = model
        self.subscription = subscription
        _name = State(initialValue: subscription.name)
        _source = State(initialValue: subscription.source?.absoluteString ?? "")
        _userAgent = State(initialValue: subscription.userAgent ?? "")
        _enabled = State(initialValue: subscription.enabled)
        _interval = State(initialValue: subscription.autoRefreshHours ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(hubText("订阅名称", "Subscription name"), text: $name).privacySensitive()
                Toggle(hubText("启用订阅", "Enable subscription"), isOn: $enabled)
                Section(hubText("HTTPS 来源", "HTTPS source")) {
                    SecureField("https://", text: $source)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("User-Agent", text: $userAgent).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().privacySensitive()
                    Picker(hubText("前台自动更新", "Automatic refresh in foreground"), selection: $interval) {
                        Text(hubText("关闭", "Off")).tag(0)
                        ForEach(intervals, id: \.self) { hours in
                            Text("\(hours) " + hubText("小时", "hours")).tag(hours)
                        }
                    }
                    .disabled(source.isEmpty)
                }
                if subscription.source != nil {
                    Section(hubText("服务端流量数据", "Provider usage")) {
                        LabeledContent(hubText("上传", "Upload"), value: quotaText(subscription.quota.upload))
                        LabeledContent(hubText("下载", "Download"), value: quotaText(subscription.quota.download))
                        LabeledContent(hubText("配额", "Allowance"), value: quotaText(subscription.quota.total))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
            .navigationTitle(hubText("编辑订阅", "Edit subscription"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(hubText("关闭", "Close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(hubText("保存", "Save")) {
                        if subscription.source != nil && source.isEmpty {
                            confirmsRemoval = true
                        } else {
                            save()
                        }
                    }.disabled(model.busy)
                }
            }
            .confirmationDialog(
                LilaCopy.localized("移除订阅来源？", "Remove subscription source?"),
                isPresented: $confirmsRemoval, titleVisibility: .visible
            ) {
                Button(LilaCopy.localized("转为本地节点", "Keep as local nodes"), role: .destructive) {
                    save(confirmsSourceRemoval: true)
                }
            } message: {
                Text(LilaCopy.localized("保留当前节点，移除来源、自动更新和流量信息。",
                                        "Keep the nodes and remove the source, auto-refresh and usage information."))
            }
            .onChange(of: model.lastSuccessfulOperationID) { _, id in
                if let submitted, id == submitted { dismiss() }
            }
            .modifier(HubFeedback(model: model))
        }
    }

    private func save(confirmsSourceRemoval: Bool = false) {
        submitted = model.saveSubscription(
            id: subscription.id, name: name, source: source, userAgent: userAgent,
            enabled: enabled, interval: interval == 0 ? nil : interval, confirmsSourceRemoval: confirmsSourceRemoval
        )
    }

    private func quotaText(_ value: UInt64?) -> String {
        value.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .file) } ?? hubText("未知", "Unknown")
    }
}
