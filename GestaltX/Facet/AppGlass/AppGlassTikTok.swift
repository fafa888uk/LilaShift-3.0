// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassTikTok.swift
//  TikTok (international) Liquid Glass: an independent catalog
//  entry over the SAME Aweme storage stack as Douyin
//  (UnifyStorage.sqlite UNIFYTABLE + Libra groupData), written
//  by the ported GlassForSlabs/GlassAssistant store
//  (Upstream/ZBTikTokStore) retargeted at
//  com.zhiliaoapp.musically — separate bundle, separate backup
//  namespace ("TikTok"), separate acceptance, per integration
//  checklist item 11. The write set is the upstream one: only
//  the two boolean subkeys of the nested
//  `ttk_tabbar_liquid_glass_config` group, persistDataKey
//  mandatory, the remaining landing points synced by existence.
//  No rocksdb route exists for TikTok (that census is a
//  Douyin-install finding), and the LiquidGlassHelper 30-key
//  flat table is NOT written here either — it duplicates the
//  two-key group write with no reader evidence. No injection,
//  no re-signing of the target app. See THIRD_PARTY_NOTICES.md.
//

import Foundation

extension AppGlassStore {

    private static func tiktokCall(
        _ body: (NSMutableString) -> ZBResult
    ) -> (result: ZBResult, log: NSMutableString) {
        let log = NSMutableString()
        return (body(log), log)
    }

    static func tiktokStatus() throws -> AppGlassStatus {
        let found = try containers(for: AppGlassCatalog.tiktok.bundleID)
        guard let container = found.first else {
            throw AppGlassError.containerNotFound(L("TikTok"))
        }
        let (r, log) = tiktokCall {
            ZBTikTokStore.inspect(
                forBundle: AppGlassCatalog.tiktok.bundleID,
                backupName: "TikTok", displayName: "TikTok", log: $0)
        }
        FacetLog.shared.append("[tiktok-upstream] inspect\n\(log)")
        guard r.ok else {
            throw AppGlassError.underlying(r.message)
        }
        let isOn = (r.info["enabled"] as? NSNumber)?.boolValue ?? false
        let hasBackup = (r.info["canRestore"] as? NSNumber)?.boolValue ?? false
        return AppGlassStatus(accounts: [AppGlassAccountStatus(
            id: tag(for: container), isOn: isOn, value: isOn ? "1" : "0",
            locked: false, hasBackup: hasBackup)])
    }

    static func setTikTokEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        _ = try containers(for: AppGlassCatalog.tiktok.bundleID)
        let (r, log) = tiktokCall {
            ZBTikTokStore.setEnabled(
                enabled, forBundle: AppGlassCatalog.tiktok.bundleID,
                backupName: "TikTok", displayName: "TikTok", log: $0)
        }
        FacetLog.shared.append(
            "[tiktok-upstream] setEnabled(\(enabled))\n\(log)")
        guard r.ok else {
            throw AppGlassError.writeStageFailed(
                app: L("TikTok"), stage: "upstream writer",
                detail: r.message)
        }
        return try tiktokStatus()
    }

    static func restoreTikTok() throws -> AppGlassStatus {
        _ = try containers(for: AppGlassCatalog.tiktok.bundleID)
        let (r, log) = tiktokCall {
            ZBTikTokStore.restore(
                forBundle: AppGlassCatalog.tiktok.bundleID,
                backupName: "TikTok", displayName: "TikTok", log: $0)
        }
        FacetLog.shared.append("[tiktok-upstream] restore\n\(log)")
        guard r.ok else {
            throw AppGlassError.underlying(r.message)
        }
        return try tiktokStatus()
    }
}
