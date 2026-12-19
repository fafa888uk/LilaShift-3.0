// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassView.swift
//  "WeChat Liquid Glass" home entry and the extensible multi-app
//  list. Native-token styling only (LilaColors / LilaSpacing /
//  LilaGlassCard, which the Native design pass maps 1:1); no
//  hard-coded palette. The page is hosted by FacetToolHost, so the
//  hotd0g availability gate and blobswap token import come from
//  the existing Facet module unchanged.
//

import Combine
import SwiftUI

@MainActor
final class AppGlassModel: ObservableObject {
    @Published private(set) var statuses: [String: AppGlassStatus] = [:]
    @Published private(set) var busyID: String?
    @Published var alertMessage: String?
    @Published var lockWeChatCache = false
    @Published var probeReport: String?

    func status(for target: AppGlassTarget) -> AppGlassStatus? {
        statuses[target.id]
    }

    func check(_ target: AppGlassTarget) {
        run(target) {
            switch target.id {
            case AppGlassCatalog.wechat.id: return try AppGlassStore.weChatStatus()
            case AppGlassCatalog.qq.id: return try AppGlassStore.qqStatus()
            case AppGlassCatalog.taobao.id: return try AppGlassStore.taobaoStatus()
            case AppGlassCatalog.xhs.id: return try AppGlassStore.xhsStatus()
            case AppGlassCatalog.bilibili.id: return try AppGlassStore.bilibiliStatus()
            case AppGlassCatalog.weibo.id: return try AppGlassStore.weiboStatus()
            case AppGlassCatalog.x.id: return try AppGlassStore.xStatus()
            case AppGlassCatalog.wecom.id: return try AppGlassStore.weComStatus()
            default: return AppGlassStatus(accounts: [])
            }
        }
    }

    func setEnabled(_ target: AppGlassTarget, _ enabled: Bool) {
        let lock = lockWeChatCache
        run(target) {
            let status: AppGlassStatus
            switch target.id {
            case AppGlassCatalog.wechat.id:
                status = try AppGlassStore.setWeChatEnabled(enabled, lockAfterEnable: lock)
            case AppGlassCatalog.qq.id:
                status = try AppGlassStore.setQQEnabled(enabled)
            case AppGlassCatalog.taobao.id:
                status = try AppGlassStore.setTaobaoEnabled(enabled)
            case AppGlassCatalog.xhs.id:
                status = try AppGlassStore.setXHSEnabled(enabled)
            case AppGlassCatalog.bilibili.id:
                status = try AppGlassStore.setBilibiliEnabled(enabled)
            case AppGlassCatalog.weibo.id:
                status = try AppGlassStore.setWeiboEnabled(enabled)
            case AppGlassCatalog.x.id:
                status = try AppGlassStore.setXEnabled(enabled)
            case AppGlassCatalog.wecom.id:
                status = try AppGlassStore.setWeComEnabled(enabled)
            default:
                status = AppGlassStatus(accounts: [])
            }
            return status
        } onSuccess: { [weak self] _ in
            self?.alertMessage = enabled
                ? L("Written. Fully quit the app, then reopen it to see Liquid Glass.")
                : L("Turned off. Fully quit the app, then reopen it.")
        }
    }

    func probeDouyin() {
        guard busyID == nil else { return }
        busyID = AppGlassCatalog.douyin.id
        Task {
            let result: Result<String, Error> =
                await Task.detached(priority: .userInitiated) {
                    do { return .success(try AppGlassStore.probeDouyin()) }
                    catch { return .failure(error) }
                }.value
            busyID = nil
            switch result {
            case .success(let report): probeReport = report
            case .failure(let error):
                alertMessage = LilaCopy.localized("操作失败：", "Failed: ") + error.localizedDescription
            }
        }
    }

