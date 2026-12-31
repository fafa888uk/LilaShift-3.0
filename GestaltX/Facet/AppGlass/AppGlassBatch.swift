// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassBatch.swift
//  Batch status check and batch restore across every writable
//  App Liquid Glass target (GlassForSlabs increment: its
//  per-app modules already exist here as writers; the missing
//  piece was one-tap status/restore over all of them).
//  Each app is attempted independently; one app's failure (not
//  installed, no backup, channel error) is reported per app and
//  never stops or fakes the others.

import Foundation

struct AppGlassBatchEntry: Identifiable, Equatable, Sendable {
    let targetID: String
    var status: AppGlassStatus?
    var errorMessage: String?
    /// Skipped (e.g. restore with no backup): neither a
    /// success nor a failure, and counted separately in the
    /// summary (60000026). Previously a skip carried an
    /// error message, so it was counted as a failure.
    var skipped: Bool = false
    var id: String { targetID }
    var succeeded: Bool { status != nil && errorMessage == nil && !skipped }
    var failed: Bool { (status == nil || errorMessage != nil) && !skipped }
}

/// Display wording for a switch state, shared by the batch
/// summary and the per-app cards (60000026 honesty pass).
/// A configuration value read back from the target app's
/// store is NOT a verified interface effect: the rendered
/// UI, cold-start retention and post-restore UI have no
/// device evidence in this build, so "on" is worded as
/// written-but-unverified, and an indeterminate read is
/// "unknown", never "off".
enum AppGlassStatusPresentation {
    static func accountText(for account: AppGlassAccountStatus) -> String {
        guard account.stateKnown else {
            return LilaCopy.localized("状态未知（读取失败，未判定为关闭）",
                                      "State unknown (read failed; not treated as off)")
        }
        return account.isOn
            ? LilaCopy.localized("开关已开启（配置已写入，界面效果待验证）",
                                 "Switch on (configuration written; interface effect unverified)")
            : LilaCopy.localized("开关未开启",
                                 "Switch off")
    }

    static func badgeText(for status: AppGlassStatus?) -> String {
        guard let status else {
            return LilaCopy.localized("未检查", "Not checked")
        }
        if status.anyOn {
            return LilaCopy.localized("已写入 · 待验证", "Written · unverified")
        }
        if status.anyUnknown {
            return LilaCopy.localized("状态未知", "Unknown")
        }
        return LilaCopy.localized("未开启", "Off")
    }
}

/// A timed-out system read may still be unwinding in a worker. Keep its
/// slot until it actually returns — but not forever: the deadline gate
/// has already discarded that read's result, so a worker wedged in
/// uninterruptible I/O must not poison every later check in this
/// process. Slots therefore carry a lease; once it lapses the slot can
/// be claimed again, and the wedged worker's late finish() cannot
/// release a slot it no longer owns (claims are tokenised). Never wait
/// for a lock held during I/O.
final class AppGlassReadSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [String: (claimedAt: Date, token: UUID)] = [:]
    private var exclusive = false
    /// Longest a read may hold its slot. Reads are deadline-bound at
    /// 8 s at most, so 30 s only ever expires for wedged workers.
    private let lease: TimeInterval

    init(lease: TimeInterval = 30) {
        self.lease = lease
    }

    private func purgeExpiredLocked() {
        let now = Date()
        active = active.filter { now.timeIntervalSince($0.value.claimedAt) < lease }
    }

    func claim(_ id: String) -> Bool {
        claimToken(id) != nil
    }

    func claimToken(_ id: String) -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        purgeExpiredLocked()
        guard !exclusive, active.count < 3, active[id] == nil else { return nil }
        let token = UUID()
        active[id] = (Date(), token)
        return token
    }

    func finish(_ id: String) {
        lock.lock()
        active.removeValue(forKey: id)
        lock.unlock()
    }

    func finish(_ id: String, token: UUID) {
        lock.lock()
        if active[id]?.token == token {
            active.removeValue(forKey: id)
        }
        lock.unlock()
    }

    func beginExclusive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        purgeExpiredLocked()
        guard !exclusive, active.isEmpty else { return false }
        exclusive = true
        return true
    }

    func endExclusive() {
        lock.lock()
        exclusive = false
        lock.unlock()
    }
}

enum AppGlassBatch {
    static let slots = AppGlassReadSlots()

    static func withExclusiveAccess<T>(_ action: () throws -> T) throws -> T {
        guard slots.beginExclusive() else {
            throw AppGlassError.underlying(LilaCopy.localized("仍有操作在退出，请稍后重试。", "A previous operation is finishing. Please retry shortly."))
        }
        defer { slots.endExclusive() }
        return try action()
    }

    /// Sequential normally; a slow read can occupy at most one slot and never
    /// holds up the next row. No writes are scheduled by this method.
    static func readEntry(_ target: AppGlassTarget, seconds: TimeInterval = 4,
                          limiter: AppGlassReadSlots = slots,
                          inspect: @escaping @Sendable (AppGlassTarget) throws -> AppGlassStatus = { try AppGlassBatch.status(for: $0) })
        async -> AppGlassBatchEntry {
        let result: Result<AppGlassStatus, Error> = await WorkDeadline.run(stage: L(target.name), seconds: seconds) {
            guard let claim = limiter.claimToken(target.id) else {
                throw AppGlassError.underlying(LilaCopy.localized("此前的读取尚未返回，请稍后单项重试。", "Previous reads are still running. Retry this item later."))
            }
            defer { limiter.finish(target.id, token: claim) }
            try Task.checkCancellation()
            return try inspect(target)
        }
        switch result {
        case .success(let value):
            return AppGlassBatchEntry(targetID: target.id, status: value, errorMessage: nil)
        case .failure(let error):
            let message = error is WorkDeadline.TimeoutError
                ? LilaCopy.localized("读取超时，未判定开关状态。可稍后单项重试。", "Read timed out; state unknown. Retry this item later.")
                : error.localizedDescription
            return AppGlassBatchEntry(targetID: target.id, status: nil, errorMessage: message)
        }
    }

