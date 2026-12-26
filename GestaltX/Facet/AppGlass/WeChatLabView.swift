// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatLabView.swift
//  微信实验室 page: grouped experiment switches with per-feature
//  backup/restore, restore-all, and config export/import.
//  The manifest is built in (see WeChatLab.swift); no unsigned
//  remote manifest is fetched.

import Combine
import SwiftUI
import UIKit

@MainActor
final class WeChatLabModel: ObservableObject {
    @Published private(set) var statuses: [String: WeChatLabFeatureStatus] = [:]
    @Published private(set) var busy = false
    @Published var alertMessage: String?
    @Published var lockAfterEnable = false

    func refresh() {
        run { try WeChatLabStore.statuses() } apply: { self.statuses = $0 }
    }

    func setEnabled(_ feature: WeChatLabFeature, _ enabled: Bool) {
        let lock = lockAfterEnable
        run { try WeChatLabStore.setEnabled(feature, enabled: enabled, lockAfterEnable: lock) }
            apply: { status in
                self.statuses[feature.id] = status
                self.alertMessage = enabled
                    ? LilaCopy.localized("已写入。彻底退出微信后重新打开查看效果。",
                                         "Written. Fully quit WeChat, then reopen it.")
                    : LilaCopy.localized("已关闭并还原。彻底退出微信后重新打开查看效果。",
                                         "Turned off and restored. Fully quit WeChat, then reopen it.")
            }
    }

    func restoreAll() {
        run { try WeChatLabStore.restoreAll() } apply: { count in
            self.alertMessage = LilaCopy.localized(
                "已还原 \(count) 份实验开关备份。彻底退出微信后重新打开查看效果。",
                "Restored \(count) experiment backup(s). Fully quit WeChat, then reopen it.")
            self.refresh()
        }
    }

    func exportConfig() {
        run { try WeChatLabStore.currentConfig().encodedBase64() } apply: { text in
            UIPasteboard.general.string = text
            self.alertMessage = LilaCopy.localized(
                "当前已开启的实验配置已复制到剪贴板（Base64）。",
                "The currently enabled experiment config was copied (Base64).")
        }
    }

    func importConfig(_ text: String) {
        run {
            let config = try WeChatLabConfig.decode(text)
            return try WeChatLabStore.applyConfig(config)
        } apply: { unknown in
            self.alertMessage = unknown.isEmpty
                ? LilaCopy.localized("配置已导入并写入。彻底退出微信后重新打开查看效果。",
                                     "Config imported and written. Fully quit WeChat, then reopen it.")
                : LilaCopy.localized(
                    "配置已导入；以下未知开关未写入：\(unknown.joined(separator: ", "))",
                    "Config imported; unknown switches were not written: \(unknown.joined(separator: ", "))")
            self.refresh()
        }
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                                  apply: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            // Deadline (60000017): every WeChat Lab operation
            // waits through here, so the page gets the same
            // overall deadline as the other channel pages.
            let result: Result<T, Error> = await WorkDeadline.run(
                stage: LilaCopy.localized("微信实验室操作", "WeChat Lab operation"),
                seconds: 60, work)
            busy = false
            switch result {
            case .success(let value): apply(value)
            case .failure(let error):
                alertMessage = LilaCopy.localized("操作失败：", "Failed: ")
                    + error.localizedDescription
            }
        }
    }
}