    func restore(_ target: AppGlassTarget) {
        run(target) {
            switch target.id {
            case AppGlassCatalog.wechat.id: return try AppGlassStore.restoreWeChat()
            case AppGlassCatalog.qq.id: return try AppGlassStore.restoreQQ()
            case AppGlassCatalog.taobao.id: return try AppGlassStore.restoreTaobao()
            case AppGlassCatalog.xhs.id: return try AppGlassStore.restoreXHS()
            case AppGlassCatalog.bilibili.id: return try AppGlassStore.restoreBilibili()
            case AppGlassCatalog.weibo.id: return try AppGlassStore.restoreWeibo()
            case AppGlassCatalog.x.id: return try AppGlassStore.restoreX()
            case AppGlassCatalog.wecom.id: return try AppGlassStore.restoreWeCom()
            default: return AppGlassStatus(accounts: [])
            }
        } onSuccess: { [weak self] _ in
            self?.alertMessage = L("Restored to the original state. Fully quit the app, then reopen it.")
        }
    }

    private func run(_ target: AppGlassTarget,
                     work: @escaping @Sendable () throws -> AppGlassStatus,
                     onSuccess: ((AppGlassStatus) -> Void)? = nil) {
        guard busyID == nil else { return }
        busyID = target.id
        Task {
            let result: Result<AppGlassStatus, Error> =
                await Task.detached(priority: .userInitiated) {
                    do { return .success(try work()) }
                    catch { return .failure(error) }
                }.value
            busyID = nil
            switch result {
            case .success(let status):
                statuses[target.id] = status
                FacetLog.shared.append(
                    "[app-glass] \(target.id): \(status.accounts.count) account(s), on=\(status.anyOn)")
                onSuccess?(status)
            case .failure(let error):
                alertMessage = L("Failed:") + " " + error.localizedDescription
                FacetLog.shared.append(
                    "[app-glass] \(target.id) failed: \(error.localizedDescription)")
            }
        }
    }
}

struct AppGlassView: View {
    @StateObject private var model = AppGlassModel()
    @EnvironmentObject private var module: FacetModuleModel
    @State private var showTokenImport = false
    @State private var pendingAction: PendingAction?

