// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI
import UIKit

struct NetworkHubSubscriptionsView: View {
    let model: NetworkHubModel
    @State private var edit: HubSubscription?
    @State private var showsImport = false
    @State private var remove: UUID?

    var body: some View {
        List {
            if let overview = model.overview {
                if overview.subscriptions == 0 {
                    ContentUnavailableView {
                        Label(hubText("暂无订阅", "No subscriptions"), systemImage: "tray")
                    } description: {
                        Text(hubText("使用添加按钮导入 URL、节点或本地文件。", "Add a URL, node link, or local file."))
                    } actions: {
                        Button { showsImport = true } label: {
                            Label(LilaCopy.localized("添加订阅", "Add subscription"), systemImage: "plus")
                                .labelStyle(.titleAndIcon)
                                .font(.headline)
                                .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(LilaColors.brand)
                        .disabled(model.busy)
                        .accessibilityIdentifier("network-empty-add")
                    }
                } else {
                    refreshSection(overview)
                    Section(hubText("我的订阅", "Subscriptions")) {
                        ForEach(model.library.subscriptions) { subscription in
                            subscriptionButton(subscription)
                        }
                    }
                }
                NetworkHubQuotaReminderControl(model: model)
            } else {
                HubLibraryLoading(model: model)
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .accessibilityIdentifier("network-subscriptions")
        .navigationTitle(hubText("我的订阅", "Subscriptions"))
        .refreshable { await model.refreshAndWait() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(hubText("全部更新", "Refresh all"), systemImage: "arrow.clockwise") { model.updateAll() }
                    .disabled(model.busy || (model.overview?.enabledSources ?? 0) == 0)
                    .accessibilityIdentifier("network-refresh-all")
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

    private func refreshSection(_ overview: HubLibraryOverview) -> some View {
        let failed = model.failedSubscriptionIDs.count
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                if let summary = model.refreshSummary, summary.total > 0 {
                    Label(summary.title, systemImage: symbol(for: summary.outcome))
                        .font(.headline)
                        .accessibilityIdentifier("network-refresh-result")
                    Text(summary.details).font(.subheadline).monospacedDigit()
                    HubFact(LilaCopy.localized("完成时间", "Finished"),
                            summary.finishedAt.formatted(date: .abbreviated, time: .standard))
                        .font(.footnote)
                } else {
                    HubFact(LilaCopy.localized("可刷新订阅", "Refreshable subscriptions"),
                            overview.enabledSources.formatted())
                    if let date = overview.lastSuccessfulRefresh {
                        HubFact(hubText("上次成功更新", "Last successful refresh"),
                                date.formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote)
                    }
                }
                if failed > 0 {
                    Text(LilaCopy.localized("更新失败的订阅仍保留原有节点和设置。", "Failed subscriptions keep their previous nodes and settings."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                } else if overview.enabledSources == 0 {
                    Text(LilaCopy.localized("本地节点和已停用的订阅不会更新。", "Local nodes and disabled subscriptions are skipped."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
            .padding(.vertical, 6)
            if failed > 0 {
                Button(LilaCopy.localized("仅重试失败项", "Retry failed only") + " · \(failed)", systemImage: "arrow.clockwise") {
                    model.retryFailedSubscriptions()
                }
                .frame(minHeight: 44)
                .disabled(model.busy)
                .accessibilityIdentifier("network-refresh-retry")
            }
        }
        .listRowBackground(LilaColors.secondarySurface)
    }

    private func symbol(for outcome: HubRefreshSummary.Outcome) -> String {
        switch outcome {
        case .success: "checkmark.circle"
        case .partial, .failed: "exclamationmark.triangle"
        case .cancelled: "stop.circle"
        case .empty: "tray"
        }
    }

    private func subscriptionButton(_ subscription: HubSubscription) -> some View {
        Button { edit = subscription } label: { row(subscription) }
            .foregroundStyle(.primary)
            .swipeActions(allowsFullSwipe: false) {
                if !subscription.isPresetFreeSubscription {
                    Button(role: .destructive) { remove = subscription.id } label: {
                        Label(hubText("删除", "Delete"), systemImage: "trash")
                    }
                }
                if subscription.enabled && subscription.source != nil {
                    Button { model.updateSubscription(subscription.id) } label: {
                        Label(hubText("更新", "Refresh"), systemImage: "arrow.clockwise")
                    }.tint(LilaColors.brand)
                }
                if let source = subscription.source, !subscription.isPresetFreeSubscription {
                    Button {
                        UIPasteboard.general.string = source.absoluteString
                        model.notice = hubText("已复制订阅链接（https 原始地址）", "Subscription link copied (original https address)")
                    } label: {
                        Label(hubText("复制订阅链接（https）", "Copy subscription link (https)"), systemImage: "doc.on.doc")
                    }
                    Button {
                        UIPasteboard.general.string = HubShareLink.subLink(for: source)
                        model.notice = hubText("已复制订阅链接（sub:// 小火箭格式）", "Subscription link copied (sub://, Shadowrocket format)")
                    } label: {
                        Label(hubText("复制订阅链接（sub://）", "Copy subscription link (sub://)"), systemImage: "doc.on.doc.fill")
                    }
                }
            }
            .disabled(model.busy)
    }

    private func row(_ subscription: HubSubscription) -> some View {
        // The summary is assembled in plain statements, outside
        // the ViewBuilder below: inside a result builder, an `if`
        // whose branch only mutates a local yields a `()` branch
        // result, which cannot conform to View — the build #32
        // failure ("Type '()' cannot conform to 'View'"). The
        // stepped concatenation itself is a6ec538's fix for the
        // type-check timeout and is kept verbatim; only its
        // location moves out of the builder.
        let origin = subscription.source == nil ? LilaCopy.localized("本地", "Local") : "HTTPS"
        var summary = origin
        if subscription.isPresetFreeSubscription {
            summary += " · " + hubText("内置", "Built-in")
        }
        summary += " · \(subscription.nodes.count) "
        summary += hubText("个节点", "nodes", localizationKey: "Network Node Count Unit")
        if !subscription.enabled {
            summary += " · " + hubText("已停用", "Disabled")
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(subscription.name).font(.headline).privacySensitive()
            Text(summary)
                .foregroundStyle(LilaColors.muted)
            if subscription.source != nil {
                if subscription.quota.hasAnyData {
                    let quota = subscription.quota
                    if let used = quota.used {
                        var usedText = bytes(used)
                        if let fraction = quota.usedFraction {
                            usedText += " · " + fraction.formatted(.percent.precision(.fractionLength(0)))
                        }
                        HubFact(hubText("已用流量", "Used"), usedText)
                    }
                    if quota.total != nil {
                        HubFact(hubText("总流量", "Total"), bytes(quota.total))
                    }
                    HubFact(hubText("剩余流量", "Remaining"), bytes(quota.remaining))
                    HubFact(hubText("到期时间", "Expires"),
                            quota.expiration?.formatted(date: .abbreviated, time: .omitted) ?? unknown)
                    ForEach(Array(quota.alerts(at: Date()).enumerated()), id: \.offset) { _, alert in
                        switch alert {
                        case .expired:
                            Label(hubText("已过期", "Expired"), systemImage: "calendar.badge.exclamationmark")
                                .font(.footnote.bold()).foregroundStyle(.red)
                        case let .expiringSoon(days):
                            Label(hubText("即将到期 · 剩 \(days) 天", "Expiring soon · \(days) days left"),
                                  systemImage: "calendar.badge.exclamationmark")
                                .font(.footnote.bold()).foregroundStyle(.orange)
                        case let .dataNearlyExhausted(fraction):
                            Label(hubText("流量即将用尽 · 已用 " + fraction.formatted(.percent.precision(.fractionLength(0))),
                                          "Data nearly exhausted · " + fraction.formatted(.percent.precision(.fractionLength(0))) + " used"),
                                  systemImage: "exclamationmark.circle")
                                .font(.footnote.bold()).foregroundStyle(.orange)
                        }
                    }
                } else {
                    Text(hubText("订阅未提供流量信息", "This subscription provides no usage information"))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                if let updated = subscription.updated {
                    HubFact(hubText("上次成功更新", "Last successful refresh"),
                            updated.formatted(date: .abbreviated, time: .shortened))
                }
                if let reason = model.failureMessage(for: subscription) {
                    if let attempted = subscription.lastAttempt, subscription.updated.map({ $0 < attempted }) ?? true {
                        HubFact(LilaCopy.localized("上次失败", "Last failure"),
                                attempted.formatted(date: .abbreviated, time: .shortened))
                    }
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.footnote.bold()).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 6)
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
    @State private var confirmsQR = false
    @State private var showsQR = false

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
                    TextField("https://", text: $source)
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
                    // QR export of the saved subscription source: the
                    // payload is the original https address the import
                    // pipeline accepts back. Over-capacity links are
                    // named and offered as text, never truncated.
                    Section(hubText("导出", "Export")) {
                        switch HubQRExport.payload(for: subscription) {
                        case .link:
                            Button(hubText("导出二维码", "Export QR code"), systemImage: "qrcode") {
                                confirmsQR = true
                            }
                            Text(hubText("二维码内容是已保存的订阅地址原文，扫码即可导回紫序。",
                                         "The QR code carries the saved subscription address itself; scanning it imports the subscription back into LilaShift."))
                                .font(.footnote).foregroundStyle(LilaColors.muted)
                        case let .tooLong(link, bytes):
                            Text(hubText("订阅地址共 \(bytes) 字节，超过二维码容量上限 \(HubQRExport.byteCapacity) 字节，无法生成完整二维码（不会截断）。请改用文本分享。",
                                         "The subscription address is \(bytes) bytes, over the \(HubQRExport.byteCapacity)-byte QR capacity, so no complete QR code can be generated (nothing is truncated). Use text sharing instead."))
                                .font(.footnote).foregroundStyle(LilaColors.muted)
                            ShareLink(item: link) {
                                Label(hubText("分享订阅地址文本", "Share subscription address as text"), systemImage: "square.and.arrow.up")
                            }
                        case .notExpressible:
                            Text(hubText("此订阅没有可导出的远程地址。", "This subscription has no remote address to export."))
                                .font(.footnote).foregroundStyle(LilaColors.muted)
                        }
                    }
                    Section(hubText("服务端流量数据", "Provider usage")) {
                        LabeledContent(hubText("上传", "Upload"), value: quotaText(subscription.quota.upload))
                        LabeledContent(hubText("下载", "Download"), value: quotaText(subscription.quota.download))
                        LabeledContent(hubText("配额", "Allowance"), value: quotaText(subscription.quota.total))
                        LabeledContent(hubText("到期时间", "Expires"),
                                       value: subscription.quota.expiration?.formatted(date: .abbreviated, time: .omitted)
                                           ?? hubText("未知", "Unknown"))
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
            .confirmationDialog(
                LilaCopy.localized("订阅地址可能包含访问令牌", "The subscription address may contain an access token"),
                isPresented: $confirmsQR, titleVisibility: .visible
            ) {
                Button(hubText("显示订阅二维码", "Show subscription QR code")) { showsQR = true }
            } message: {
                Text(LilaCopy.localized("请确保周围的人无法拍摄或扫描此码。", "Anyone who can scan the code can read the configuration."))
            }
            .sheet(isPresented: $showsQR) {
                if case let .link(link) = HubQRExport.payload(for: subscription) {
                    NetworkHubQRCodeSheet(payload: link,
                                          title: hubText("订阅二维码", "Subscription QR code"),
                                          warning: hubText("此二维码包含订阅地址（可能含访问令牌）。", "This QR code contains the subscription address (which may include an access token)."))
                }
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