struct WeChatLabView: View {
    @StateObject private var model = WeChatLabModel()
    @State private var pending: (feature: WeChatLabFeature, enabled: Bool)?
    @State private var confirmsRestoreAll = false
    @State private var importText = ""
    @State private var showsImport = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                header
                ForEach(WeChatLabCatalog.categories) { category in
                    categorySection(category)
                }
                configSection
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("微信实验室", "WeChat Lab"))
        .navigationBarTitleDisplayMode(.inline)
        .task { model.refresh() }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .confirmationDialog(
            LilaCopy.localized("请先彻底退出微信", "Fully quit WeChat first"),
            isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending {
                Button(pending.enabled
                       ? LilaCopy.localized("确认开启", "Turn on")
                       : LilaCopy.localized("确认关闭并还原", "Turn off and restore")) {
                    let action = pending
                    self.pending = nil
                    model.setEnabled(action.feature, action.enabled)
                }
                Button(L("Cancel"), role: .cancel) { self.pending = nil }
            }
        } message: {
            Text(LilaCopy.localized(
                "在多任务界面上滑彻底退出微信后再确认。微信运行中写入可能被同步覆盖。首次写入前会备份每个开关的原始状态，可一键还原。",
                "Swipe WeChat away in the app switcher, then confirm. Writing while it runs can be overwritten. Original states are backed up before the first write."))
        }
        .confirmationDialog(
            LilaCopy.localized("还原全部实验开关？", "Restore all experiment switches?"),
            isPresented: $confirmsRestoreAll, titleVisibility: .visible
        ) {
            Button(LilaCopy.localized("确认全部还原", "Restore all"), role: .destructive) {
                model.restoreAll()
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized(
                "把所有已备份的微信实验开关还原到首次写入前的状态。请先彻底退出微信。",
                "Restores every backed-up WeChat experiment switch to its pre-write state. Fully quit WeChat first."))
        }
        .sheet(isPresented: $showsImport) {
            NavigationStack {
                Form {
                    Section(LilaCopy.localized("粘贴配置（JSON 或 Base64）",
                                               "Paste config (JSON or Base64)")) {
                        TextEditor(text: $importText)
                            .frame(minHeight: 160)
                            .font(.caption.monospaced())
                    }
                }
                .navigationTitle(LilaCopy.localized("导入配置", "Import Config"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Cancel")) { showsImport = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(LilaCopy.localized("导入并写入", "Import and write")) {
                            showsImport = false
                            model.importConfig(importText)
                        }
                        .disabled(importText.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(LilaCopy.localized(
                "微信灰度实验开关分组：不注入、不重签微信，改微信本地实验缓存。需要 令牌通道；写入前请彻底退出微信。开关清单内置于紫序，不拉取未签名的远程清单。",
                "Grouped WeChat experiment switches: no injection and no re-signing; writes WeChat's local experiment cache. Needs the token channel; fully quit WeChat first. The manifest is built in; no unsigned remote manifest is fetched."))
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
            Toggle(LilaCopy.localized("开启后锁定缓存（不推荐）",
                                      "Lock cache after enabling (not recommended)"),
                   isOn: $model.lockAfterEnable)
                .font(.subheadline)
            HStack(spacing: LilaSpacing.medium) {
                Button {
                    model.refresh()
                } label: {
                    Label(LilaCopy.localized("检查状态", "Check status"),
                          systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    confirmsRestoreAll = true
                } label: {
                    Label(LilaCopy.localized("全部还原", "Restore all"),
                          systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
            }
            .disabled(model.busy)
            if model.busy { ProgressView() }
        }
    }

    @ViewBuilder
    private func categorySection(_ category: WeChatLabCategory) -> some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            Label(category.title, systemImage: category.symbol)
                .font(.headline)
                .foregroundStyle(LilaColors.ink)
            ForEach(WeChatLabCatalog.features(in: category.id)) { feature in
                featureCard(feature)
            }
        }
    }

    private func featureCard(_ feature: WeChatLabFeature) -> some View {
        let status = model.statuses[feature.id]
        return LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                HStack(alignment: .firstTextBaseline) {
                    Text(feature.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LilaColors.ink)
                    Spacer()
                    Text(statusText(status))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(status?.isOn == true
                                         ? LilaColors.brand : LilaColors.muted)
                }
                if !feature.summary.isEmpty {
                    Text(feature.summary)
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                Text(feature.keys.map(\.key).joined(separator: ", "))
                    .font(.caption2.monospaced())
                    .foregroundStyle(LilaColors.muted)
                HStack(spacing: LilaSpacing.medium) {
                    Button(LilaCopy.localized("开启", "Turn on")) {
                        pending = (feature, true)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || status?.isOn == true)
                    Button(LilaCopy.localized("关闭并还原", "Turn off and restore")) {
                        pending = (feature, false)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.busy || (status?.onAccounts ?? 0) == 0
                              && status?.hasBackup != true)
                }
            }
        }
        .accessibilityIdentifier("wechat-lab.\(feature.id)")
    }

    private func statusText(_ status: WeChatLabFeatureStatus?) -> String {
        guard let status else {
            return LilaCopy.localized("未检查", "Not checked")
        }
        if status.isOn {
            return LilaCopy.localized("已开启（\(status.onAccounts)/\(status.totalAccounts) 账号）",
                                      "On (\(status.onAccounts)/\(status.totalAccounts) accounts)")
        }
        if status.isPartial {
            return LilaCopy.localized("部分开启（\(status.onAccounts)/\(status.totalAccounts) 账号）",
                                      "Partial (\(status.onAccounts)/\(status.totalAccounts) accounts)")
        }
        return LilaCopy.localized("未开启", "Off")
    }

    private var configSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(LilaCopy.localized("配置导入 / 导出", "Config Import / Export"))
                    .font(.headline)
                    .foregroundStyle(LilaColors.ink)
                Text(LilaCopy.localized(
                    "导出当前已开启的实验配置到剪贴板；导入时只写入清单内已知的开关，未知开关会明确列出且不写入。",
                    "Export the enabled experiments to the clipboard. Import writes only catalog-known switches; unknown ones are listed and skipped."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                HStack(spacing: LilaSpacing.medium) {
                    Button(LilaCopy.localized("导出到剪贴板", "Export to clipboard")) {
                        model.exportConfig()
                    }
                    .buttonStyle(.bordered)
                    Button(LilaCopy.localized("导入配置", "Import config")) {
                        importText = ""
                        showsImport = true
                    }
                    .buttonStyle(.bordered)
                }
                .disabled(model.busy)
            }
        }
    }
}