    private struct PendingAction: Identifiable {
        let id = UUID()
        let target: AppGlassTarget
        let kind: Kind
        enum Kind { case enable, disable, restore }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                header
                ForEach(AppGlassCatalog.all) { target in
                    card(for: target)
                }
                tokenSection
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("应用液态玻璃", "App Liquid Glass"))
        .navigationBarTitleDisplayMode(.inline)
        .task { model.check(AppGlassCatalog.wechat) }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .confirmationDialog(
            L("Fully quit the app first"),
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pendingAction {
                Button(confirmTitle(for: pendingAction)) {
                    let action = pendingAction
                    self.pendingAction = nil
                    perform(action)
                }
                Button(L("Cancel"), role: .cancel) { self.pendingAction = nil }
            }
        } message: {
            Text(L("Swipe the app away in the app switcher so it is fully quit, then confirm. Writing while it is running can be overwritten when it syncs. The original state is backed up before the first write."))
        }
        .sheet(isPresented: $showTokenImport) {
            FacetTokenImportView()
                .environmentObject(module)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(L("Turn on the Liquid Glass interface inside WeChat and other apps, by writing each app's own local experiment switch. No injection and no re-signing of the target app."))
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
            Text(L("Needs the hotd0g access channel; if this iOS version has patched it, this page explains why it is unavailable."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
        }
    }

    @ViewBuilder
    private func card(for target: AppGlassTarget) -> some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                HStack(spacing: LilaSpacing.medium) {
                    Image(systemName: target.symbol)
                        .font(.title3)
                        .foregroundStyle(LilaColors.brand)
                        .frame(width: LilaSpacing.minTapTarget,
                               height: LilaSpacing.minTapTarget)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(target.name))
                            .font(.headline)
                            .foregroundStyle(LilaColors.ink)
                        Text(target.bundleID)
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                    }
                    Spacer()
                    statusBadge(for: target)
                }

                Text(target.keySummary)
                    .font(.caption.monospaced())
                    .foregroundStyle(LilaColors.muted)
                Text(target.pathSummary)
                    .font(.caption.monospaced())
                    .foregroundStyle(LilaColors.muted)

                if target.support == .writable {
                    accountRows(for: target)
                    if target.id == AppGlassCatalog.wechat.id {
                        Toggle(L("Lock cache after enabling (not recommended)"),
                               isOn: $model.lockWeChatCache)
                            .font(.subheadline)
                        Text(L("Off by default: a locked cache can make WeChat ignore the switch. Enable, fully quit WeChat, then reopen it."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                    }
                    actionRow(for: target)
                } else if target.id == AppGlassCatalog.douyin.id {
                    Text(L("No verified Douyin switch yet (upstream covers TikTok, not Douyin). Run the read-only probe first; nothing is written."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                    Button(L("Probe Douyin (read-only)")) { model.probeDouyin() }
                        .buttonStyle(.bordered)
                        .disabled(model.busyID != nil)
                    if let report = model.probeReport {
                        Text(report)
                            .font(.caption.monospaced())
                            .foregroundStyle(LilaColors.muted)
                            .textSelection(.enabled)
                    }
                } else {
                    Text(L("Catalogued with its verified switch; the writer for this app is not in LilaShift yet, so there is no toggle here."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
            }
        }
        .accessibilityIdentifier("app-glass.\(target.id)")
    }

    @ViewBuilder
    private func statusBadge(for target: AppGlassTarget) -> some View {
        if model.busyID == target.id {
            ProgressView()
        } else if target.support == .catalogOnly {
            Text(L("Catalogued"))
                .font(.caption.bold())
                .foregroundStyle(LilaColors.muted)
        } else if let status = model.status(for: target) {
            Text(status.anyOn ? L("On") : L("Off"))
                .font(.caption.bold())
                .foregroundStyle(status.anyOn ? LilaColors.success : LilaColors.muted)
        } else {
            Text(L("Not Checked"))
                .font(.caption.bold())
                .foregroundStyle(LilaColors.muted)
        }
    }

    @ViewBuilder
    private func accountRows(for target: AppGlassTarget) -> some View {
        if let status = model.status(for: target) {
            ForEach(status.accounts) { account in
                HStack(spacing: LilaSpacing.small) {
                    Image(systemName: account.isOn
                          ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(account.isOn
                                         ? LilaColors.success : LilaColors.muted)
                    Text(account.isOn ? L("Liquid Glass is on") : L("Liquid Glass is off"))
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.ink)
                    if account.locked {
                        Text(L("Cache locked"))
                            .font(.caption)
                            .foregroundStyle(LilaColors.warning)
                    }
                    Spacer()
                    if let label = account.label {
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
            }
        }
    }

    private func actionRow(for target: AppGlassTarget) -> some View {
        let busy = model.busyID != nil
        let status = model.status(for: target)
        return HStack(spacing: LilaSpacing.small) {
            Button(L("Check Status")) { model.check(target) }
                .buttonStyle(.bordered)
                .disabled(busy)
            Button(L("Enable")) {
                pendingAction = PendingAction(target: target, kind: .enable)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
            Button(L("Disable")) {
                pendingAction = PendingAction(target: target, kind: .disable)
            }
            .buttonStyle(.bordered)
            .disabled(busy)
            Button(L("Restore")) {
                pendingAction = PendingAction(target: target, kind: .restore)
            }
            .buttonStyle(.bordered)
            .disabled(busy || !(status?.accounts.contains { $0.hasBackup } ?? false))
        }
        .font(.subheadline)
    }

    private var tokenSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(L("Access token"))
                    .font(.headline)
                    .foregroundStyle(LilaColors.ink)
                Text(L("If writes fail with an access error, this build's certificate may not be accepted by the helper service. Paste a blobswap sandbox token instead — that works with any certificate."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Button(L("Paste Sandbox Token (blobswap)")) {
                    showTokenImport = true
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func confirmTitle(for action: PendingAction) -> String {
        switch action.kind {
        case .enable: return L("I quit it — Enable")
        case .disable: return L("I quit it — Disable")
        case .restore: return L("I quit it — Restore")
        }
    }

    private func perform(_ action: PendingAction) {
        switch action.kind {
        case .enable: model.setEnabled(action.target, true)
        case .disable: model.setEnabled(action.target, false)
        case .restore: model.restore(action.target)
        }
    }
}
