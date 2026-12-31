// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassMeta.swift
//  Meta-family Liquid Glass (checklist items 14–16), over the
//  ported GlassAssistant override mergers
//  (AppGlassMetaOverrides.swift):
//  - Facebook: group container group.com.facebook.Facebook,
//    mobileconfig/mc_overrides.json, group 80843 params 0/139.
//    The adminMc parameter mapping is validated before any
//    write, exactly like upstream — the parameter numbers are
//    only meaningful while the mapping still decodes to them.
//    (Upstream's own evidence is Frida-side; no full-package
//    device record — the page copy does not claim otherwise.)
//  - Instagram: group.com.burbn.instagram, per-account
//    Documents/mobileconfig/<account>.data/mc_overrides.json,
//    group 98398 param 1; on = style 2 (system native),
//    off = style 0, per upstream's three-style model.
//  - Messenger: group.com.facebook.Messenger,
//    mobileconfig/mc_overrides.json, group 102680 param 176 —
//    floating tab-bar INTERACTIONS only, not full glass; the
//    catalog summary says so.
//  Group containers are resolved through GXCustomizationAccess
//  (LaunchServices cache, lease + identity verified) since
//  60000027; the shared AppGroup root scan with metadata
//  matching remains as fallback. Exactly one match is required
//  on the fallback path.
//  Writes merge through the ported structs, verify by read-back
//  and roll back on mismatch; restore merges the first-write
//  baseline parameter back (other groups keep their current
//  values). No injection, no re-signing. See
//  THIRD_PARTY_NOTICES.md.
//

import Foundation

extension AppGlassStore {

    private static let appGroupRoot = "/private/var/mobile/Containers/Shared/AppGroup"

    static func groupContainer(groupID: String, bundleID: String,
                               appName: String) throws -> String {
        // GX first (60000027): verified group containers come
        // from the LaunchServices cache, lease- and identity-
        // checked inside GXCustomizationAccess. The AppGroup
        // root belongs to no app, so the plain grant + listing
        // below comes back empty on device (the same failure
        // AppGroupBrowser's P1-5 note documents); it remains
        // only as the fallback when the GX cache has no record
        // for this app.
        #if os(iOS) && !targetEnvironment(simulator)
        let verified = GXCustomizationAccess.applicationGroupContainers(for: bundleID)
        if let path = verified[groupID] {
            try? Hotd0g.grant(path)
            return path
        }
        #endif
        do { try Hotd0g.grant(appGroupRoot) } catch {
            if !Hotd0g.hasTokenCoverage(for: appGroupRoot) && !Hotd0g.isUnsandboxed {
                throw accessError(underlying: error, target: appGroupRoot)
            }
        }
        var matches: [String] = []
        for entry in Hotd0g.listDirectory(appGroupRoot) {
            let path = appGroupRoot + "/" + entry
            if metadataIdentifier(of: path) == groupID { matches.append(path) }
        }
        guard matches.count == 1, let only = matches.first else {
            if matches.isEmpty { throw AppGlassError.containerNotFound(appName) }
            throw AppGlassError.underlying(LilaCopy.localized(
                "发现多个 \(appName) 共享容器，无法确认目标，未写入",
                "Multiple \(appName) group containers found; target ambiguous, nothing written"))
        }
        try? Hotd0g.grant(only)
        return only
    }

    /// Write (or remove, when replacement is nil) one override
    /// file with read-back verification and rollback.
    private static func metaWrite(path: String, replacement: Data?,
                                  original: Data?) throws {
        do {
            if let replacement {
                if original == nil {
                    try Hotd0g.writeCreating(path, replacement)
                } else {
                    try Hotd0g.write(path, replacement)
                }
                guard try Hotd0g.readOptional(path) == replacement else {
                    throw AppGlassError.verificationFailed(path)
                }
            } else {
                if original != nil { try Hotd0g.remove(path) }
                guard (try Hotd0g.readOptional(path)) == nil else {
                    throw AppGlassError.verificationFailed(path)
                }
            }
        } catch {
            if let original {
                try? Hotd0g.write(path, original)
            } else if replacement != nil {
                try? Hotd0g.remove(path)
            }
            throw error
        }
    }

    /// Snapshot every target file before the first write. A file
    /// that does not exist yet is recorded as an EMPTY sentinel:
    /// an empty mc_overrides.json is never valid content (the
    /// ported parsers refuse it), so empty can only mean absent.
    private static func metaSnapshot(appID: String, container: String,
                                     paths: [String]) throws {
        var files: [(String, Data)] = []
        for path in paths {
            files.append((path, (try Hotd0g.readOptional(path)) ?? Data()))
        }
        try snapshotFiles(appID: appID, container: container, files: files)
    }

