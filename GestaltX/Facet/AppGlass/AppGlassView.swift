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
    /// Default ON since the 2026-12-26 write-set audit: upstream
    /// locks the experiment cache unconditionally after a
    /// successful enable, and the old opt-in default let WeChat
    /// overwrite the value on its next refresh ("opened, then
    /// silently gone"). The toggle stays as an escape hatch for
    /// devices where a locked cache misbehaves.
    @Published var lockWeChatCache = true
    @Published var probeReport: String?
    @Published private(set) var batchReport: String?
    @Published private(set) var batchBusy = false
    @Published private(set) var completed = 0
    @Published private(set) var builds: [String: String] = [:]
    private var batchToken = UUID()
    private var scan: Task<Void, Never>?
    @Published private(set) var scanningName: String?
    @Published private(set) var failedIDs = Set<String>()
    @Published private(set) var scanCount = 0
    /// True once any status check in this session really read
    /// a target's state: the measured proof that the file
    /// channel works on this device, whatever the build table
    /// infers. The view's write gating keys on it.
    @Published private(set) var channelProven = false

    func cancelScan() {
        guard let scan else { return } // Never interrupt a restore.
        batchToken = UUID()
        scan.cancel()
        self.scan = nil
        batchBusy = false
        scanningName = nil
        batchReport = LilaCopy.localized("已停止 · 检查了 \(completed)/\(scanCount) 项，未检查的项目保持原状。",
                                         "Stopped after \(completed)/\(scanCount). Remaining items were untouched.")
    }

    func readCachedBuilds() async {
        let result = await Task.detached(priority: .utility) { () -> [String: String] in
            let generations = SharedApplicationInventory.shared.cachedGenerations()
            var found: [String: String] = [:]
            for app in AppGlassCatalog.all {
                guard let parts = generations[app.bundleID]?.components(separatedBy: "|"),
                      parts.count == 3, !parts[1].isEmpty, parts[1].count <= 32,
                      parts[1].allSatisfy({ $0.isNumber || $0 == "." }) else { continue }
                found[app.id] = parts[1]
            }
            return found
        }.value
        if !Task.isCancelled { builds = result }
    }

    func batchCheck(retryFailures: Bool = false) {
        guard busyID == nil, !batchBusy else { return }
        let targets = AppGlassBatch.targets.filter { !retryFailures || failedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        let token = UUID()
        batchToken = token
        completed = 0
        scanCount = targets.count
        batchBusy = true
        batchReport = nil
        if !retryFailures { failedIDs.removeAll() }
        scan = Task { [weak self] in
            // Up to three reads in flight (the read-slot limit): one
            // slow app used to hold up every row behind it in list
            // order, which read as a hang around the middle of the
            // list. Progress now lands as each read finishes; the
            // summary keeps the original target order.
            var byIndex: [Int: AppGlassBatchEntry] = [:]
            var next = 0
            await withTaskGroup(of: (Int, AppGlassBatchEntry).self) { group in
                while next < targets.count, next < 3 {
                    let index = next
                    next += 1
                    let target = targets[index]
                    self?.scanningName = L(target.name)
                    group.addTask { (index, await AppGlassBatch.readEntry(target)) }
                }
                for await (index, entry) in group {
                    guard !Task.isCancelled, let self, self.batchToken == token else {
                        group.cancelAll()
                        return
                    }
                    byIndex[index] = entry
                    let target = targets[index]
                    self.statuses[target.id] = entry.status
                    if entry.failed { self.failedIDs.insert(target.id) }
                    else { self.failedIDs.remove(target.id); self.channelProven = true }
                    self.completed = byIndex.count
                    if next < targets.count {
                        let launch = next
                        next += 1
                        let target = targets[launch]
                        self.scanningName = L(target.name)
                        group.addTask { (launch, await AppGlassBatch.readEntry(target)) }
                    }
                }
            }
            guard !Task.isCancelled, let self, self.batchToken == token else { return }
            self.scan = nil
            self.finishBatch(targets.indices.compactMap { byIndex[$0] }, restore: false)
        }
    }

    func batchRestoreAll() {
        guard busyID == nil, !batchBusy else { return }
        batchBusy = true
        completed = 0
        scanCount = AppGlassBatch.targets.count
        batchReport = nil
        let token = UUID()
        batchToken = token
        let report: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor [weak self] in
                guard let self, self.batchToken == token, self.batchBusy else { return }
                self.completed = max(self.completed, count)
            }
        }
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("批量还原", "Batch restore"), seconds: 90) {
                try AppGlassBatch.withExclusiveAccess { AppGlassBatch.restoreAll(progress: report) }
            }
            guard batchToken == token else { return }
            switch result {
            case .success(let entries):
                for entry in entries { statuses[entry.targetID] = entry.status }
                finishBatch(entries, restore: true)
            case .failure(let error):
                batchBusy = false
                batchReport = error is WorkDeadline.TimeoutError
                    ? LilaCopy.localized("还原未按时返回，结果尚未确认。请等操作结束后重新读取。", "Restore has not returned. Check again when it finishes.")
                    : error.localizedDescription
            }
        }
    }

    private func finishBatch(_ entries: [AppGlassBatchEntry], restore: Bool) {
        scanningName = nil
        completed = entries.count
        batchBusy = false
        let result = LilaOperationState.batch(success: entries.filter(\.succeeded).count,
                                               failed: entries.filter(\.failed).count, restored: restore)
        result.record("page.appGlass")
        batchReport = AppGlassBatch.summaryLines(entries) { id in
            AppGlassCatalog.target(id: id).map { L($0.name) } ?? id
        }.joined(separator: "\n")
    }

    func status(for target: AppGlassTarget) -> AppGlassStatus? {
        statuses[target.id]
    }

    func check(_ target: AppGlassTarget) {
        guard busyID == nil, !batchBusy, target.support == .writable else { return }
        busyID = target.id
        Task {
            let entry = await AppGlassBatch.readEntry(target, seconds: 8)
            busyID = nil
            statuses[target.id] = entry.status
            if let reason = entry.errorMessage {
                failedIDs.insert(target.id)
                alertMessage = reason
            } else { failedIDs.remove(target.id); channelProven = true }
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
            case AppGlassCatalog.bilibiliIntl.id:
                status = try AppGlassStore.setBilibiliIntlEnabled(enabled)
            case AppGlassCatalog.weibo.id:
                status = try AppGlassStore.setWeiboEnabled(enabled)
            case AppGlassCatalog.x.id:
                status = try AppGlassStore.setXEnabled(enabled)
            case AppGlassCatalog.wecom.id:
                status = try AppGlassStore.setWeComEnabled(enabled)
            case AppGlassCatalog.douyin.id:
                status = try AppGlassStore.setDouyinEnabled(enabled)
            case AppGlassCatalog.tiktok.id:
                status = try AppGlassStore.setTikTokEnabled(enabled)
            case AppGlassCatalog.dianping.id:
                status = try AppGlassStore.setDianpingEnabled(enabled)
            case AppGlassCatalog.jd.id:
                status = try AppGlassStore.setJDEnabled(enabled)
            case AppGlassCatalog.facebook.id:
                status = try AppGlassStore.setFacebookEnabled(enabled)
            case AppGlassCatalog.instagram.id:
                status = try AppGlassStore.setInstagramEnabled(enabled)
            case AppGlassCatalog.messenger.id:
                status = try AppGlassStore.setMessengerEnabled(enabled)
            case AppGlassCatalog.youtube.id:
                status = try AppGlassStore.setYouTubeEnabled(enabled)
            default:
                status = AppGlassStatus(accounts: [])
            }
            return status
        } onSuccess: { [weak self] _ in
            self?.alertMessage = enabled
                ? LilaCopy.localized(
                    "已写入并回读确认。彻底退出该应用后重新打开查看界面效果；若界面没有变化，说明该应用当前版本未采用这组配置。",
                    "Written and verified by read-back. Fully quit the app, then reopen it to check the interface; if nothing changes, this app version does not honour this configuration.")
                : L("Turned off. Fully quit the app, then reopen it.")
        }
    }

    /// Separate insert path for accounts the experiment never
    /// reached (the key is absent from the cache entirely). It
    /// does not go through the regular toggle: whole-file backup,
    /// append-only insert, field-by-field read-back verification.
    func insertWeChat() {
        let target = AppGlassCatalog.wechat
        let lock = lockWeChatCache
        var insertFailures: [String] = []
        run(target) {
            let result = try AppGlassStore.insertWeChatLiquidGlass(lockAfterInsert: lock)
            insertFailures = result.failures
            return result.status
        } onSuccess: { [weak self] _ in
            var message = LilaCopy.localized(
                "插入完成。完全退出微信后重新打开查看效果；已有该实验的账号已自动跳过。",
                "Insert finished. Fully quit WeChat, then reopen it. Accounts that already had the experiment were skipped.")
            if !insertFailures.isEmpty {
                message += "\n" + LilaCopy.localized(
                    "另有 \(insertFailures.count) 个账号插入失败：\(insertFailures[0])",
                    "\(insertFailures.count) account(s) failed to insert: \(insertFailures[0])")
            }
            self?.alertMessage = message
        }
    }

    func probeDouyin() {
        guard busyID == nil else { return }
        busyID = AppGlassCatalog.douyin.id
        Task {
            // Deadline (60000020 audit): this entry was the
            // one call site still running on a bare detached
            // task with no overall deadline — the same shape
            // the 60000017 timeout pass eliminated. The
            // serial rocksdb scan gets the same 90-second
            // page deadline as the batch pass; on timeout
            // the page unblocks and reports the stage.
            let result: Result<String, Error> =
                await WorkDeadline.run(
                    stage: LilaCopy.localized(
                        "探查抖音存储", "Probing Douyin storage"),
                    seconds: 90) {
                    try AppGlassStore.probeDouyin()
                }
            busyID = nil
            switch result {
            case .success(let report): probeReport = report
            case .failure(let error):
                alertMessage = LilaCopy.localized("操作失败：", "Failed: ") + error.localizedDescription
            }
        }
    }

    /// Xiaohongshu second profile (global edition): mode 0 writes the
    /// global profile, mode 1 the slab profile. Same target/run
    /// plumbing as the main toggle.
    func setXHSProfile(mode: Int) {
        run(AppGlassCatalog.xhs) {
            try AppGlassStore.setXHSProfileMode(mode)
        } onSuccess: { [weak self] _ in
            self?.alertMessage = LilaCopy.localized("已应用。请彻底退出该应用后重新打开。", "Applied. Fully quit the app, then reopen it.")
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
            case AppGlassCatalog.bilibiliIntl.id: return try AppGlassStore.restoreBilibiliIntl()
            case AppGlassCatalog.weibo.id: return try AppGlassStore.restoreWeibo()
            case AppGlassCatalog.x.id: return try AppGlassStore.restoreX()
            case AppGlassCatalog.wecom.id: return try AppGlassStore.restoreWeCom()
            case AppGlassCatalog.douyin.id: return try AppGlassStore.restoreDouyin()
            case AppGlassCatalog.tiktok.id: return try AppGlassStore.restoreTikTok()
            case AppGlassCatalog.dianping.id: return try AppGlassStore.restoreDianping()
            case AppGlassCatalog.jd.id: return try AppGlassStore.restoreJD()
            case AppGlassCatalog.facebook.id: return try AppGlassStore.restoreFacebook()
            case AppGlassCatalog.instagram.id: return try AppGlassStore.restoreInstagram()
            case AppGlassCatalog.messenger.id: return try AppGlassStore.restoreMessenger()
            case AppGlassCatalog.youtube.id: return try AppGlassStore.restoreYouTube()
            default: return AppGlassStatus(accounts: [])
            }
        } onSuccess: { [weak self] _ in
            self?.alertMessage = L("Restored to the original state. Fully quit the app, then reopen it.")
        }
    }

    private func run(_ target: AppGlassTarget,
                     work: @escaping @Sendable () throws -> AppGlassStatus,
                     onSuccess: ((AppGlassStatus) -> Void)? = nil) {
        guard busyID == nil, !batchBusy else { return }
        busyID = target.id
        Task {
            let result: Result<AppGlassStatus, Error> =
                await WorkDeadline.run(
                    stage: L(target.name), seconds: 60) { try AppGlassBatch.withExclusiveAccess(work) }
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
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AppGlassModel()
    @ObservedObject private var hotUpdate = ProbeHotUpdateStore.shared
    @State private var experimentBusy = false
    @EnvironmentObject private var module: FacetModuleModel
    @State private var showTokenImport = false
    @State private var pendingAction: PendingAction?

    /// The build table lists this build as blocking the legacy
    /// file channel. Write entries stay disabled while that is
    /// the only evidence; a status check that really reads a
    /// target container proves the channel on this device and
    /// re-enables them (the same measured discipline as the
    /// probe page).
    private var buildBlocked: Bool {
        if case .blocked = VersionSentinel.state(forBuild: SystemDeviceIdentitySource().osBuild) { return true }
        return false
    }
    private var supportBlocked: Bool { buildBlocked && !model.channelProven }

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
                batchSection
                xhsProfileSection
                ForEach(AppGlassCatalog.all.filter { $0.support != .unavailable }) { target in
                    card(for: target)
                }
                experimentSection
                tokenSection
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("应用液态玻璃", "App Liquid Glass"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.readCachedBuilds() }
        .onDisappear { model.cancelScan() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.cancelScan() }
        }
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
            Text(L("Needs the token access channel; if this iOS version has patched it, this page explains why it is unavailable."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
            if supportBlocked {
                Text(LilaCopy.localized("本机构建在构建表上封堵了旧文件通道，写入入口已禁用：先对任一应用点「检查状态」，能真实读到该应用状态后写入会放行；读不到时以检查结果为准。",
                                        "This build is listed as blocking the legacy file channel, so the write entries are disabled: tap Check Status on any app first — once a check really reads that app's state the writes unlock; if it cannot read, the check result governs."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.warning)
            }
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
                        if let build = model.builds[target.id] {
                            Text(LilaCopy.localized("上次检测构建号","Last observed build") + " · " + build)
                                .font(.caption).foregroundStyle(.secondary)
                        }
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
                        Toggle(L("Lock cache after enabling"),
                               isOn: $model.lockWeChatCache)
                            .font(.subheadline)
                        Text(L("On by default: without the lock, WeChat rewrites the switch on its next refresh. If WeChat ignores the switch while locked, turn this off and try again."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                        Divider()
                        Text(LilaCopy.localized("未灰度账号插入（实验）", "Insert for Accounts Without the Experiment (Experimental)"))
                            .font(.subheadline.bold())
                        Text(LilaCopy.localized(
                            "如果这个账号从未收到该实验，开关无处可写：插入会在整档备份后，向实验缓存追加一条新条目，并逐字段回读验证；格式对不上会直接拒绝、绝不改动原档案。风险高于普通开关，恢复用上方「恢复」即可。",
                            "If this account never received the experiment, there is no switch to flip: the insert appends one new entry to the experiment cache after a whole-file backup and verifies it field by field. An archive that does not match the expected format is refused untouched. This is riskier than the normal toggle; use Restore above to undo it."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                        Button(LilaCopy.localized("为未灰度账号插入", "Insert for Accounts Without the Experiment")) {
                            model.insertWeChat()
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.busyID != nil || model.batchBusy)
                    }
                    if target.id == AppGlassCatalog.qq.id {
                        Text(LilaCopy.localized(
                            "需 iOS 27 及以上、非 SE 机型、当前主题支持才生效；基于 QQ 9.3.95 验证，其他版本不保证。",
                            "Requires iOS 27 or later, a non-SE model and a theme that supports it; verified against QQ 9.3.95 — other versions are not guaranteed."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                    }
                    actionRow(for: target)
                    if target.id == AppGlassCatalog.tiktok.id {
                        Text(LilaCopy.localized(
                            "适配 TikTok 48.3.0。开启、关闭或恢复前，请先在应用切换器里上滑彻底退出 TikTok，写入后再重新打开 TikTok 查看。这是国际版 TikTok 的开关，与抖音无关。",
                            "Built for TikTok 48.3.0. Before turning this on or off, or restoring, swipe TikTok away in the app switcher so it is fully quit, then reopen TikTok after the write. This switch is for the international TikTok app only and has nothing to do with Douyin."))
                            .font(.footnote)
                            .foregroundStyle(LilaColors.muted)
                    }
                    if target.id == AppGlassCatalog.douyin.id {
                        Button(L("Probe Douyin (read-only)")) { model.probeDouyin() }
                            .buttonStyle(.bordered)
                            .disabled(model.busyID != nil || model.batchBusy)
                        if let report = model.probeReport {
                            Text(report)
                                .font(.caption.monospaced())
                                .foregroundStyle(LilaColors.muted)
                                .textSelection(.enabled)
                        }
                    }
                } else if target.support == .unavailable {
                    Text(LilaCopy.localized(
                        "抖音的底栏玻璃由抖音服务端按账号下发，本地写入开不了：已在多台设备实测，配置全部写满并回读无误，冷启动、断网启动都无效果。此项已终止，抖音改版后再重新评估。",
                        "Douyin's tab-bar glass is handed out by Douyin's servers per account and cannot be switched on locally: verified on several devices — every writable value set and read back correctly, with no effect on cold start or even offline. This item is closed and will be re-checked when Douyin ships a new version."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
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
        } else if target.support == .unavailable {
            Text(LilaCopy.localized("不可用", "Unavailable"))
                .font(.caption.bold())
                .foregroundStyle(LilaColors.muted)
        } else if target.support == .catalogOnly {
            Text(L("Catalogued"))
                .font(.caption.bold())
                .foregroundStyle(LilaColors.muted)
        } else if model.failedIDs.contains(target.id) {
            Text(LilaCopy.localized("需重试", "Retry")).font(.caption.bold()).foregroundStyle(LilaColors.warning)
        } else if let status = model.status(for: target) {
            // A read-back configuration value is not a
            // verified interface effect (60000026): the badge
            // says "written, unverified", and an indeterminate
            // read says "unknown", never "off".
            Text(AppGlassStatusPresentation.badgeText(for: status))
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
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: LilaSpacing.small) {
                        Image(systemName: !account.stateKnown
                              ? "questionmark.circle"
                              : (account.isOn
                                 ? "checkmark.circle.fill" : "circle"))
                            .foregroundStyle(account.isOn && account.stateKnown
                                             ? LilaColors.success : LilaColors.muted)
                        Text(AppGlassStatusPresentation.accountText(for: account))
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
                    if let note = account.stateNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
            }
        }
    }

    private func actionRow(for target: AppGlassTarget) -> some View {
        let busy = model.busyID != nil || model.batchBusy
        let status = model.status(for: target)
        return HStack(spacing: LilaSpacing.small) {
            Button(L("Check Status")) { model.check(target) }
                .buttonStyle(.bordered)
                .disabled(busy)
            Button(L("Enable")) {
                pendingAction = PendingAction(target: target, kind: .enable)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || supportBlocked)
            Button(L("Disable")) {
                pendingAction = PendingAction(target: target, kind: .disable)
            }
            .buttonStyle(.bordered)
            .disabled(busy || supportBlocked)
            Button(L("Restore")) {
                pendingAction = PendingAction(target: target, kind: .restore)
            }
            .buttonStyle(.bordered)
            .disabled(busy || supportBlocked || !(status?.accounts.contains { $0.hasBackup } ?? false))
        }
        .font(.subheadline)
    }

    @State private var confirmsBatchRestore = false

    private var xhsProfileSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(LilaCopy.localized("小红书版本选择", "Xiaohongshu profile"))
                    .font(.headline)
                    .foregroundStyle(LilaColors.ink)
                Text(LilaCopy.localized(
                    "直板版按当前机型优化；全局版打开全部已识别的玻璃开关。写入前会核验小红书最近运行版本，写入后会校验防回写状态。",
                    "The slab profile is tuned for this device; the global profile enables every recognised glass switch. The recent app version is verified before writing and the anti-rewrite state is checked afterwards."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                Text(LilaCopy.localized(
                    "仅支持 iOS 27.1 及以上。效果可能比较容易掉：小红书更新或联网同步可能覆盖本地配置，失效后重新开启即可。开启前请先打开飞行模式或断开网络，并彻底退出小红书；写入后先保持断网打开小红书确认效果，再恢复网络。",
                    "Requires iOS 27.1 or later. The effect can wear off: an app update or online sync may overwrite the local config, and enabling it again restores it. Before enabling, turn on Airplane Mode or disconnect from the network and fully quit Xiaohongshu; after writing, open Xiaohongshu while still offline to confirm the effect before reconnecting."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                HStack(spacing: LilaSpacing.small) {
                    Button(LilaCopy.localized("直板版", "Slab profile")) {
                        model.setXHSProfile(mode: 1)
                    }
                    .buttonStyle(.bordered)
                    .disabled(supportBlocked)
                    Button(LilaCopy.localized("全局版", "Global profile")) {
                        model.setXHSProfile(mode: 0)
                    }
                    .buttonStyle(.bordered)
                    .disabled(supportBlocked)
                }
                .font(.subheadline)
            }
        }
    }

    private var batchSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Text(LilaCopy.localized("批量状态与还原", "Batch Status & Restore"))
                    .font(.headline)
                    .foregroundStyle(LilaColors.ink)
                Text(LilaCopy.localized(
                    "一次检查全部可写应用的液态玻璃状态，或把有备份的应用全部还原到原始状态。批量还原前请彻底退出相关应用。",
                    "Check every writable app at once, or restore all apps that have a backup. Fully quit the apps before batch restore."))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                HStack(spacing: LilaSpacing.small) {
                    Button(LilaCopy.localized("批量检查状态", "Check all")) {
                        model.batchCheck()
                    }
                    .buttonStyle(.bordered)
                    Button(role: .destructive) {
                        confirmsBatchRestore = true
                    } label: {
                        Text(LilaCopy.localized("批量还原", "Restore all"))
                    }
                    .buttonStyle(.bordered)
                    .disabled(supportBlocked)
                }
                .font(.subheadline)
                .disabled(model.busyID != nil || model.batchBusy)
                if model.batchBusy {
                    ProgressView(value: Double(model.completed), total: Double(max(1, model.scanCount))) {
                        HStack {
                            Text(model.scanningName ?? LilaCopy.localized("正在还原", "Restoring"))
                            Spacer()
                            Text(verbatim: "\(model.completed) / \(model.scanCount)").monospacedDigit()
                        }
                    }
                    if model.scanningName != nil {
                        Button(LilaCopy.localized("停止检查", "Stop checking")) { model.cancelScan() }
                            .accessibilityIdentifier("glass-stop-scan")
                    }
                } else if !model.failedIDs.isEmpty {
                    Button(LilaCopy.localized("只重试未读到的 \(model.failedIDs.count) 项",
                                              "Retry \(model.failedIDs.count) unread items")) {
                        model.batchCheck(retryFailures: true)
                    }.disabled(model.busyID != nil || model.batchBusy)
                }
                if let report = model.batchReport {
                    Text(report)
                        .font(.caption.monospaced())
                        .foregroundStyle(LilaColors.muted)
                        .textSelection(.enabled)
                }
            }
        }
        .confirmationDialog(
            LilaCopy.localized("批量还原全部应用？", "Restore all apps?"),
            isPresented: $confirmsBatchRestore, titleVisibility: .visible
        ) {
            Button(LilaCopy.localized("确认批量还原", "Restore all"),
                   role: .destructive) { model.batchRestoreAll() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized(
                "只还原有原始备份的应用；没有备份的应用会跳过并在结果里列明。请先彻底退出相关应用。",
                "Only apps with an original-state backup are restored; apps without one are skipped and listed. Fully quit the apps first."))
        }
    }

    /// Hot-updated experimental glass schemes, written back into
    /// this functional page (audit R1 P1-1): schemes delivered by
    /// the signed remote config appear here — not only on the
    /// probe page — and write through the same ProbeStore
    /// experiment path, with its backup, read-back and rollback.
    /// Apps the verified catalog already covers keep their catalog
    /// verdict and are not double-listed; every row here stays
    /// labelled experimental, never supported.
    private var experimentalSchemes: [(bundleID: String, scheme: ProbeRemoteConfig.AppScheme)] {
        let catalogIDs = Set(AppGlassCatalog.all.map(\.bundleID))
        return (hotUpdate.config.appSchemes ?? [:])
            .filter { !catalogIDs.contains($0.key) && !hotUpdate.hiddenBundleIDs.contains($0.key) }
            .map { (bundleID: $0.key, scheme: $0.value) }
            .sorted { ($0.scheme.name ?? $0.bundleID) < ($1.scheme.name ?? $1.bundleID) }
    }

    @ViewBuilder
    private var experimentSection: some View {
        if !experimentalSchemes.isEmpty {
            LilaGlassCard {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    HStack {
                        Text(LilaCopy.localized("实验玻璃方案（可热更新）", "Experimental glass schemes (hot-updatable)"))
                            .font(.headline)
                            .foregroundStyle(LilaColors.ink)
                        Spacer()
                        Button(LilaCopy.localized("检查热更新", "Check for updates")) {
                            Task { await hotUpdate.refresh() }
                        }
                        .font(.footnote)
                    }
                    Text(hotUpdate.status)
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                    Text(LilaCopy.localized(
                        "这些应用还没有逐个核验过的专属开关，先按实验方案处理：把候选键写进应用自己的偏好文件，写入前自动备份、写后回读核对。未保证生效；方案和键集可通过热更新增删，不用等新版本。",
                        "These apps have no individually verified switch yet, so they use the experimental scheme: candidate keys are written into the app's own preferences file, with an automatic backup first and a read-back check after. Not guaranteed to take effect; schemes and key sets can change by hot update without a new release."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                    ForEach(experimentalSchemes, id: \.bundleID) { item in
                        Divider()
                        VStack(alignment: .leading, spacing: LilaSpacing.small) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.scheme.name ?? item.bundleID)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(LilaColors.ink)
                                    Text(item.bundleID)
                                        .font(.caption)
                                        .foregroundStyle(LilaColors.muted)
                                }
                                Spacer()
                                Text(LilaCopy.localized("实验 · \(item.scheme.keys?.count ?? 0) 个键",
                                                        "Experimental · \(item.scheme.keys?.count ?? 0) keys"))
                                    .font(.caption)
                                    .foregroundStyle(LilaColors.warning)
                            }
                            if let note = item.scheme.displayNote {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(LilaColors.muted)
                            }
                            Button(LilaCopy.localized("实验写入候选键", "Write candidate keys experimentally")) {
                                runExperiment(bundleID: item.bundleID)
                            }
                            .buttonStyle(.bordered)
                            .font(.subheadline)
                            .disabled(experimentBusy || supportBlocked)
                        }
                    }
                }
            }
        }
    }

    private func runExperiment(bundleID: String) {
        experimentBusy = true
        let remoteKeys = hotUpdate.remoteKeys(for: bundleID)
        let exclusions = hotUpdate.extraExclusions
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                do {
                    return try ProbeStore.applyExperiment(bundleID: bundleID, remoteKeys: remoteKeys, extraExclusions: exclusions)
                } catch {
                    return LilaCopy.localized("实验写入失败，已保持原文件不变。原因：\(error.localizedDescription)", "Experimental write failed; the original file was left unchanged. Reason: \(error.localizedDescription)")
                }
            }.value
            experimentBusy = false
            model.alertMessage = message
        }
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