    /// Writable targets only; catalog-only apps are excluded
    /// from every batch operation.
    static var targets: [AppGlassTarget] {
        AppGlassCatalog.all.filter { $0.support == .writable }
    }

    static func status(for target: AppGlassTarget) throws -> AppGlassStatus {
        switch target.id {
        case AppGlassCatalog.wechat.id: return try AppGlassStore.weChatStatus()
        case AppGlassCatalog.qq.id: return try AppGlassStore.qqStatus()
        case AppGlassCatalog.taobao.id: return try AppGlassStore.taobaoStatus()
        case AppGlassCatalog.xhs.id: return try AppGlassStore.xhsStatus()
        case AppGlassCatalog.bilibili.id: return try AppGlassStore.bilibiliStatus()
        case AppGlassCatalog.bilibiliIntl.id: return try AppGlassStore.bilibiliIntlStatus()
        case AppGlassCatalog.weibo.id: return try AppGlassStore.weiboStatus()
        case AppGlassCatalog.x.id: return try AppGlassStore.xStatus()
        case AppGlassCatalog.wecom.id: return try AppGlassStore.weComStatus()
        case AppGlassCatalog.douyin.id: return try AppGlassStore.douyinStatus()
        case AppGlassCatalog.tiktok.id: return try AppGlassStore.tiktokStatus()
        case AppGlassCatalog.dianping.id: return try AppGlassStore.dianpingStatus()
        case AppGlassCatalog.jd.id: return try AppGlassStore.jdStatus()
        case AppGlassCatalog.facebook.id: return try AppGlassStore.facebookStatus()
        case AppGlassCatalog.instagram.id: return try AppGlassStore.instagramStatus()
        case AppGlassCatalog.messenger.id: return try AppGlassStore.messengerStatus()
        case AppGlassCatalog.youtube.id: return try AppGlassStore.youtubeStatus()
        default:
            throw AppGlassError.underlying(LilaCopy.localized(
                "该应用没有可写开关，未执行。", "No writable switch for this app; skipped."))
        }
    }

    static func restore(for target: AppGlassTarget) throws -> AppGlassStatus {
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
        default:
            throw AppGlassError.underlying(LilaCopy.localized(
                "该应用没有可写开关，未执行。", "No writable switch for this app; skipped."))
        }
    }

    static func scanForRestore(budget: TimeInterval = 12) async -> [AppGlassBatchEntry] {
        let end = ProcessInfo.processInfo.systemUptime + budget
        var results: [AppGlassBatchEntry] = []
        for target in targets {
            guard !Task.isCancelled else { break }
            let remaining = end - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            results.append(await readEntry(target, seconds: min(2, remaining)))
        }
        return results
    }

    /// Restore every writable app that has a backup. Apps with
    /// no backup are reported as skipped (not failures, not
    /// successes); other errors are per-app failures.
    static func restoreAll(allowedIDs: Set<String>? = nil,
                           progress: @Sendable (Int) -> Void = { _ in }) -> [AppGlassBatchEntry] {
        targets.filter { allowedIDs?.contains($0.id) ?? true }.enumerated().map { index, target in
            defer { progress(index + 1) }
            do {
                try Task.checkCancellation()
                let before = try status(for: target)
                try Task.checkCancellation()
                guard before.accounts.contains(where: { $0.hasBackup }) else {
                    return AppGlassBatchEntry(
                        targetID: target.id, status: before,
                        errorMessage: nil, skipped: true)
                }
                return AppGlassBatchEntry(targetID: target.id,
                                          status: try restore(for: target),
                                          errorMessage: nil)
            } catch {
                return AppGlassBatchEntry(targetID: target.id, status: nil,
                                          errorMessage: error.localizedDescription)
            }
        }
    }

    /// One-line-per-app summary plus an explicit totals
    /// line (success / skipped / failed counted separately,
    /// so a partial batch can never read as all-success);
    /// pure for tests.
    static func summaryLines(_ entries: [AppGlassBatchEntry],
                             name: (String) -> String) -> [String] {
        var lines = entries.map { entry in
            if entry.skipped {
                return "\(name(entry.targetID)): "
                    + LilaCopy.localized("没有备份，已跳过。", "No backup; skipped.")
            }
            if let error = entry.errorMessage {
                return "\(name(entry.targetID)): "
                    + LilaCopy.localized("失败：", "Failed: ") + error
            }
            guard let status = entry.status else {
                return "\(name(entry.targetID)): "
                    + LilaCopy.localized("状态未知", "Unknown")
            }
            if status.anyOn {
                return "\(name(entry.targetID)): "
                    + LilaCopy.localized("开关已开启（界面效果待验证）",
                                         "Switch on (interface effect unverified)")
            }
            if status.anyUnknown {
                return "\(name(entry.targetID)): "
                    + LilaCopy.localized("状态未知（读取失败，未判定为关闭）",
                                         "State unknown (read failed; not treated as off)")
            }
            return "\(name(entry.targetID)): "
                + LilaCopy.localized("开关未开启", "Switch off")
        }
        let ok = entries.filter(\.succeeded).count
        let skipped = entries.filter(\.skipped).count
        let failed = entries.filter(\.failed).count
        lines.append(LilaCopy.localized(
            "汇总：共 \(entries.count) 个 · 成功 \(ok) · 跳过 \(skipped) · 失败 \(failed)",
            "Total: \(entries.count) · ok \(ok) · skipped \(skipped) · failed \(failed)"))
        return lines
    }
}
