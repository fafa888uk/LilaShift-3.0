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
    var id: String { targetID }
    var succeeded: Bool { errorMessage == nil }
}

enum AppGlassBatch {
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

    /// Check every writable app; failures are per-app entries.
    static func checkAll() -> [AppGlassBatchEntry] {
        targets.map { target in
            do {
                return AppGlassBatchEntry(targetID: target.id,
                                          status: try status(for: target),
                                          errorMessage: nil)
            } catch {
                return AppGlassBatchEntry(targetID: target.id, status: nil,
                                          errorMessage: error.localizedDescription)
            }
        }
    }

    /// Restore every writable app that has a backup. Apps with
    /// no backup are reported as skipped (not failures, not
    /// successes); other errors are per-app failures.
    static func restoreAll() -> [AppGlassBatchEntry] {
        targets.map { target in
            do {
                let before = try status(for: target)
                guard before.accounts.contains(where: { $0.hasBackup }) else {
                    return AppGlassBatchEntry(
                        targetID: target.id, status: before,
                        errorMessage: LilaCopy.localized(
                            "没有备份，已跳过。", "No backup; skipped."))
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

    /// One-line-per-app summary for display; pure for tests.
    static func summaryLines(_ entries: [AppGlassBatchEntry],
                             name: (String) -> String) -> [String] {
        entries.map { entry in
            if let error = entry.errorMessage {
                return "\(name(entry.targetID)): \(error)"
            }
            let on = entry.status?.anyOn == true
            return "\(name(entry.targetID)): " + (on
                ? LilaCopy.localized("已开启", "On")
                : LilaCopy.localized("未开启", "Off"))
        }
    }
}