    /// The recorded baseline for one file: nil data means the
    /// file was absent at first write (or no snapshot exists —
    /// callers check hasSnapshot to tell the two apart).
    private static func metaBaseline(appID: String, container: String,
                                     path: String) -> Data? {
        guard let data = snapshotPeek(appID: appID, container: container, path: path)
        else { return nil }
        return data.isEmpty ? nil : data
    }

    private static func metaConsumeSnapshot(appID: String, container: String) {
        try? FileManager.default.removeItem(
            at: backupDirectory(appID: appID, tag: tag(for: container)))
    }

    private static func metaStatus(container: String, isOn: Bool,
                                   appID: String) -> AppGlassStatus {
        AppGlassStatus(accounts: [AppGlassAccountStatus(
            id: tag(for: container), isOn: isOn, value: isOn ? "1" : "0",
            locked: false,
            hasBackup: hasSnapshot(appID: appID, container: container))])
    }

    // MARK: - Facebook

    private static func facebookGroup() throws -> String {
        try groupContainer(groupID: "group.com.facebook.Facebook",
                           bundleID: "com.facebook.katana",
                           appName: L("Facebook"))
    }

    /// Upstream refuses to touch Facebook overrides until at
    /// least one account's adminMc mapping validates against the
    /// managed group/parameters; mirrored here before writes
    /// (and for status, when account folders exist at all).
    private static func facebookValidateMapping(group: String) throws {
        let mcDir = group + "/mobileconfig"
        var validated = 0
        var sawAccount = false
        var failures: [String] = []
        for name in Hotd0g.listDirectory(mcDir)
        where name.hasSuffix(".data") {
            let stem = String(name.dropLast(5))
            guard !stem.isEmpty, stem.allSatisfy(\.isNumber) else { continue }
            sawAccount = true
            let path = mcDir + "/" + name + "/params_map_kMobileConfigAdminId.txt"
            guard let data = try Hotd0g.readOptional(path) else { continue }
            do {
                try FacebookMapping.validate(data)
                validated += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        guard validated > 0 else {
            throw AppGlassError.underlying(LilaCopy.localized(
                "没有可校验的 Facebook adminMc 映射，请先打开 Facebook 首页。\(failures.first ?? "")",
                "No verifiable Facebook adminMc mapping; open the Facebook home feed first. \(failures.first ?? "")"))
        }
        _ = sawAccount
    }

    static func facebookStatus() throws -> AppGlassStatus {
        let group = try facebookGroup()
        let path = group + "/mobileconfig/mc_overrides.json"
        try facebookValidateMapping(group: group)
        let overrides = try FacebookOverrides(data: try Hotd0g.readOptional(path))
        return metaStatus(container: group, isOn: overrides.enabled, appID: "facebook")
    }

    static func setFacebookEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let group = try facebookGroup()
        let path = group + "/mobileconfig/mc_overrides.json"
        try facebookValidateMapping(group: group)
        let original = try Hotd0g.readOptional(path)
        let overrides = try FacebookOverrides(data: original)
        try metaSnapshot(appID: "facebook", container: group, paths: [path])
        let replacement = try overrides.setting(enabled)
        try metaWrite(path: path, replacement: replacement, original: original)
        return try facebookStatus()
    }

    static func restoreFacebook() throws -> AppGlassStatus {
        let group = try facebookGroup()
        let path = group + "/mobileconfig/mc_overrides.json"
        guard hasSnapshot(appID: "facebook", container: group) else {
            throw AppGlassError.noBackup(L("Facebook"))
        }
        try facebookValidateMapping(group: group)
        let current = try FacebookOverrides(data: try Hotd0g.readOptional(path))
        let baseline = try FacebookOverrides(
            data: metaBaseline(appID: "facebook", container: group, path: path))
        let replacement = try current.restoring(baseline)
        try metaWrite(path: path, replacement: replacement,
                      original: current.data)
        metaConsumeSnapshot(appID: "facebook", container: group)
        return try facebookStatus()
    }

    // MARK: - Instagram (per account)

    private static func instagramAccounts(group: String) -> [String] {
        let base = group + "/Documents/mobileconfig"
        return Hotd0g.listDirectory(base).filter { name in
            guard name.hasSuffix(".data") else { return false }
            let stem = String(name.dropLast(5))
            return !stem.isEmpty && stem.allSatisfy(\.isNumber)
        }.sorted()
    }

    private static func instagramPath(group: String, account: String) -> String {
        group + "/Documents/mobileconfig/" + account + "/mc_overrides.json"
    }

    static func instagramStatus() throws -> AppGlassStatus {
        let group = try groupContainer(groupID: "group.com.burbn.instagram",
                                       bundleID: "com.burbn.instagram",
                                       appName: L("Instagram"))
        let accounts = instagramAccounts(group: group)
        guard !accounts.isEmpty else {
            throw AppGlassError.cacheNotFound(L("Instagram"))
        }
        var statuses: [AppGlassAccountStatus] = []
        for account in accounts {
            let path = instagramPath(group: group, account: account)
            let overrides = try InstagramOverrides(
                data: try Hotd0g.readOptional(path))
            let isOn = overrides.value == 2
            statuses.append(AppGlassAccountStatus(
                id: tag(for: path), isOn: isOn,
                value: overrides.value.map { "\($0)" },
                locked: false,
                hasBackup: hasSnapshot(appID: "instagram", container: group),
                label: LilaCopy.localized(
                    "账号 ····\(account.dropLast(5).suffix(4))",
                    "Account ····\(account.dropLast(5).suffix(4))")))
        }
        return AppGlassStatus(accounts: statuses)
    }

    static func setInstagramEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let group = try groupContainer(groupID: "group.com.burbn.instagram",
                                       bundleID: "com.burbn.instagram",
                                       appName: L("Instagram"))
        let accounts = instagramAccounts(group: group)
        guard !accounts.isEmpty else {
            throw AppGlassError.cacheNotFound(L("Instagram"))
        }
        let paths = accounts.map { instagramPath(group: group, account: $0) }
        try metaSnapshot(appID: "instagram", container: group, paths: paths)
        for path in paths {
            let original = try Hotd0g.readOptional(path)
            let overrides = try InstagramOverrides(data: original)
            let replacement = try overrides.setting(enabled ? 2 : 0)
            try metaWrite(path: path, replacement: replacement, original: original)
        }
        return try instagramStatus()
    }

