// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassNewStores.swift
//  Glue for the dictionary-result ported stores (ZBDPStore /
//  ZBJDStore, Upstream/) whose public entry points return
//  {ok, message, log, enabled, canRestore} dictionaries instead
//  of ZBResult. Containers are resolved through AppGlassStore's
//  own unified discovery FIRST — metadata-identifier matched —
//  and only then handed to the ported store; that is also the
//  container-identity verification the blzs Dianping port lacked
//  (checklist item 12). No injection, no re-signing. See
//  THIRD_PARTY_NOTICES.md.
//

import Foundation

extension AppGlassStore {

    private static func dictStoreStatus(
        _ r: NSDictionary, container: String, appID: String, tag: String
    ) throws -> AppGlassStatus {
        FacetLog.shared.append("[\(tag)-writer]\n\(r["log"] as? String ?? "")")
        guard (r["ok"] as? NSNumber)?.boolValue == true else {
            throw AppGlassError.underlying(
                r["message"] as? String ?? LilaCopy.localized(
                    "读取失败", "Read failed"))
        }
        // A successful inspection that omits the switch value
        // is an incomplete read, not evidence the switch is
        // off (60000026): refuse to judge instead of defaulting
        // to false.
        guard let isOn = (r["enabled"] as? NSNumber)?.boolValue else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "读取结果不完整（缺少开关状态），未判定为关闭。",
                "The read result is incomplete (no switch state); not treated as off."))
        }
        let hasBackup = (r["canRestore"] as? NSNumber)?.boolValue ?? false
        return AppGlassStatus(accounts: [AppGlassAccountStatus(
            id: Self.tag(for: container), isOn: isOn, value: isOn ? "1" : "0",
            locked: false, hasBackup: hasBackup)])
    }

    private static func dictStoreRun(
        _ r: NSDictionary, tag: String
    ) throws {
        FacetLog.shared.append("[\(tag)-writer]\n\(r["log"] as? String ?? "")")
        guard (r["ok"] as? NSNumber)?.boolValue == true else {
            throw AppGlassError.underlying(
                r["message"] as? String ?? LilaCopy.localized(
                    "应用开关状态失败，引擎未返回原因",
                    "Failed to apply the switch state; the engine returned no reason."))
        }
    }

    // MARK: - Dianping (Halo archive key + freeze)

    static func dianpingStatus() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.dianping.bundleID, appName: L("Dianping"))
        return try dictStoreStatus(ZBDPInspect(container) as NSDictionary, container: container,
                                   appID: "dianping", tag: "dianping")
    }

    static func setDianpingEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.dianping.bundleID, appName: L("Dianping"))
        try dictStoreRun(ZBDPSetEnabled(container, enabled) as NSDictionary, tag: "dianping")
        return try dianpingStatus()
    }

    static func restoreDianping() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.dianping.bundleID, appName: L("Dianping"))
        try dictStoreRun(ZBDPRestoreOriginal(container) as NSDictionary, tag: "dianping")
        return try dianpingStatus()
    }

    // MARK: - JD (theme plist + gray plist + preference, 3 points)

    static func jdStatus() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.jd.bundleID, appName: L("JD"))
        return try dictStoreStatus(ZBJDInspect(container) as NSDictionary, container: container,
                                   appID: "jd", tag: "jd")
    }

    static func setJDEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.jd.bundleID, appName: L("JD"))
        try dictStoreRun(ZBJDSetEnabled(container, enabled) as NSDictionary, tag: "jd")
        return try jdStatus()
    }

    static func restoreJD() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.jd.bundleID, appName: L("JD"))
        try dictStoreRun(ZBJDRestoreOriginal(container) as NSDictionary, tag: "jd")
        return try jdStatus()
    }

    // MARK: - YouTube (cold-config BlobStore flags, player only)

    static func youtubeStatus() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.youtube.bundleID, appName: L("YouTube"))
        return try dictStoreStatus(ZBYTInspect(container) as NSDictionary, container: container,
                                   appID: "youtube", tag: "youtube")
    }

    static func setYouTubeEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.youtube.bundleID, appName: L("YouTube"))
        try dictStoreRun(ZBYTSetEnabled(container, enabled) as NSDictionary, tag: "youtube")
        return try youtubeStatus()
    }

    static func restoreYouTube() throws -> AppGlassStatus {
        let container = try firstContainer(
            bundleID: AppGlassCatalog.youtube.bundleID, appName: L("YouTube"))
        try dictStoreRun(ZBYTRestoreOriginal(container) as NSDictionary, tag: "youtube")
        return try youtubeStatus()
    }
}