    static func restoreInstagram() throws -> AppGlassStatus {
        let group = try groupContainer(groupID: "group.com.burbn.instagram",
                                       bundleID: "com.burbn.instagram",
                                       appName: L("Instagram"))
        guard hasSnapshot(appID: "instagram", container: group) else {
            throw AppGlassError.noBackup(L("Instagram"))
        }
        for account in instagramAccounts(group: group) {
            let path = instagramPath(group: group, account: account)
            let current = try InstagramOverrides(
                data: try Hotd0g.readOptional(path))
            let baseline = try InstagramOverrides(
                data: metaBaseline(appID: "instagram", container: group, path: path))
            let replacement = try current.restoring(baseline)
            try metaWrite(path: path, replacement: replacement,
                          original: current.data)
        }
        metaConsumeSnapshot(appID: "instagram", container: group)
        return try instagramStatus()
    }

    // MARK: - Messenger (floating tab-bar interactions only)

    private static func messengerGroup() throws -> String {
        try groupContainer(groupID: "group.com.facebook.Messenger",
                           bundleID: "com.facebook.Messenger",
                           appName: L("Messenger"))
    }

    static func messengerStatus() throws -> AppGlassStatus {
        let group = try messengerGroup()
        let path = group + "/mobileconfig/mc_overrides.json"
        let overrides = try MessengerOverrides(data: try Hotd0g.readOptional(path))
        return metaStatus(container: group, isOn: overrides.enabled, appID: "messenger")
    }

    static func setMessengerEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        let group = try messengerGroup()
        let path = group + "/mobileconfig/mc_overrides.json"
        let original = try Hotd0g.readOptional(path)
        let overrides = try MessengerOverrides(data: original)
        try metaSnapshot(appID: "messenger", container: group, paths: [path])
        let replacement = try overrides.setting(enabled)
        try metaWrite(path: path, replacement: replacement, original: original)
        return try messengerStatus()
    }

    static func restoreMessenger() throws -> AppGlassStatus {
        let group = try messengerGroup()
        let path = group + "/mobileconfig/mc_overrides.json"
        guard hasSnapshot(appID: "messenger", container: group) else {
            throw AppGlassError.noBackup(L("Messenger"))
        }
        let current = try MessengerOverrides(data: try Hotd0g.readOptional(path))
        let baseline = try MessengerOverrides(
            data: metaBaseline(appID: "messenger", container: group, path: path))
        let replacement = try current.restoring(baseline)
        try metaWrite(path: path, replacement: replacement,
                      original: current.data)
        metaConsumeSnapshot(appID: "messenger", container: group)
        return try messengerStatus()
    }
}
