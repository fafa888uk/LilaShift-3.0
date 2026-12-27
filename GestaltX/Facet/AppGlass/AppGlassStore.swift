// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassStore.swift
//  Cross-container file access for App Liquid Glass, reusing
//  LilaShift's existing Facet token channel (including blobswap
//  sandbox tokens consumed by Hotd0g). Nothing here adds a new
//  escape: when the channel is unavailable every operation fails
//  with the concrete grant error and the UI offers token import.
//
//  Safety rules, mirroring the Facet tools:
//  - container identity is verified from the container metadata
//    plist (MCMMetadataIdentifier) or, for WeChat only, its marker
//    directories; an unverified container is never written;
//  - the original state is snapshotted into this app's Documents
//    before the first write, and restore puts that exact state
//    back (never a whole-file overwrite of a live config that may
//    have changed since, except the QQ preference keys we own);
//  - writes are verified by read-back; a mismatch rolls back;
//  - WeChat's cache lock (UF_IMMUTABLE) is opt-in, default off:
//    locking can make WeChat fail to open the cache and ignore
//    the switch. Disable/restore always unlock.
//

import Foundation
import SQLite3

enum AppGlassError: LocalizedError {
    case containerNotFound(String)
    case cacheNotFound(String)
    case noAccountKey(String)
    case noBackup(String)
    case verificationFailed(String)
    /// Douyin read-back verification failed (60000017). Unlike
    /// `.verificationFailed` — whose writers roll back before
    /// throwing — the Douyin writer performs NO restore on this
    /// path, so it gets its own case whose copy does not claim
    /// the original files were restored.
    case douyinVerificationFailed(detail: String)
    /// The rocksdb copy of Douyin's experiment dictionary
    /// exists but does not carry the full glass key set as
    /// booleans, so the equal-length patch cannot run.
    /// Nothing was written; the copy names the missing
    /// count, in the wording the page shows verbatim.
    case douyinRocksDBIncomplete(missing: Int)
    case unknownFormat(String)
    case notWritable(String)
    /// Snapshot into this app's own Documents failed; the target
    /// container was never touched, so this must not be reported
    /// as a container/token problem.
    case backupFailed(app: String, detail: String)
    /// A write step failed; stage and the raw underlying detail
    /// are shown so the failure can be diagnosed instead of
    /// collapsing into a generic "check the token" message.
    case writeStageFailed(app: String, stage: String, detail: String)
    /// A channel/access failure classified by signing tier
    /// (`FacetAccessTier.failureText`): the text already names
    /// the real cause and the tier-correct remedy — for direct
    /// signings it states the failure is NOT a token problem;
    /// only the random-bundle tier is sent to the token remedy,
    /// split by observed token state. Shown verbatim.
    case accessFailed(String)
    case tokenInvalid
    case notInstalled(String)
    case containerNotGenerated(String)
    case underlying(String)

    var errorDescription: String? {
        switch self {
        case .containerNotFound(let app):
            return L("Could not find the data container for") + " " + app + ". "
                + L("Make sure the app is installed and has been opened and signed in at least once.")
        case .cacheNotFound(let app):
            return L("Could not find the experiment cache for") + " " + app + ". "
                + L("Open the app, sign in, fully quit it, then try again.")
        case .noAccountKey(let app):
            return L("No signed-in account switch was found for") + " " + app + ". "
                + L("Open the app, sign in, fully quit it, then try again.")
        case .noBackup(let app):
            return L("No original-state backup exists for") + " " + app + "."
        case .verificationFailed(let detail):
            return L("Read-back verification failed; the original files were restored.") + " " + detail
        case .douyinVerificationFailed(let detail):
            return LilaCopy.localized(
                "抖音写入后回读校验不一致，未执行自动恢复（原始文件备份仍保留，可在本页点「恢复」还原）。详情：\(detail)",
                "Douyin read-back verification did not match after writing. No automatic restore was performed (the original-file backup is kept; use Restore on this page to put it back). Detail: \(detail)")
        case .douyinRocksDBIncomplete(let missing):
            return LilaCopy.localized(
                "rocksdb 副本中玻璃键不完整（缺 \(missing) 个），暂不能写。已停止，未写入任何数据。",
                "The rocksdb copy of the glass key set is incomplete (\(missing) missing); cannot write yet. Nothing was written.")
        case .unknownFormat(let app):
            return LilaCopy.localized(
                "\(app) 配置格式未知，已停止写入以免破坏数据。请更新紫序或目标应用后重试。",
                "\(app) config format is unknown; nothing was written. Update LilaShift or the target app and try again.")
        case .notWritable(let app):
            return LilaCopy.localized(
                "无法写入 \(app) 的数据容器。请先彻底退出 \(app)，确认访问令牌有效后重试。",
                "Could not write to the \(app) data container. Fully quit \(app), check the access token, then try again.")
        case .backupFailed(let app, let detail):
            return LilaCopy.localized(
                "\(app) 原始状态备份失败，未写入任何数据：\(detail)。请把这行提示截图反馈。",
                "Backing up the original \(app) state failed; nothing was written: \(detail). Screenshot this message and send it back.")
        case .writeStageFailed(let app, let stage, let detail):
            return LilaCopy.localized(
                "\(app) 写入失败（阶段：\(stage)）：\(detail)。请先彻底退出 \(app) 后重试；仍失败请确认访问令牌有效，并把这行提示截图反馈。",
                "\(app) write failed (stage: \(stage)): \(detail). Fully quit \(app) and try again; if it persists, check the access token and screenshot this message.")
        case .accessFailed(let detail):
            return detail
        case .tokenInvalid:
            return LilaCopy.localized(
                "访问令牌失效或不覆盖目标应用。请重新粘贴 blobswap 沙盒令牌后重试。",
                "The access token is invalid or does not cover the target app. Paste a fresh blobswap sandbox token and try again.")
        case .notInstalled(let app):
            return LilaCopy.localized(
                "未检测到 \(app) 已安装。请先安装并打开登录一次，再回来开启。",
                "\(app) does not appear to be installed. Install it, open and sign in once, then try again.")
        case .containerNotGenerated(let app):
            return LilaCopy.localized(
                "\(app) 已安装，但数据容器尚未生成或不可读。请打开 \(app) 登录一次、彻底退出后重试；仍失败请确认访问令牌有效。",
                "\(app) is installed but its data container is missing or unreadable. Open it, sign in, fully quit, then retry; if it persists, check the access token.")
        case .underlying(let detail):
            return detail
        }
    }
}

struct AppGlassAccountStatus: Identifiable, Equatable, Sendable {
    /// Opaque per-account tag (hash of the cache directory), never
    /// the raw account identifier.
    let id: String
    let isOn: Bool
    let value: String?
    let locked: Bool
    let hasBackup: Bool
    /// Masked display label (never the raw account identifier
    /// or the opaque hash tag).
    var label: String? = nil
    /// False when the underlying store could not be read, or
    /// the copies found disagree, so no on/off value could be
    /// determined (60000026 honesty pass). A read failure is
    /// not evidence the switch is off: the UI must render such
    /// an account as "unknown", never as off, and `isOn` is
    /// meaningless while this is false.
    var stateKnown: Bool = true
    /// Why the state is unknown, or a caveat on a partially
    /// readable state (shown verbatim under the account row).
    var stateNote: String? = nil
}

struct AppGlassStatus: Equatable, Sendable {
    var accounts: [AppGlassAccountStatus]
    var anyOn: Bool { accounts.contains { $0.isOn } }
    var anyUnknown: Bool { accounts.contains { !$0.stateKnown } }
}

enum AppGlassStore {
    private static let containersRoot = "/private/var/mobile/Containers/Data/Application"

    // MARK: - Container discovery

    /// Unified container resolution for every App Liquid Glass
    /// target (2026-12-20; Bilibili reported container-not-found
    /// on device while installed): one channel, same result for
    /// status check and enable, cached briefly so both agree.
    /// 1. Grant the Containers root, list candidates, grant each
    ///    candidate container itself (a root grant does not
    ///    cascade into metadata/marker reads on device).
    /// 2. Metadata MCMMetadataIdentifier match wins.
    /// 3. Otherwise per-app marker files score candidates; only
    ///    a unique top score at/above threshold is accepted —
    ///    ties or weak matches are refused, never guessed.
    /// 4. Empty result is classified with the LaunchServices
    ///    inventory: not installed vs container not generated /
    ///    channel or token failure, in simplified Chinese.
    private static var containerCache: [String: (at: Date, paths: [String])] = [:]
    private static var installedCache: (at: Date, ids: Set<String>)?

    /// Cap on per-container identifications in the fallback
    /// root walk (60000017), mirroring FunContainers'
    /// `maxResidualIdentifications`: the shared inventory
    /// normally maps every installed app, so a walk that has
    /// identified this many containers without finding the
    /// target is on a pathological device and stops instead of
    /// granting its way through hundreds more.
    private static let maxFallbackIdentifications = 512

    static func containers(for bundleID: String) throws -> [String] {
        if let hit = containerCache[bundleID],
           Date().timeIntervalSince(hit.at) < 60, !hit.paths.isEmpty {
            return hit.paths
        }
        Hotd0g.consumeSavedTokens()
        // Manifest first (60000017): the shared LaunchServices
        // inventory (ContainerInventory) maps bundle ID →
        // container authoritatively, so the common case never
        // walks the container root at all — one grant per found
        // container, nothing else. The root walk below remains
        // only for apps the inventory does not map.
        let manifestPaths = ContainerInventory.containers(for: bundleID)
        if !manifestPaths.isEmpty {
            for container in manifestPaths {
                try? Hotd0g.grant(container)
            }
            containerCache[bundleID] = (Date(), manifestPaths)
            return manifestPaths
        }
        // GX generic resolution before the root walk (60000027):
        // when the inventory snapshot misses an app, the GX
        // resolver still finds its container through the launch
        // cache, an inventory hint, or the inode scan — each
        // verified by lease + container identity, none of which
        // needs the container root. The root grant below is
        // refused with EPERM on iOS 27.0.1 (60000026 device
        // report, Douyin probe), so the walk is now the last
        // resort instead of the second step.
        if let resolved = GXCustomizationAccess.resolveDataContainer(for: bundleID) {
            try? Hotd0g.grant(resolved)
            containerCache[bundleID] = (Date(), [resolved])
            return [resolved]
        }
        do {
            try Hotd0g.grant(containersRoot)
        } catch {
            if !Hotd0g.hasTokenCoverage(for: containersRoot) && !Hotd0g.isUnsandboxed {
                // Tier-aware: this used to throw `.tokenInvalid`
                // for EVERY signing, sending bound-bundle /
                // wildcard / free-dev users — whose shim grants
                // by itself and who never paste a token — to
                // re-paste a token that could not change the
                // outcome (60000007 device report, bound-bundle
                // iOS 27.3.1). FacetAccessTier names the real
                // channel failure for direct tiers and reserves
                // the token remedy for the random-bundle tier.
                throw accessError(underlying: error, target: containersRoot)
            }
        }
        let listing = Hotd0g.listDirectoryDetailed(containersRoot)
        let entries = listing.names
        var metadataMatches: [String] = []
        var scored: [(path: String, score: Int)] = []
        var grantFailures = 0
        var lastGrantError: Error?
        var identifications = 0
        for entry in entries {
            // Cooperative stop (60000017): a caller with a page
            // deadline can abandon the walk between containers
            // instead of being parked by it.
            if Task.isCancelled { throw CancellationError() }
            guard identifications < maxFallbackIdentifications else { break }
            identifications += 1
            let container = containersRoot + "/" + entry
            do {
                try Hotd0g.grant(container)
            } catch {
                // 60000009 (F-09): grant failures used to be
                // swallowed whole (`try?`), so when EVERY
                // per-container grant failed, the empty result
                // was classified "app not installed / container
                // not generated" and the user was sent to
                // reinstall an installed app (the 60000007
                // Bilibili field report's shape).
                grantFailures += 1
                lastGrantError = error
            }
            if let id = metadataIdentifier(of: container) {
                if id == bundleID { metadataMatches.append(container) }
                continue
            }
            let score = markerScore(container, bundleID: bundleID)
            if score >= 2 { scored.append((container, score)) }
        }
        var found = metadataMatches
        if found.isEmpty, let top = scored.map(\.score).max() {
            let best = scored.filter { $0.score == top }.map(\.path)
            // Unique winner only; a tie means ambiguous identity.
            if best.count == 1 { found = best }
        }
        found.sort()
        if found.isEmpty {
            if !entries.isEmpty, grantFailures == entries.count, let lastGrantError {
                throw accessError(underlying: lastGrantError,
                                  target: containersRoot)
            }
            throw emptyContainerError(bundleID: bundleID,
                                      listed: !entries.isEmpty,
                                      listError: listing.error)
        }
        containerCache[bundleID] = (Date(), found)
        return found
    }

    /// The one mapping from an underlying channel failure to
    /// the error the UI shows, classified by signing tier
    /// (`FacetAccessTier`): direct signings get the real failure
    /// (and an explicit "not a token problem"), the
    /// random-bundle tier gets the token remedy split by
    /// observed token state, an unread signing gets the real
    /// failure with the uncertainty stated.
    static func accessError(underlying: Error, target: String) -> AppGlassError {
        .accessFailed(FacetAccessTier.failureText(
            underlying: underlying.localizedDescription, target: target))
    }

    private static func emptyContainerError(bundleID: String, listed: Bool,
                                            listError: String?) -> AppGlassError {
        let name = AppGlassCatalog.all.first { $0.bundleID == bundleID }
            .map { L($0.name) } ?? bundleID
        if !listed {
            // The root itself could not be listed: a channel
            // failure, classified by tier — previously this
            // returned `.tokenInvalid` whenever no pasted token
            // covered the root, which is exactly the direct
            // tiers' normal state, so users who never need a
            // token were told to paste one.
            return .accessFailed(FacetAccessTier.failureText(
                underlying: listError ?? L("The container root could not be listed."),
                target: containersRoot))
        }
        if let installed = installedBundleIDs() {
            return installed.contains(bundleID)
                ? .containerNotGenerated(name) : .notInstalled(name)
        }
        return .containerNotFound(name)
    }

    /// Installed bundle IDs from the verified LaunchServices
    /// store (same channel as Duo adaptation); nil when the
    /// store cannot be read, so classification stays honest.
    private static func installedBundleIDs() -> Set<String>? {
        if let hit = installedCache, Date().timeIntervalSince(hit.at) < 300 {
            return hit.ids
        }
        guard let apps = try? DuoAdaptationEngine.loadApps(), !apps.isEmpty
        else { return nil }
        let ids = Set(apps.map(\.bundleID))
        installedCache = (Date(), ids)
        return ids
    }

    static func metadataIdentifier(of container: String) -> String? {
        for name in [".com.apple.mobile_container_manager.metadata.plist",
                     "com.apple.mobile_container_manager.metadata.plist"] {
            guard let data = (try? Hotd0g.readOptional(container + "/" + name)) ?? nil,
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [String: Any],
                  let id = plist["MCMMetadataIdentifier"] as? String,
                  !id.isEmpty else { continue }
            return id
        }
        return nil
    }

    /// Marker weights: 2 = unique to the app, 1 = corroborating.
    /// Threshold is 2 with a unique top score (see containers()).
    private static func markerScore(_ container: String, bundleID: String) -> Int {
        func has(_ relative: String) -> Bool {
            Hotd0g.fileExists(container + "/" + relative)
        }
        switch bundleID {
        case AppGlassCatalog.wechat.bundleID:
            return (has("Library/WechatPrivate") ? 2 : 0)
                + (has("Documents/mmdatastorage") ? 1 : 0)
                + (has("Library/Preferences/com.tencent.xin.plist") ? 1 : 0)
        case AppGlassCatalog.qq.bundleID:
            return (has("Library/Preferences/com.tencent.mqq.plist") ? 2 : 0)
                + (has("Documents/mmkv") ? 1 : 0)
        case AppGlassCatalog.taobao.bundleID:
            return (has("Library/Preferences/com.taobao.taobao4iphone.plist") ? 2 : 0)
                + (has("Documents/orange_storage") ? 1 : 0)
        case AppGlassCatalog.xhs.bundleID:
            return (has("Library/Preferences/com.xingin.discover.plist") ? 2 : 0)
                + (has("Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter") ? 1 : 0)
        case AppGlassCatalog.bilibili.bundleID, AppGlassCatalog.bilibiliIntl.bundleID:
            // dd_core_data.plist alone is not unique enough; it
            // counts when it parses with prod_data, or alongside
            // the edition's own preference plist (the old AND
            // rule missed containers where only one file exists
            // yet). Both editions share the store file; their
            // own prefs plist tells them apart.
            let ownPrefs = bundleID == AppGlassCatalog.bilibili.bundleID
                ? "Library/Preferences/tv.danmaku.bilianime.plist"
                : "Library/Preferences/com.bilibili.inter.plist"
            var score = has(ownPrefs) ? 2 : 0
            if let data = (try? Hotd0g.readOptional(
                    container + "/Library/Preferences/dd_core_data.plist")) ?? nil,
               let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [String: Any],
               plist["prod_data"] != nil {
                score += 2
            }
            return score
        case AppGlassCatalog.weibo.bundleID:
            return (has("Library/Preferences/com.sina.weibo.plist") ? 2 : 0)
        case AppGlassCatalog.x.bundleID:
            return (has("Documents/com.twitter.TFSFeatureSwitches.config") ? 2 : 0)
                + (has("Library/Preferences/com.atebits.Tweetie2.plist") ? 1 : 0)
        case AppGlassCatalog.wecom.bundleID:
            return (has("Library/Preferences/com.tencent.ww.plist") ? 2 : 0)
                + (has("Documents/MMappedKV/mmkv.default") ? 1 : 0)
        case AppGlassCatalog.douyin.bundleID:
            return (has("Library/Preferences/com.ss.iphone.ugc.Aweme.plist") ? 2 : 0)
        case AppGlassCatalog.tiktok.bundleID:
            return (has("Library/Preferences/com.zhiliaoapp.musically.plist") ? 2 : 0)
                + (has("Library/AWEStorage") ? 1 : 0)
        case AppGlassCatalog.dianping.bundleID:
            return (has("Library/Preferences/com.dianping.dpscope.plist") ? 2 : 0)
                + (has("Documents/com.cipstorage.archiver") ? 1 : 0)
        case AppGlassCatalog.jd.bundleID:
            return (has("Library/Preferences/com.360buy.jdmobile.plist") ? 2 : 0)
                + (has("Library/Caches/JDMobileConfig") ? 1 : 0)
        case AppGlassCatalog.youtube.bundleID:
            return (has("Library/Preferences/com.google.ios.youtube.plist") ? 2 : 0)
                + (has("Library/Application Support/com.youtube.AppScoped.BlobStore") ? 1 : 0)
        default:
            return 0
        }
    }

    // MARK: - Backup location (this app's Documents)

    static func backupDirectory(appID: String, tag: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppGlassBackups")
            .appendingPathComponent(appID)
            .appendingPathComponent(tag)
    }

    /// Stable opaque tag for a cache directory / container path.
    static func tag(for path: String) -> String {
        // FNV-1a; only used to name backup folders, not for security.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(format: "%012llx", hash & 0xFFFF_FFFF_FFFF)
    }

    // MARK: - WeChat

    /// mmexpt directories across all WeChat containers/accounts.
    static func weChatExptDirectories() throws -> [String] {
        let containers = try containers(for: AppGlassCatalog.wechat.bundleID)
        guard !containers.isEmpty else {
            throw AppGlassError.containerNotFound(L("WeChat"))
        }
        var dirs: [String] = []
        for container in containers {
            for base in ["Library/WechatPrivate", "Library/Caches"] {
                let root = container + "/" + base
                for account in Hotd0g.listDirectory(root) {
                    let dir = root + "/" + account + "/mmexpt"
                    if Hotd0g.fileExists(dir + "/" + WeChatExptEngine.keyCacheName)
                        || Hotd0g.fileExists(dir + "/" + WeChatExptEngine.fallbackKeyCacheName) {
                        dirs.append(dir)
                    }
                }
            }
        }
        let unique = Array(Set(dirs)).sorted()
        guard !unique.isEmpty else {
            throw AppGlassError.cacheNotFound(L("WeChat"))
        }
        return unique
    }

    struct WeChatCacheFiles {
        var keyPath: String
        var itemPath: String
        var keyData: Data
        var itemData: Data
    }

    static func readWeChatCache(dir: String) throws -> WeChatCacheFiles {
        for (keyName, itemName) in [
            (WeChatExptEngine.keyCacheName, WeChatExptEngine.itemCacheName),
            (WeChatExptEngine.fallbackKeyCacheName, WeChatExptEngine.fallbackItemCacheName),
        ] {
            let keyPath = dir + "/" + keyName
            let itemPath = dir + "/" + itemName
            if let keyData = try Hotd0g.readOptional(keyPath),
               let itemData = try Hotd0g.readOptional(itemPath) {
                return WeChatCacheFiles(keyPath: keyPath, itemPath: itemPath,
                                        keyData: keyData, itemData: itemData)
            }
        }
        throw AppGlassError.cacheNotFound(L("WeChat"))
    }

    static func weChatLocked(dir: String) -> Bool {
        [WeChatExptEngine.keyCacheName, WeChatExptEngine.itemCacheName]
            .contains { Hotd0g.isLocked(dir + "/" + $0) == true }
    }

    static func setWeChatLocked(dir: String, locked: Bool) {
        for name in [WeChatExptEngine.keyCacheName, WeChatExptEngine.itemCacheName,
                     WeChatExptEngine.fallbackKeyCacheName,
                     WeChatExptEngine.fallbackItemCacheName] {
            let path = dir + "/" + name
            if Hotd0g.fileExists(path) {
                try? Hotd0g.setLocked(path, locked)
            }
        }
    }

    static func weChatStatus() throws -> AppGlassStatus {
        var accounts: [AppGlassAccountStatus] = []
        for dir in try weChatExptDirectories() {
            let cache = try readWeChatCache(dir: dir)
            let state = try WeChatExptEngine.state(
                key: WeChatExptEngine.liquidGlassKey,
                keyData: cache.keyData, itemData: cache.itemData)
            let backup = backupDirectory(appID: "wechat", tag: tag(for: dir))
                .appendingPathComponent("state.plist")
            accounts.append(AppGlassAccountStatus(
                id: tag(for: dir), isOn: state.isOn, value: state.value,
                locked: weChatLocked(dir: dir),
                hasBackup: FileManager.default.fileExists(atPath: backup.path)))
        }
        return AppGlassStatus(accounts: accounts)
    }

    /// Snapshot the pre-edit state once; later enables keep the
    /// first snapshot so restore returns to the true original.
    private static func snapshotWeChatIfNeeded(dir: String, cache: WeChatCacheFiles) throws {
        let folder = backupDirectory(appID: "wechat", tag: tag(for: dir))
        let stateURL = folder.appendingPathComponent("state.plist")
        guard !FileManager.default.fileExists(atPath: stateURL.path) else { return }
        let state = try WeChatExptEngine.state(
            key: WeChatExptEngine.liquidGlassKey,
            keyData: cache.keyData, itemData: cache.itemData)
        var record: [String: Any] = ["exists": state.exists, "dir": dir]
        if let exptId = state.exptId { record["exptId"] = exptId }
        if let itemBytes = state.itemBytes { record["itemBytes"] = itemBytes }
        if let value = state.value { record["value"] = value }
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: record, format: .binary, options: 0)
        try data.write(to: stateURL, options: .atomic)
        // Full-file copies as a second line of defence.
        try cache.keyData.write(
            to: folder.appendingPathComponent(WeChatExptEngine.keyCacheName),
            options: .atomic)
        try cache.itemData.write(
            to: folder.appendingPathComponent(WeChatExptEngine.itemCacheName),
            options: .atomic)
    }

    /// Write both cache files (item first, so the key table never
    /// points at a missing item), verify by read-back, roll back on
    /// any mismatch.
    static func writeWeChatCache(dir: String, cache: WeChatCacheFiles,
                                         outcome: WeChatExptWriteOutcome) throws {
        do {
            try Hotd0g.write(cache.itemPath, outcome.itemData)
            guard try Hotd0g.readOptional(cache.itemPath) == outcome.itemData else {
                throw AppGlassError.verificationFailed(WeChatExptEngine.itemCacheName)
            }
            try Hotd0g.write(cache.keyPath, outcome.keyData)
            guard try Hotd0g.readOptional(cache.keyPath) == outcome.keyData else {
                throw AppGlassError.verificationFailed(WeChatExptEngine.keyCacheName)
            }
        } catch {
            try? Hotd0g.write(cache.keyPath, cache.keyData)
            try? Hotd0g.write(cache.itemPath, cache.itemData)
            throw error
        }
    }

    static func setWeChatEnabled(_ enabled: Bool, lockAfterEnable: Bool = true) throws -> AppGlassStatus {
        var failures: [String] = []
        for dir in try weChatExptDirectories() {
            do {
                let cache = try readWeChatCache(dir: dir)
                if enabled {
                    try snapshotWeChatIfNeeded(dir: dir, cache: cache)
                    setWeChatLocked(dir: dir, locked: false)
                    let outcome = try WeChatExptEngine.write(
                        key: WeChatExptEngine.liquidGlassKey, value: "1",
                        keyData: cache.keyData, itemData: cache.itemData)
                    try writeWeChatCache(dir: dir, cache: cache, outcome: outcome)
                    // Lock after enabling, as upstream does
                    // unconditionally (ZBWeChatStore): without it
                    // WeChat's next experiment refresh rewrites
                    // the cache and the switch silently reverts.
                    // Callers can still opt out per call; the UI
                    // toggle defaults on (audit 2026-12-26).
                    if lockAfterEnable {
                        setWeChatLocked(dir: dir, locked: true)
                    }
                } else {
                    try restoreWeChat(dir: dir, cache: cache, removeSnapshot: true)
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if !failures.isEmpty {
            throw AppGlassError.underlying(failures.joined(separator: "\n"))
        }
        return try weChatStatus()
    }

    // MARK: - WeChat insert path (separate from the regular write)
    //
    // For accounts the experiment never reached: the key is not
    // in the cache at all, so the regular write/migrate logic is
    // the wrong tool. The insert path appends one new entry per
    // container, after a whole-file backup of both caches, and
    // verifies the result field by field; any problem rolls both
    // files back from that backup. It is exposed separately in
    // the UI and labelled experimental for that reason.

    /// mmexpt directories including ones whose cache files do not
    /// exist yet (a never-reached account may have the directory
    /// but no experiment cache at all).
    static func weChatExptDirectoriesIncludingUnstarted() -> [String] {
        guard let containers = try? containers(for: AppGlassCatalog.wechat.bundleID) else {
            return []
        }
        var dirs: [String] = []
        for container in containers {
            for base in ["Library/WechatPrivate", "Library/Caches"] {
                let root = container + "/" + base
                for account in Hotd0g.listDirectory(root) {
                    let dir = root + "/" + account + "/mmexpt"
                    if Hotd0g.fileExists(dir) { dirs.append(dir) }
                }
            }
        }
        return Array(Set(dirs)).sorted()
    }

    /// Whole-file backup of both caches under a timestamped
    /// folder that is never overwritten; records which of the
    /// files existed so a rollback can remove created ones.
    private static func backupWeChatFilesForInsert(dir: String, cache: WeChatCacheFiles?) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let folder = backupDirectory(appID: "wechat-insert", tag: tag(for: dir))
            .appendingPathComponent(stamp, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var existed: [String] = []
        if let cache {
            try cache.keyData.write(to: folder.appendingPathComponent("exptappkey.cache"), options: .atomic)
            try cache.itemData.write(to: folder.appendingPathComponent("exptappitem.cache"), options: .atomic)
            existed = ["exptappkey.cache", "exptappitem.cache"]
        }
        try Data(existed.joined(separator: "\n").utf8)
            .write(to: folder.appendingPathComponent("existed.txt"), options: .atomic)
        return folder
    }

    /// Insert the Liquid Glass key for accounts that do not have
    /// it yet. Accounts that already carry the key are skipped
    /// (the regular toggle owns them) and reported as such.
    static func insertWeChatLiquidGlass(lockAfterInsert: Bool = true) throws -> (status: AppGlassStatus, inserted: Int, skipped: Int) {
        let started = weChatExptDirectoriesIncludingUnstarted()
        let known = Set((try? weChatExptDirectories()) ?? [])
        let dirs = Array(Set(started).union(known)).sorted()
        guard !dirs.isEmpty else { throw AppGlassError.cacheNotFound(L("WeChat")) }
        var inserted = 0
        var skipped = 0
        var failures: [String] = []
        for dir in dirs {
            do {
                let cache = try? readWeChatCache(dir: dir)
                let keyData = cache?.keyData ?? Data()
                let itemData = cache?.itemData ?? Data()
                // Parse gate: an archive we cannot read exactly is
                // never touched by the insert path.
                _ = try WeChatExptEngine.parseContainer(keyData)
                _ = try WeChatExptEngine.parseContainer(itemData)
                let backup = try backupWeChatFilesForInsert(dir: dir, cache: cache)
                setWeChatLocked(dir: dir, locked: false)
                let outcome: WeChatExptWriteOutcome
                do {
                    outcome = try WeChatExptEngine.insert(
                        key: WeChatExptEngine.liquidGlassKey, value: "1",
                        keyData: keyData, itemData: itemData)
                } catch WeChatExptError.alreadyPresent(_) {
                    skipped += 1
                    continue
                }
                let files = cache ?? WeChatCacheFiles(
                    keyPath: dir + "/" + WeChatExptEngine.keyCacheName,
                    itemPath: dir + "/" + WeChatExptEngine.itemCacheName,
                    keyData: keyData, itemData: itemData)
                do {
                    if cache == nil {
                        // No cache files yet: create them (item
                        // first, so the key table never points at a
                        // missing item), then byte-compare.
                        try Hotd0g.writeCreating(files.itemPath, outcome.itemData)
                        guard try Hotd0g.readOptional(files.itemPath) == outcome.itemData else {
                            throw AppGlassError.verificationFailed(WeChatExptEngine.itemCacheName)
                        }
                        try Hotd0g.writeCreating(files.keyPath, outcome.keyData)
                        guard try Hotd0g.readOptional(files.keyPath) == outcome.keyData else {
                            throw AppGlassError.verificationFailed(WeChatExptEngine.keyCacheName)
                        }
                    } else {
                        try writeWeChatCache(dir: dir, cache: files, outcome: outcome)
                    }
                    let after = try readWeChatCache(dir: dir)
                    let problems = WeChatExptEngine.verifyInsertion(
                        key: WeChatExptEngine.liquidGlassKey, value: "1",
                        beforeKeyData: keyData, beforeItemData: itemData,
                        afterKeyData: after.keyData, afterItemData: after.itemData)
                    guard problems.isEmpty else {
                        throw AppGlassError.underlying(problems.joined(separator: "; "))
                    }
                } catch {
                    // Roll back from the whole-file backup.
                    if let backupKey = try? Data(contentsOf: backup.appendingPathComponent("exptappkey.cache")),
                       let backupItem = try? Data(contentsOf: backup.appendingPathComponent("exptappitem.cache")) {
                        try? Hotd0g.write(files.keyPath, backupKey)
                        try? Hotd0g.write(files.itemPath, backupItem)
                    }
                    throw error
                }
                if lockAfterInsert { setWeChatLocked(dir: dir, locked: true) }
                inserted += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if inserted == 0 && skipped == 0 && !failures.isEmpty {
            throw AppGlassError.underlying(failures.joined(separator: "\n"))
        }
        return (try weChatStatus(), inserted, skipped)
    }

    static func restoreWeChat() throws -> AppGlassStatus {
        var restored = 0
        var failures: [String] = []
        for dir in try weChatExptDirectories() {
            let stateURL = backupDirectory(appID: "wechat", tag: tag(for: dir))
                .appendingPathComponent("state.plist")
            guard FileManager.default.fileExists(atPath: stateURL.path) else { continue }
            do {
                let cache = try readWeChatCache(dir: dir)
                try restoreWeChat(dir: dir, cache: cache, removeSnapshot: true)
                restored += 1
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if restored == 0 && failures.isEmpty {
            throw AppGlassError.noBackup(L("WeChat"))
        }
        if !failures.isEmpty {
            throw AppGlassError.underlying(failures.joined(separator: "\n"))
        }
        return try weChatStatus()
    }

    private static func restoreWeChat(dir: String, cache: WeChatCacheFiles,
                                      removeSnapshot: Bool) throws {
        setWeChatLocked(dir: dir, locked: false)
        let folder = backupDirectory(appID: "wechat", tag: tag(for: dir))
        let stateURL = folder.appendingPathComponent("state.plist")
        let outcome: WeChatExptWriteOutcome
        if let data = try? Data(contentsOf: stateURL),
           let record = try? PropertyListSerialization.propertyList(
               from: data, options: [], format: nil) as? [String: Any] {
            let existed = record["exists"] as? Bool ?? false
            if existed, let itemBytes = record["itemBytes"] as? Data,
               let exptId = record["exptId"] as? String {
                outcome = try WeChatExptEngine.restore(
                    key: WeChatExptEngine.liquidGlassKey, exptId: exptId,
                    itemBytes: itemBytes, keyData: cache.keyData, itemData: cache.itemData)
            } else if !existed {
                outcome = try WeChatExptEngine.restore(
                    key: WeChatExptEngine.liquidGlassKey, exptId: nil,
                    itemBytes: nil, keyData: cache.keyData, itemData: cache.itemData)
            } else {
                outcome = try WeChatExptEngine.write(
                    key: WeChatExptEngine.liquidGlassKey, value: "0",
                    keyData: cache.keyData, itemData: cache.itemData)
            }
        } else {
            // No snapshot: turning off means removing a synthetic
            // key we may have created, or writing "0" over a
            // server-issued one.
            let state = try WeChatExptEngine.state(
                key: WeChatExptEngine.liquidGlassKey,
                keyData: cache.keyData, itemData: cache.itemData)
            if !state.exists {
                setWeChatLocked(dir: dir, locked: false)
                return
            }
            if let exptId = state.exptId, let numeric = UInt32(exptId),
               numeric >= WeChatExptEngine.syntheticExptIdBase {
                outcome = try WeChatExptEngine.restore(
                    key: WeChatExptEngine.liquidGlassKey, exptId: nil,
                    itemBytes: nil, keyData: cache.keyData, itemData: cache.itemData)
            } else {
                outcome = try WeChatExptEngine.write(
                    key: WeChatExptEngine.liquidGlassKey, value: "0",
                    keyData: cache.keyData, itemData: cache.itemData)
            }
        }
        try writeWeChatCache(dir: dir, cache: cache, outcome: outcome)
        setWeChatLocked(dir: dir, locked: false)
        if removeSnapshot {
            try? FileManager.default.removeItem(at: stateURL)
        }
    }

    // MARK: - QQ (preference plist)

    private static let qqKeyPrefix = "qq_liquid_glass_enabled_"

    private struct QQPlist {
        var container: String
        var path: String
        var data: Data
        var dict: [String: Any]
        var accountKeys: [String] {
            dict.keys.filter { $0.hasPrefix(qqKeyPrefix) }.sorted()
        }

        /// Trusted UINs only (cross-checked 2026-12-20 against
        /// GlassForSlabs ZBQQStore / LiquidGlassHelper QQGlass):
        /// existing switch keys in prefs, UnitedConfig storage
        /// file names under Documents/mmkv, and the signed-in
        /// account from prefs when its storage file exists.
        /// Directory names and hashes are never treated as UINs.
        var uins: [String] {
            var found: [String] = []
            func add(_ uin: String?) {
                guard let uin, (5...15).contains(uin.count),
                      uin.allSatisfy({ $0.isNumber && $0.isASCII }),
                      !found.contains(uin) else { return }
                found.append(uin)
            }
            for key in accountKeys { add(String(key.dropFirst(qqKeyPrefix.count))) }
            let mmkvDir = container + "/Documents/mmkv"
            for name in Hotd0g.listDirectory(mmkvDir)
            where name.hasSuffix("_mmkv.UnitedConfig.storage") {
                add(String(name.dropLast("_mmkv.UnitedConfig.storage".count)))
            }
            for key in ["msgListSnapshotUin", "GuildPostLaunchLastLoginUinKey"] {
                let value = (dict[key] as? String)
                    ?? (dict[key] as? NSNumber)?.stringValue
                if let value,
                   Hotd0g.fileExists(mmkvDir + "/\(value)_mmkv.UnitedConfig.storage") {
                    add(value)
                }
            }
            return found.sorted()
        }
    }

    private static func readQQ() throws -> [QQPlist] {
        let containers = try containers(for: AppGlassCatalog.qq.bundleID)
        guard !containers.isEmpty else {
            throw AppGlassError.containerNotFound("QQ")
        }
        var result: [QQPlist] = []
        for container in containers {
            let path = container + "/Library/Preferences/com.tencent.mqq.plist"
            guard let data = try Hotd0g.readOptional(path),
                  let dict = try? PropertyListSerialization.propertyList(
                      from: data, options: [], format: nil) as? [String: Any]
            else { continue }
            result.append(QQPlist(container: container, path: path,
                                  data: data, dict: dict))
        }
        guard !result.isEmpty else {
            throw AppGlassError.cacheNotFound("QQ")
        }
        return result
    }

    // MARK: - QQ (ported GlassForSlabs writer, Upstream/ZBQQStore)

    /// One upstream inspection, shared by QQ status and the
    /// write-path routing below. The ported writer (preference
    /// key as the main switch + UnitedConfig MMKV dual-write
    /// with CRC-checked codec, per-account baseline backups)
    /// is authoritative whenever it can reach the QQ container;
    /// the legacy Swift writer remains only for containers the
    /// upstream metadata scan cannot find, mirroring the
    /// Douyin routing in AppGlassDouyin.swift.
    private static func qqUpstreamInspect() -> ZBResult {
        let log = NSMutableString()
        let r = ZBQQStore.inspect(withLog: log)
        FacetLog.shared.append("[qq-upstream] inspect\n\(log)")
        return r
    }

    private static func qqUpstreamBackupExists(uin: String) -> Bool {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backups/QQ")
            .appendingPathComponent(uin)
            .appendingPathComponent("OriginalSettings.plist")
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func qqStatus() throws -> AppGlassStatus {
        let r = qqUpstreamInspect()
        guard r.ok else { return try qqStatusLegacy() }
        let upstreamAccounts = (r.info["accounts"] as? [NSDictionary]) ?? []
        var accounts: [AppGlassAccountStatus] = []
        for entry in upstreamAccounts {
            guard let uin = entry["account"] as? String else { continue }
            let on = (entry["enabled"] as? NSNumber)?.boolValue ?? false
            accounts.append(AppGlassAccountStatus(
                id: "qq-" + uin, isOn: on, value: on ? "1" : "0",
                locked: false,
                hasBackup: qqUpstreamBackupExists(uin: uin),
                label: LilaCopy.localized("账号 ····\(uin.suffix(4))",
                                          "Account ····\(uin.suffix(4))")))
        }
        if accounts.isEmpty {
            // The container was found but no account could be
            // read. Label it as unrecognised instead of letting
            // it render as a plain "off" account, which reads as
            // "installed and disabled" and hides access problems
            // (audit 2026-12-26, QQ D7).
            accounts.append(AppGlassAccountStatus(
                id: "qq", isOn: false, value: nil, locked: false,
                hasBackup: false,
                label: LilaCopy.localized("未识别到 QQ 账号",
                                          "No QQ account recognised"),
                stateKnown: false,
                stateNote: LilaCopy.localized(
                    "容器已找到，但账号列表读不到，无法判定开关状态（未判定为关闭）。",
                    "The container was found but no account could be read; the switch state cannot be determined (not treated as off).")))
        }
        return AppGlassStatus(accounts: accounts)
    }

    private static func qqStatusLegacy() throws -> AppGlassStatus {
        var accounts: [AppGlassAccountStatus] = []
        for plist in try readQQ() {
            let backup = backupDirectory(appID: "qq", tag: tag(for: plist.container))
                .appendingPathComponent("state.plist")
            let hasBackup = FileManager.default.fileExists(atPath: backup.path)
            // Report the real immutable flag: a locked prefs
            // plist is exactly what used to make enable fail
            // with a misleading generic error.
            let locked = Hotd0g.isLocked(plist.path) ?? false
            if plist.uins.isEmpty {
                // Same honesty rule as the upstream path: an
                // unread account list is "unrecognised", not a
                // plain off account (60000026).
                accounts.append(AppGlassAccountStatus(
                    id: tag(for: plist.container), isOn: false, value: nil,
                    locked: locked, hasBackup: hasBackup,
                    label: LilaCopy.localized("未识别到 QQ 账号",
                                              "No QQ account recognised"),
                    stateKnown: false,
                    stateNote: LilaCopy.localized(
                        "账号列表读不到，无法判定开关状态（未判定为关闭）。",
                        "No account could be read; the switch state cannot be determined (not treated as off).")))
            }
            for uin in plist.uins {
                let key = qqKeyPrefix + uin
                let on = (plist.dict[key] as? NSNumber)?.boolValue ?? false
                accounts.append(AppGlassAccountStatus(
                    id: tag(for: plist.container + key), isOn: on,
                    value: on ? "1" : "0", locked: locked, hasBackup: hasBackup,
                    label: LilaCopy.localized("账号 ····\(uin.suffix(4))",
                                              "Account ····\(uin.suffix(4))")))
            }
        }
        return AppGlassStatus(accounts: accounts)
    }

    /// Backup record for the QQ switch keys. Absent keys are
    /// listed under "absent", never stored as NSNull: Cocoa
    /// property-list serialization cannot encode NSNull, so a
    /// record containing it always threw before any byte was
    /// written (on device every account key was absent, so
    /// enable always failed at backup with a system-localised
    /// destination error). Only plist-safe types go in.
    static func qqBackupRecord(dict: [String: Any], uins: [String]) -> [String: Any] {
        var values: [String: Any] = [:]
        var absent: [String] = []
        for uin in uins {
            let key = qqKeyPrefix + uin
            if let value = dict[key] {
                values[key] = value
            } else {
                absent.append(key)
            }
        }
        return ["values": values, "absent": absent]
    }

    /// Restore plan from a backup record: keys to put back and
    /// keys to remove. Also reads the legacy flat record
    /// (key -> value, NSNull for absent) written by builds
    /// where every key happened to exist.
    static func qqBackupRestorePlan(
        record: [String: Any]
    ) -> (assignments: [String: Any], absentKeys: [String]) {
        if let values = record["values"] as? [String: Any] {
            return (values, record["absent"] as? [String] ?? [])
        }
        var assignments: [String: Any] = [:]
        var absentKeys: [String] = []
        for (key, value) in record {
            if value is NSNull {
                absentKeys.append(key)
            } else {
                assignments[key] = value
            }
        }
        return (assignments, absentKeys)
    }

    /// Simplified-Chinese stage + error domain/code. The raw
    /// localizedDescription follows the system language (it
    /// surfaced in Traditional Chinese on device) and names
    /// neither the stage nor an actionable cause.
    static func backupErrorDetail(stage: String, error: Error) -> String {
        let nsError = error as NSError
        return LilaCopy.localized(
            "阶段：\(stage)，错误 \(nsError.domain) \(nsError.code)",
            "stage: \(stage), error \(nsError.domain) \(nsError.code)")
    }

    static func setQQEnabled(_ enabled: Bool) throws -> AppGlassStatus {
        if qqUpstreamInspect().ok {
            let log = NSMutableString()
            let r = ZBQQStore.setEnabled(enabled, log: log)
            FacetLog.shared.append("[qq-upstream] setEnabled(\(enabled))\n\(log)")
            guard r.ok else {
                throw AppGlassError.writeStageFailed(
                    app: "QQ", stage: "upstream writer", detail: r.message)
            }
            return try qqStatus()
        }
        return try setQQEnabledLegacy(enabled)
    }

    private static func setQQEnabledLegacy(_ enabled: Bool) throws -> AppGlassStatus {
        var changed = 0
        for var plist in try readQQ() {
            guard !plist.uins.isEmpty else { continue }
            // Snapshot original values once, before the first
            // write; absent keys are listed so restore removes
            // keys we created.
            let folder = backupDirectory(appID: "qq", tag: tag(for: plist.container))
            let stateURL = folder.appendingPathComponent("state.plist")
            if !FileManager.default.fileExists(atPath: stateURL.path) {
                let record = qqBackupRecord(dict: plist.dict, uins: plist.uins)
                var stage = LilaCopy.localized("创建备份目录", "create backup directory")
                do {
                    // A stray file where a backup directory
                    // belongs (our own Documents namespace)
                    // blocks createDirectory; clear it first.
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(
                        atPath: folder.path, isDirectory: &isDirectory),
                       !isDirectory.boolValue {
                        try FileManager.default.removeItem(at: folder)
                    }
                    try FileManager.default.createDirectory(
                        at: folder, withIntermediateDirectories: true)
                    stage = LilaCopy.localized("序列化备份记录", "serialise backup record")
                    let data = try PropertyListSerialization.data(
                        fromPropertyList: record, format: .binary, options: 0)
                    stage = LilaCopy.localized("写入备份文件", "write backup file")
                    // Direct write, not .atomic: the atomic temp
                    // file + rename can fail with a destination
                    // error the user cannot act on. This snapshot
                    // lives in our own Documents; a failure here
                    // is a backup problem, never a QQ container
                    // or token problem, and is reported as such.
                    guard FileManager.default.createFile(
                        atPath: stateURL.path, contents: data) else {
                        throw AppGlassError.backupFailed(
                            app: "QQ",
                            detail: LilaCopy.localized(
                                "阶段：写入备份文件，createFile 返回失败",
                                "stage: write backup file, createFile returned false"))
                    }
                } catch let error as AppGlassError {
                    throw error
                } catch {
                    throw AppGlassError.backupFailed(
                        app: "QQ",
                        detail: backupErrorDetail(stage: stage, error: error))
                }
            }
            var expected: [String: NSNumber] = [:]
            for uin in plist.uins {
                plist.dict[qqKeyPrefix + uin] = NSNumber(value: enabled)
                expected[qqKeyPrefix + uin] = NSNumber(value: enabled)
            }
            try writeQQ(plist, expected: expected, absentKeys: [])
            // Legacy gray switch in each account's UnitedConfig
            // MMKV: best-effort only (the pref key is the main
            // switch on current QQ). A gray failure must not
            // report the whole write as failed after the pref
            // already landed.
            for uin in plist.uins {
                try? setQQGray(container: plist.container, uin: uin, enabled: enabled)
            }
            changed += 1
        }
        guard changed > 0 else { throw AppGlassError.noAccountKey("QQ") }
        return try qqStatus()
    }

    /// The two MMKV switch keys inside
    /// Documents/mmkv/<uin>_mmkv.UnitedConfig.storage (+ .crc):
    /// the gray key qq_liquid_glass_enabled_key_switch and the
    /// system-style key quiswitch_use_liquid_glass_system_style_key_switch.
    /// QQ's UnitedConfig is MMKV v4-v7 (not the v3 layout the
    /// Xiaohongshu codec handles): append entries at the end of
    /// the effective payload and update data[0] / meta CRC+size.
    /// Aligned with blzs (audit 2026-12-26 D1/D2): a missing key
    /// is inserted, not skipped — an account that never entered
    /// the gray rollout has neither key, and pref-only writes
    /// were exactly the "no effect" reports. A present value
    /// that is not one byte is still skipped, never guessed.
    private static func setQQGray(container: String, uin: String, enabled: Bool) throws {
        let storage = container
            + "/Documents/mmkv/\(uin)_mmkv.UnitedConfig.storage"
        guard let data = try Hotd0g.readOptional(storage),
              let meta = try Hotd0g.readOptional(storage + ".crc") else { return }
        func u32(_ bytes: Data, _ at: Int) -> UInt32 {
            bytes.withUnsafeBytes {
                UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))
            }
        }
        guard data.count >= 8, data.count <= 64 * 1024 * 1024,
              meta.count >= 0x70, meta.count <= 0x10000 else {
            throw AppGlassError.unknownFormat("QQ")
        }
        let version = u32(meta, 4)
        let effective = Int(u32(meta, 0x1C))
        guard (4...7).contains(version), effective > 0,
              effective <= data.count - 4,
              u32(data, 0) == UInt32(effective),
              AppGlassMMKV.crc32(data.subdata(in: 4..<(4 + effective))) == u32(meta, 0),
              !(version >= 5 && meta.count > 0x68 && meta[0x68] & 1 != 0),
              meta[0x0C..<0x1C].allSatisfy({ $0 == 0 }) else {
            throw AppGlassError.unknownFormat("QQ")
        }
        // Parse entries; find the existing gray value.
        let bytes = [UInt8](data)
        var pos = 4
        let end = 4 + effective
        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift = 0
            while pos < end, shift <= 63 {
                let byte = bytes[pos]
                pos += 1
                if shift < 64 { result |= UInt64(byte & 0x7F) << shift }
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        guard varint() != nil else { throw AppGlassError.unknownFormat("QQ") }
        var existingGray: Data?
        var existingStyle: Data?
        var count = 0
        while pos < end {
            count += 1
            guard count <= 200_000, let keySize = varint(),
                  keySize > 0, keySize <= 4096, Int(keySize) <= end - pos,
                  let key = String(bytes: bytes[pos..<(pos + Int(keySize))],
                                   encoding: .utf8) else {
                throw AppGlassError.unknownFormat("QQ")
            }
            pos += Int(keySize)
            guard let valueSize = varint(), valueSize <= 0xFF_FFFF,
                  Int(valueSize) <= end - pos else {
                throw AppGlassError.unknownFormat("QQ")
            }
            let value = valueSize > 0
                ? Data(bytes[pos..<(pos + Int(valueSize))]) : nil
            if key == "qq_liquid_glass_enabled_key_switch" {
                existingGray = value
            } else if key == "quiswitch_use_liquid_glass_system_style_key_switch" {
                existingStyle = value
            }
            pos += Int(valueSize)
        }
        guard pos == end else { throw AppGlassError.unknownFormat("QQ") }
        let target = Data([enabled ? 1 : 0])
        var entry = Data()
        func appendVarint(_ value: UInt64) {
            var v = value
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                entry.append(byte)
            } while v != 0
        }
        // Append one record per key that is missing (insert) or
        // holds a different one-byte value (override). A present
        // value of any other shape is left untouched.
        func appendEntry(forKey key: String, existing: Data?) {
            if let existing {
                guard existing.count == 1, existing != target else { return }
            }
            let keyData = Data(key.utf8)
            appendVarint(UInt64(keyData.count))
            entry.append(keyData)
            appendVarint(1)
            entry.append(target)
        }
        appendEntry(forKey: "qq_liquid_glass_enabled_key_switch", existing: existingGray)
        appendEntry(forKey: "quiswitch_use_liquid_glass_system_style_key_switch", existing: existingStyle)
        guard !entry.isEmpty else { return }
        let newEffective = effective + entry.count
        var newData = data
        if newData.count < newEffective + 4 {
            let grown = (newEffective + 4 + 0x4003) & ~0x3FFF
            newData.count = grown
        }
        newData.replaceSubrange((4 + effective)..<(4 + newEffective), with: entry)
        var sizeLE = UInt32(newEffective).littleEndian
        withUnsafeBytes(of: &sizeLE) { newData.replaceSubrange(0..<4, with: $0) }
        var newMeta = meta
        var digestLE = AppGlassMMKV.crc32(
            newData.subdata(in: 4..<(4 + newEffective))).littleEndian
        withUnsafeBytes(of: &digestLE) { newMeta.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: &sizeLE) { newMeta.replaceSubrange(0x1C..<0x20, with: $0) }
        try writeVerified([(storage, newData), (storage + ".crc", newMeta)],
                          originals: [(storage, data), (storage + ".crc", meta)])
    }

    static func restoreQQ() throws -> AppGlassStatus {
        let log = NSMutableString()
        let r = ZBQQStore.restoreLog(log)
        FacetLog.shared.append("[qq-upstream] restore\n\(log)")
        if r.ok { return try qqStatus() }
        return try restoreQQLegacy()
    }

    private static func restoreQQLegacy() throws -> AppGlassStatus {
        var restored = 0
        for var plist in try readQQ() {
            let stateURL = backupDirectory(appID: "qq", tag: tag(for: plist.container))
                .appendingPathComponent("state.plist")
            guard let data = try? Data(contentsOf: stateURL),
                  let record = try? PropertyListSerialization.propertyList(
                      from: data, options: [], format: nil) as? [String: Any]
            else { continue }
            let plan = qqBackupRestorePlan(record: record)
            var expected: [String: NSNumber] = [:]
            for key in plan.absentKeys {
                plist.dict.removeValue(forKey: key)
            }
            for (key, value) in plan.assignments {
                plist.dict[key] = value
                if let number = value as? NSNumber {
                    expected[key] = number
                }
            }
            let absentKeys = plan.absentKeys
            try writeQQ(plist, expected: expected, absentKeys: absentKeys)
            try? FileManager.default.removeItem(at: stateURL)
            restored += 1
        }
        guard restored > 0 else { throw AppGlassError.noBackup("QQ") }
        return try qqStatus()
    }

    /// True when an underlying error text means permission was
    /// denied. The shim/Darwin path reports strerror text such
    /// as "Operation not permitted (open)" or "Permission
    /// denied (open)", never the symbolic EPERM/EACCES names;
    /// matching only the symbols misclassified every real
    /// permission failure as a generic container error.
    static func isPermissionDeniedText(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("operation not permitted")
            || lower.contains("permission denied")
            || lower.contains("eperm")
            || lower.contains("eacces")
            || lower.contains("permission")
    }

    /// Semantic read-back check for the QQ prefs plist: parse
    /// the bytes and compare only the switch keys we own.
    /// Byte equality is wrong here — cfprefsd may normalise
    /// the file (key order, added keys) between write and
    /// read, which used to fail verification and roll back a
    /// write that had actually landed.
    static func qqPlistMatches(_ data: Data,
                               expected: [String: NSNumber],
                               absentKeys: [String]) -> Bool {
        guard let dict = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return false }
        for (key, value) in expected {
            guard let actual = dict[key] as? NSNumber,
                  actual.boolValue == value.boolValue else { return false }
        }
        for key in absentKeys where dict[key] != nil { return false }
        return true
    }

    private static func writeQQ(_ plist: QQPlist,
                                expected: [String: NSNumber],
                                absentKeys: [String]) throws {
        let data: Data
        do {
            data = try PropertyListSerialization.data(
                fromPropertyList: plist.dict, format: .binary, options: 0)
        } catch {
            throw AppGlassError.unknownFormat("QQ")
        }
        // Explicitly grant the container and its Preferences
        // directory before writing; a grant on the Containers
        // root does not cascade into this directory on device.
        let prefsDir = (plist.path as NSString).deletingLastPathComponent
        for target in [plist.container, prefsDir] {
            do {
                try Hotd0g.grant(target)
            } catch {
                if !Hotd0g.hasTokenCoverage(for: target)
                    && !Hotd0g.isUnsandboxed {
                    // Every tier goes through FacetAccessTier
                    // (60000009, F-10): the token tier used to get
                    // the one-size `.tokenInvalid` text here, which
                    // merged never-imported / stale-after-reboot /
                    // live-but-not-covering into a single "paste a
                    // token" instruction; failureText splits the
                    // three states, and direct tiers get the real
                    // channel failure.
                    throw accessError(underlying: error, target: target)
                }
                // Token coverage exists; the write below is the
                // real test and reports its own stage on failure.
            }
        }
        // An immutable (UF_IMMUTABLE) prefs plist makes open
        // fail with EPERM before any byte is written — the
        // Weibo writer unlocks first, QQ never did. Unlock,
        // write, then restore the original lock state.
        let wasLocked = Hotd0g.isLocked(plist.path) ?? false
        if wasLocked {
            do {
                try Hotd0g.setLocked(plist.path, false)
            } catch {
                throw AppGlassError.writeStageFailed(
                    app: "QQ",
                    stage: LilaCopy.localized("解锁配置文件", "unlock prefs file"),
                    detail: error.localizedDescription)
            }
        }
        func restoreLock() {
            if wasLocked { try? Hotd0g.setLocked(plist.path, true) }
        }
        do {
            // In-place write through the verified cross-container
            // channel (open O_WRONLY|O_TRUNC in the shim); never
            // Foundation atomic temp-file writes into QQ's container.
            try Hotd0g.write(plist.path, data)
            guard let readBack = try Hotd0g.readOptional(plist.path),
                  qqPlistMatches(readBack, expected: expected,
                                 absentKeys: absentKeys) else {
                throw AppGlassError.verificationFailed("com.tencent.mqq.plist")
            }
        } catch let error as AppGlassError {
            try? Hotd0g.write(plist.path, plist.data)
            restoreLock()
            throw error
        } catch {
            // Roll back to the pre-write bytes (still unlocked),
            // then restore the original lock state.
            try? Hotd0g.write(plist.path, plist.data)
            restoreLock()
            let text = error.localizedDescription
            if let hotd0gError = error as? Hotd0gError,
               case .access = hotd0gError {
                // Every tier through FacetAccessTier (60000009,
                // F-10 — same fix as the grant stage above).
                throw accessError(underlying: error, target: plist.path)
            }
            // Show the real stage and underlying reason instead
            // of guessing "token invalid" from permission text:
            // after grant + unlock, a permission failure can
            // also mean QQ still holds the file or the token
            // does not cover this container, and the screenshot
            // of this line is what tells them apart.
            throw AppGlassError.writeStageFailed(
                app: "QQ",
                stage: isPermissionDeniedText(text)
                    ? LilaCopy.localized("打开配置文件（权限被拒）",
                                         "open prefs file (permission denied)")
                    : LilaCopy.localized("写入配置文件", "write prefs file"),
                detail: text)
        }
        restoreLock()
    }

    // MARK: - Douyin probe (read-only)

    /// Key-name fragments the Douyin probe searches for, in
    /// storage keys and preference keys alike. `ttk_` / `tab_bar`
    /// keep their literal underscore (escaped in SQL LIKE).
    static let douyinProbePatterns = [
        "glass", "liquid", "tabbar", "tab_bar", "ios26",
        "redesign", "solarium", "ttk_", "tux", "capsule", "floating",
    ]

    static func douyinKeyMatchesProbe(_ key: String) -> Bool {
        let lower = key.lowercased()
        return douyinProbePatterns.contains { lower.contains($0) }
    }

    /// Read-only probe for Douyin Liquid Glass. Upstream writers
    /// cover TikTok (com.zhiliaoapp.musically), not Douyin, so no
    /// key is written until this probe confirms the storage and
    /// key names on a real device.
    ///
    /// Everything here only reads: container files come through
    /// `Hotd0g.readOptional` / `listDirectory`, and nothing is
    /// written back to the Douyin container. Probe v2
    /// (60000017) opens the LIVE database read-only first —
    /// with sqlite's own error text when that fails — and only
    /// falls back to a temp copy for the sections the live open
    /// could not serve; the header bytes, per-row decode census
    /// and trigger list exist so a failed write can be
    /// diagnosed from the report alone. Values are reported as
    /// type / length / hash prefix only; JSON/plist dictionaries
    /// additionally list subkey names and boolean/numeric
    /// subvalues. Long strings are never printed. Probe v3
    /// (60000018) adds: the current value + type of each of the
    /// 30 glass keys in the persistDataKey row (strings clipped
    /// at 80 characters — the one deliberate exception to the
    /// no-values rule, since a wrong value shape is a live
    /// suspect), a binary sample search over the rocksdb /
    /// FilePermanent / ab_chunk stores, the persistDataKey
    /// blob's SHA-256 prefix, and per-store modification
    /// times, so the report alone can show WHICH store Douyin
    /// actually maintains. Probe v4 adds the rocksdb store
    /// under a Snappy decoder (AppGlassSnappy): whole-file,
    /// framed and embedded raw blocks are decompressed and the
    /// results mined for the AB key names and for a decodable
    /// experiment dictionary — three devices (2026-12-25)
    /// settled that rocksdb is the AB data's live home and the
    /// sqlite file is a legacy copy — plus a best-effort read
    /// of Douyin's own version from its bundle container.
    /// Probe v6 (60000028) adds the ab_chunk deep read: the
    /// ported writer syncs the `Documents/infra-filestorage/
    /// ab_chunk` pair alongside the sqlite rows, but every
    /// earlier probe collected that store through the Hotd0g
    /// shim, which only ever held grants for Library/AWEStorage
    /// — so its "not present / not readable" verdict could not
    /// tell a missing store from an ungranted one. v6 takes
    /// the same GX lease on the container root the writer
    /// takes, lists and decodes the FvS1 chunk pair natively,
    /// and group-checks the settings row as well as
    /// persistDataKey.
    static func probeDouyin() throws -> String {
        let containers = try containers(for: AppGlassCatalog.douyin.bundleID)
        guard !containers.isEmpty else {
            throw AppGlassError.containerNotFound(L("Douyin"))
        }
        var lines: [String] = []
        lines.append("Douyin read-only probe (nothing was written)")
        lines.append("iOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("bundle: \(AppGlassCatalog.douyin.bundleID)")
        lines.append("patterns: " + douyinProbePatterns.joined(separator: " "))
        var totalHits = 0
        for container in containers {
            lines.append("")
            lines.append("container tag: \(tag(for: container))")
            totalHits += probeDouyinStorage(container: container, lines: &lines)
            totalHits += probeDouyinABChunkV6(container: container, lines: &lines)
            totalHits += probeDouyinPreferences(container: container, lines: &lines)
        }
        lines.append("")
        lines.append(totalHits == 0
            ? "result: no exact glass-related key rows found; no key was written."
            : "result: \(totalHits) candidate key row(s) above; no key was written.")
        return lines.joined(separator: "\n")
    }

    /// AWEStorage listing (every file with its size) plus the
    /// UnifyStorage.sqlite schema and key search. Returns the
    /// number of candidate key rows found.
    private static func probeDouyinStorage(container: String, lines: inout [String]) -> Int {
        let storage = container + "/Library/AWEStorage"
        lines.append("[Library/AWEStorage]")
        var entries: [(relative: String, size: Int?)] = []
        collectProbeEntries(root: storage, relative: "", depth: 0, into: &entries)
        if entries.isEmpty {
            lines.append("  not readable / empty")
        }
        for entry in entries {
            if let size = entry.size {
                lines.append("  \(entry.relative) (\(size) bytes)")
            } else {
                lines.append("  \(entry.relative) (size unreadable)")
            }
        }
        if entries.count >= probeEntryCap {
            lines.append("  … listing truncated at \(probeEntryCap) entries")
        }
        let wal = entries.first { $0.relative == "UnifyStorage.sqlite-wal" }
        let shm = entries.first { $0.relative == "UnifyStorage.sqlite-shm" }
        lines.append("  UnifyStorage.sqlite-wal: "
            + (wal.map { "present, \($0.size.map(String.init) ?? "?") bytes" } ?? "absent"))
        lines.append("  UnifyStorage.sqlite-shm: "
            + (shm.map { "present, \($0.size.map(String.init) ?? "?") bytes" } ?? "absent"))
        if wal != nil {
            lines.append("  WARNING: -wal is present and was NOT merged into the copy "
                + "below; rows still only in the WAL may be missed.")
        }

        // Binary substring search (60000017 item 11): if a
        // Douyin build keeps experiment values in a leveldb /
        // rocksdb-style store instead of the sqlite file, the
        // glass key NAMES still appear verbatim in its files.
        // File name + matched key names only, never values.
        lines.append("[AWEStorage binary key search]")
        var binaryFiles = 0
        for entry in entries
        where !entry.relative.hasSuffix("/")
            && !entry.relative.hasPrefix("UnifyStorage.sqlite") {
            let path = storage + "/" + entry.relative
            guard let data = ((try? Hotd0g.readOptional(path)) ?? nil),
                  data.count <= 64 * 1024 * 1024 else { continue }
            let found = douyinGlassKeys.filter { key in
                data.range(of: Data(key.utf8)) != nil
            }
            if !found.isEmpty {
                lines.append("  \(entry.relative): \(found.joined(separator: ", "))")
                binaryFiles += 1
            }
        }
        if binaryFiles == 0 {
            lines.append("  no glass key names found in other AWEStorage files")
        }

        let dbPath = storage + "/UnifyStorage.sqlite"
        let dbData: Data?
        do {
            dbData = try Hotd0g.readOptional(dbPath)
        } catch {
            lines.append("[UnifyStorage.sqlite] read failed: \(error.localizedDescription)")
            return 0
        }
        guard let dbData else {
            lines.append("[UnifyStorage.sqlite] not found")
            return 0
        }

        // File header (60000017 item 1): the first 16 bytes in
        // hex + ASCII, and bytes 18/19 — the SQLite file-format
        // write/read versions (2 means WAL), which decide
        // whether a bare copy can even see the latest rows.
        lines.append("[UnifyStorage.sqlite header]")
        let head = dbData.prefix(16)
        lines.append("  first16 hex: \(douyinHexPrefix(head, 16))")
        lines.append("  first16 ascii: \(douyinASCII(head))")
        if dbData.count > 19 {
            lines.append("  byte18 write-version: \(dbData[18]), "
                + "byte19 read-version: \(dbData[19]) (2 = WAL)")
        }
        let liveSize = entries.first { $0.relative == "UnifyStorage.sqlite" }?.size
        lines.append("  sizes: copy read \(dbData.count) bytes; "
            + "live listing \(liveSize.map(String.init) ?? "?") bytes")

        // Access route + grants (60000017 item 12): which
        // channel the reads below actually travel, and whether
        // granting the directory and the DB file themselves
        // succeeds — the live open depends on it.
        lines.append("[access]")
        if Hotd0g.isUnsandboxed {
            lines.append("  route: unsandboxed (direct file access)")
        } else if !Hotd0g.activeTokenPaths.isEmpty {
            lines.append("  route: sandbox token")
        } else {
            lines.append("  route: helper service / shim")
        }
        do {
            try Hotd0g.grant(storage)
            lines.append("  grant AWEStorage directory: ok")
        } catch {
            lines.append("  grant AWEStorage directory: \(error.localizedDescription)")
        }
        do {
            try Hotd0g.grant(dbPath)
            lines.append("  grant UnifyStorage.sqlite: ok")
        } catch {
            lines.append("  grant UnifyStorage.sqlite: \(error.localizedDescription)")
        }

        // Probe v3 items 2 + 4: the sqlite file may not be
        // the store Douyin actually maintains — search the
        // neighbouring stores for AB key names and compare
        // modification times across all of them.
        probeABStoresV3(container: container, storage: storage,
                        dbPath: dbPath, lines: &lines)

        // Probe v4: three real devices (2026-12-25) settled
        // that the AB data's live home is the rocksdb store —
        // v3 could only search it as plaintext, and its values
        // are Snappy-compressed. Run every rocksdb file under
        // the decompressor and mine what comes out; also try
        // to read Douyin's own version from its bundle
        // container while we are here.
        let v4Hits = probeRocksDBV4(storage: storage, lines: &lines)
        probeDouyinAppVersion(container: container, lines: &lines)

        // Live database first (60000017 item 2): a direct
        // read-only open of the real file, with sqlite's own
        // error text when it fails. v1 only ever opened a shim
        // copy, which cannot see WAL-resident rows.
        lines.append("[live database]")
        var hits = 0
        var liveHandle: OpaquePointer?
        let liveRC = sqlite3_open_v2(dbPath, &liveHandle, SQLITE_OPEN_READONLY, nil)
        if liveRC == SQLITE_OK, let liveDB = liveHandle {
            lines.append("  live open (SQLITE_OPEN_READONLY): ok")
            for pragma in ["journal_mode", "page_count", "application_id"] {
                let (rows, _) = probeQueryWithError(liveDB, "PRAGMA \(pragma)")
                lines.append("  PRAGMA \(pragma): \(rows.first?.first?.text ?? "?")")
            }
            hits += probeDouyinDatabaseV2(liveDB, lines: &lines)
            sqlite3_close(liveDB)
        } else {
            let message = liveHandle.map { String(cString: sqlite3_errmsg($0)) }
                ?? "no handle"
            if let liveHandle { sqlite3_close(liveHandle) }
            lines.append("  live open (SQLITE_OPEN_READONLY): FAILED rc=\(liveRC) errmsg=\(message)")
            lines.append("  v2 sections below run on the temp copy instead; "
                + "rows still only in the WAL may be missed")
            hits += withProbeCopy(data: dbData) { copyDB in
                probeDouyinDatabaseV2(copyDB, lines: &lines)
            } ?? 0
        }
        hits += probeDouyinDatabase(data: dbData, lines: &lines)
        return hits + v4Hits
    }

    /// Opens a throwaway read-only copy of the DB bytes for a
    /// probe section (the v1 pattern, factored out for v2's
    /// fallback path).
    private static func withProbeCopy<T>(data: Data, _ body: (OpaquePointer) -> T) -> T? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GX-DouyinProbe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("UnifyStorage.sqlite")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try data.write(to: copy, options: .atomic)
        } catch { return nil }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let db = handle else {
            if let handle { sqlite3_close(handle) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 3000)
        sqlite3_exec(db, "PRAGMA query_only=ON;", nil, nil, nil)
        return body(db)
    }

    /// Non-overlapping occurrence count of a byte pattern in
    /// a blob (probe v3 item 2 helper).
    private static func probeOccurrenceCount(_ data: Data, _ needle: Data) -> Int {
        guard !needle.isEmpty, data.count >= needle.count else { return 0 }
        var count = 0
        var start = data.startIndex
        while let range = data.range(of: needle, options: [], in: start..<data.endIndex) {
            count += 1
            start = range.upperBound
        }
        return count
    }

    /// File-only relative paths under one probe root (the
    /// listing helper marks directories with a trailing "/").
    private static func probeCollectFiles(root: String) -> [String] {
        var entries: [(relative: String, size: Int?)] = []
        collectProbeEntries(root: root, relative: "", depth: 0, into: &entries)
        return entries.map { $0.relative }.filter { !$0.hasSuffix("/") }
    }

    private static let probeTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter
    }()

    /// Probe v3 items 2 + 4. Item 2: binary-search the
    /// neighbouring stores for AB sample key names — if
    /// Douyin's Libra layer keeps its groupData / settings in
    /// the chunked file store or a rocksdb, the key NAMES
    /// still appear verbatim there (GlassForSlabs' TikTok
    /// writer patches an `infra-filestorage/ab_chunk` copy of
    /// the groupData alongside the sqlite rows, which is why
    /// that directory is searched too). Item 4: modification
    /// times of the sqlite file and every neighbouring-store
    /// file side by side — the store Douyin writes on launch
    /// is the store it reads.
    private static func probeABStoresV3(
        container: String, storage: String, dbPath: String,
        lines: inout [String]
    ) {
        let samples = ["ttk_tabbar", "persistDataKey",
                       "AIGC_home_page_on_boarding", "abtestManager"]
        let roots: [(label: String, path: String)] = [
            ("Library/AWEStorage/rocksdb", storage + "/rocksdb"),
            ("Library/AWEStorage/FilePermanent", storage + "/FilePermanent"),
            ("Documents/infra-filestorage/ab_chunk",
             container + "/Documents/infra-filestorage/ab_chunk"),
        ]
        var filesByRoot: [(label: String, path: String, files: [String])] = []
        lines.append("[AB sample binary search (v3)]")
        lines.append("  samples: " + samples.joined(separator: ", "))
        var anyHit = false
        for root in roots {
            let files = probeCollectFiles(root: root.path)
            filesByRoot.append((root.label, root.path, files))
            if files.isEmpty {
                lines.append("  \(root.label): not present / not readable")
                continue
            }
            var rootHits = 0
            for relative in files {
                guard let data = ((try? Hotd0g.readOptional(
                        root.path + "/" + relative)) ?? nil),
                      data.count <= 64 * 1024 * 1024 else { continue }
                let hits = samples.compactMap { sample -> String? in
                    let n = probeOccurrenceCount(data, Data(sample.utf8))
                    return n > 0 ? "\(sample)×\(n)" : nil
                }
                if !hits.isEmpty {
                    lines.append("  \(root.label)/\(relative): "
                        + hits.joined(separator: ", "))
                    rootHits += 1
                    anyHit = true
                }
            }
            if rootHits == 0 {
                lines.append("  \(root.label): \(files.count) file(s) searched, no sample hits")
            }
        }
        if !anyHit {
            lines.append("  no sample hits in any neighbouring store")
        }

        lines.append("[store modification times (v3)]")
        func mtimeLine(_ label: String, _ path: String) {
            if let date = Hotd0g.modificationDate(path) {
                lines.append("  \(label): \(probeTimestampFormatter.string(from: date))")
            } else {
                lines.append("  \(label): unavailable")
            }
        }
        mtimeLine("Library/AWEStorage/UnifyStorage.sqlite", dbPath)
        mtimeLine("Library/AWEStorage/UnifyStorage.sqlite-wal", dbPath + "-wal")
        mtimeLine("Library/AWEStorage/UnifyStorage.sqlite-shm", dbPath + "-shm")
        for (label, path, files) in filesByRoot {
            for relative in files {
                mtimeLine("\(label)/\(relative)", path + "/" + relative)
            }
        }
    }

    // MARK: - Douyin probe v4: rocksdb under the decompressor

    /// Largest decompressed region the v4 scan will produce
    /// from one block / chunk. The real AB block is ~10 MB;
    /// 32 MB leaves headroom without letting a hostile length
    /// preamble exhaust memory.
    private static let probeV4MaxOutput = 32 * 1024 * 1024

    /// Files larger than this are listed by v3 but not scanned
    /// byte-by-byte (v3 used the same cap for its reads).
    private static let probeV4FileCap = 64 * 1024 * 1024

    /// Key names the v4 scan searches for in DECOMPRESSED
    /// output: v3's sample set plus the hybrid AB storage key.
    private static let probeV4Samples = [
        "persistDataKey", "abtestManager", "ttk_tabbar",
        "__hybrid.swift.abtest.storage.key__",
    ]

    private struct ProbeSnappyHit {
        let offset: Int
        let consumed: Int
        let output: Data
    }

    /// First offset of `needle` in `data` at or after `from`.
    private static func probeFindBytes(
        _ data: Data, _ needle: Data, from: Int
    ) -> Int? {
        guard from >= 0, from < data.count, !needle.isEmpty else { return nil }
        return data.range(of: needle, options: [],
                          in: from..<data.endIndex)?.lowerBound
    }

    /// Whether a decompressed region is worth mining: an
    /// archive magic at its head, one of the AB key names
    /// anywhere inside, or text-shaped content (>= 90%
    /// printable in the first 4 KB). Random bytes that happen
    /// to parse as a Snappy stream almost never pass.
    private static func probeSnappyOutputPlausible(_ output: Data) -> Bool {
        if output.starts(with: Data("bplist00".utf8))
            || output.starts(with: Data("ttzip".utf8)) { return true }
        for sample in probeV4Samples
        where output.range(of: Data(sample.utf8)) != nil { return true }
        let head = output.prefix(4096)
        guard !head.isEmpty else { return false }
        let printable = head.filter {
            $0 == 0x09 || $0 == 0x0a || $0 == 0x0d || ($0 >= 0x20 && $0 < 0x7f)
        }.count
        return printable * 10 >= head.count * 9
    }

    /// Sliding scan for raw Snappy blocks embedded in a larger
    /// file (SST data blocks, blob records): a byte offset is
    /// only worth a full decode when its varint preamble
    /// declares a plausible output size, and a decode only
    /// counts when the result also looks like real content.
    /// After a hit the scan resumes past the consumed bytes,
    /// so one block is never reported twice.
    private static func probeSnappyScan(_ bytes: [UInt8]) -> [ProbeSnappyHit] {
        var hits: [ProbeSnappyHit] = []
        var offset = 0
        while offset < bytes.count, hits.count < 50 {
            guard let declared = AppGlassSnappy.declaredLength(bytes, start: offset),
                  declared >= 64, declared <= probeV4MaxOutput else {
                offset += 1
                continue
            }
            if let block = AppGlassSnappy.decompressBlock(
                bytes, start: offset, maxOutput: probeV4MaxOutput),
               block.consumed >= 10,
               probeSnappyOutputPlausible(block.output) {
                hits.append(ProbeSnappyHit(
                    offset: offset, consumed: block.consumed, output: block.output))
                offset += block.consumed
            } else {
                offset += 1
            }
        }
        return hits
    }

    /// Full report for one decoded candidate dictionary
    /// (probe v4): total key count, the 30 glass keys' states,
    /// and — for AB-shaped blocks (any glass key present, or
    /// a healthy ttk_ population) — every glass key's value
    /// and type, through the same describers the sqlite
    /// census uses.
    private static func probeReportCandidateDict(
        _ dict: NSDictionary, origin: String, lines: inout [String]
    ) {
        let keys = (dict.allKeys as? [String] ?? []).sorted()
        lines.append("    candidate dict @\(origin): \(keys.count) top-level keys")
        let present = douyinGlassKeys.filter { dict[$0] != nil }
        lines.append("      glass keys present (\(present.count)/\(douyinGlassKeys.count)): "
            + (present.isEmpty ? "none" : present.joined(separator: ", ")))
        if let master = dict[douyinMasterKey] {
            lines.append("      master \(douyinMasterKey): \(probeMasterDescription(master))")
        } else {
            lines.append("      master \(douyinMasterKey): absent")
        }
        let ttkCount = keys.filter { $0.hasPrefix("ttk_") }.count
        if !present.isEmpty || ttkCount >= 5 {
            lines.append("      glass key values (\(douyinGlassKeys.count)):")
            for key in douyinGlassKeys {
                lines.append("        \(key): \(probeGlassValueDescription(dict[key]))")
            }
        } else {
            lines.append("      sample keys: \(keys.prefix(20).joined(separator: ", "))")
        }
    }

    /// Tries to decode an experiment dictionary out of a byte
    /// region (probe v4): at the region start and at every
    /// embedded bplist00 / ttzip magic (capped), always
    /// through the writer's own decoder. A dictionary is
    /// reported once per probe run, however many regions carry
    /// a copy. Returns the number of dictionaries reported.
    private static func probeMineRegion(
        _ data: Data, origin: String,
        lines: inout [String], seenDicts: inout Set<String>
    ) -> Int {
        var offsets: [Int] = [0]
        for magic in ["bplist00", "ttzip"] {
            var from = 0
            while offsets.count < 9,
                  let at = probeFindBytes(data, Data(magic.utf8), from: from) {
                offsets.append(at)
                from = at + 1
            }
        }
        var reported = 0
        for offset in Set(offsets).sorted() {
            let slice = data.subdata(in: offset..<data.count)
            guard slice.starts(with: Data("bplist00".utf8))
                || slice.starts(with: Data("ttzip".utf8)),
                  let dict = douyinDecodeBlock(slice) else { continue }
            let keys = (dict.allKeys as? [String] ?? []).sorted()
            let fingerprint = "\(keys.count)|" + keys.joined(separator: ",")
            guard seenDicts.insert(fingerprint).inserted else { continue }
            probeReportCandidateDict(
                dict, origin: "\(origin) +\(offset)", lines: &lines)
            reported += 1
        }
        return reported
    }

    /// Probe v4 core: every file of AWEStorage/rocksdb under
    /// the Snappy decoder. Per file: a whole-file raw-block
    /// attempt, a framed-stream parse wherever the stream
    /// identifier appears, and a sliding scan for embedded raw
    /// blocks (SST / blob records are Snappy blocks at unknown
    /// offsets). Every decompressed region is then searched
    /// for the AB key names and mined for a decodable
    /// experiment dictionary; the raw bytes are mined too, for
    /// values stored uncompressed (WAL records, plain blocks).
    private static func probeRocksDBV4(storage: String, lines: inout [String]) -> Int {
        var hits = 0
        lines.append("[rocksdb snappy + structure scan (v4)]")
        let dir = storage + "/rocksdb"
        let files = probeCollectFiles(root: dir)
        guard !files.isEmpty else {
            lines.append("  rocksdb: not present / not readable")
            return 0
        }
        var seenDicts: Set<String> = []
        var totalRegions = 0
        for relative in files {
            let path = dir + "/" + relative
            guard let data = ((try? Hotd0g.readOptional(path)) ?? nil) else {
                lines.append("  \(relative): unreadable")
                continue
            }
            guard data.count <= probeV4FileCap else {
                lines.append("  \(relative): \(data.count) bytes, over the "
                    + "\(probeV4FileCap)-byte scan cap, skipped")
                continue
            }
            let bytes = [UInt8](data)
            var outputs: [(origin: String, data: Data)] = []
            var notes: [String] = []
            if let block = AppGlassSnappy.decompressBlock(
                bytes, start: 0, maxOutput: probeV4MaxOutput) {
                outputs.append((
                    "raw block @0 (consumed \(block.consumed) of \(data.count))",
                    block.output))
                notes.append("raw@0 ok: \(data.count) -> \(block.output.count) bytes")
            }
            var framedStreams = 0
            var from = 0
            let identifier = Data(AppGlassSnappy.framedStreamIdentifier)
            while framedStreams < 4,
                  let at = probeFindBytes(data, identifier, from: from) {
                if let chunks = AppGlassSnappy.parseFramed(
                    bytes, start: at, maxOutputPerChunk: probeV4MaxOutput) {
                    framedStreams += 1
                    var decoded = 0
                    var crcBad = 0
                    for chunk in chunks {
                        if let output = chunk.output {
                            outputs.append((
                                "framed @\(at) chunk @\(chunk.offset)", output))
                            decoded += 1
                        }
                        if chunk.note == "crc MISMATCH" { crcBad += 1 }
                    }
                    notes.append("framed @\(at): \(chunks.count) chunk(s), "
                        + "\(decoded) with payload, \(crcBad) crc mismatch")
                }
                from = at + 1
            }
            let scan = probeSnappyScan(bytes)
            for hit in scan {
                outputs.append((
                    "raw block @\(hit.offset) (consumed \(hit.consumed))",
                    hit.output))
            }
            if !scan.isEmpty {
                notes.append("embedded raw blocks: \(scan.count) at offsets "
                    + scan.prefix(10).map { String($0.offset) }.joined(separator: ", ")
                    + (scan.count > 10 ? ", …" : ""))
            }
            totalRegions += outputs.count
            lines.append("  \(relative) (\(data.count) bytes): "
                + (notes.isEmpty ? "no snappy streams found"
                                  : notes.joined(separator: "; ")))
            var minedFingerprints: Set<String> = []
            for (origin, output) in outputs.prefix(24) {
                let fingerprint = "\(output.count):"
                    + "\(BackupEngine.sha256Hex(of: output).prefix(16))"
                guard minedFingerprints.insert(fingerprint).inserted else { continue }
                let sampleHits = probeV4Samples.compactMap { sample -> String? in
                    let n = probeOccurrenceCount(output, Data(sample.utf8))
                    return n > 0 ? "\(sample)×\(n)" : nil
                }
                if !sampleHits.isEmpty {
                    hits += 1
                    lines.append("    [\(origin)] samples after decompression: "
                        + sampleHits.joined(separator: ", "))
                }
                hits += probeMineRegion(
                    output, origin: "\(relative) \(origin)",
                    lines: &lines, seenDicts: &seenDicts)
            }
            hits += probeMineRegion(
                data, origin: "\(relative) raw",
                lines: &lines, seenDicts: &seenDicts)
        }
        lines.append("  decompressed region(s) mined: \(totalRegions)")
        return hits
    }

    /// Probe v4 item 3: Douyin's own version, best effort.
    /// The data container carries no version; it lives in the
    /// BUNDLE container — a sibling of the data container with
    /// /Data/ swapped for /Bundle/ — in the sibling directory
    /// that holds Aweme.app (its Info.plist) and that same
    /// sibling's iTunesMetadata.plist. Every step is optional:
    /// a channel that refuses is reported as such, and no
    /// other app's metadata is ever substituted.
    private static func probeDouyinAppVersion(
        container: String, lines: inout [String]
    ) {
        lines.append("[Douyin app version (v4)]")
        var found: [String] = []
        func readVersion(at path: String, source: String) {
            guard let data = ((try? Hotd0g.readOptional(path)) ?? nil),
                  let plist = try? PropertyListSerialization.propertyList(
                      from: data, format: nil),
                  let dict = plist as? [String: Any] else { return }
            let short = dict["CFBundleShortVersionString"] as? String
                ?? dict["bundleShortVersionString"] as? String
            let build = dict["CFBundleVersion"] as? String
                ?? dict["bundleVersion"] as? String
            if short != nil || build != nil {
                found.append("  \(source): version \(short ?? "?") "
                    + "(build \(build ?? "?"))")
            }
        }
        readVersion(at: container + "/iTunesMetadata.plist",
                    source: "data container iTunesMetadata.plist")
        let bundleRoot = container.replacingOccurrences(
            of: "/Containers/Data/", with: "/Containers/Bundle/")
        if bundleRoot != container {
            try? Hotd0g.grant(bundleRoot)
            for sibling in Hotd0g.listDirectory(bundleRoot).prefix(200) {
                let dir = bundleRoot + "/" + sibling
                let names = Hotd0g.listDirectory(dir)
                guard names.contains("Aweme.app") else { continue }
                try? Hotd0g.grant(dir)
                readVersion(at: dir + "/Aweme.app/Info.plist",
                            source: "Aweme.app/Info.plist")
                readVersion(at: dir + "/iTunesMetadata.plist",
                            source: "bundle container iTunesMetadata.plist")
                break
            }
        }
        if found.isEmpty {
            lines.append("  not readable via probe channels (tried the data "
                + "container's iTunesMetadata.plist and the sibling bundle "
                + "container holding Aweme.app)")
        } else {
            lines.append(contentsOf: found)
        }
    }

    /// Probe v2 sections over one open handle (60000017):
    /// domain census, the four experiment rows in full, a
    /// whole-table glass-key census and the trigger list. Runs
    /// against the live DB when it opens, the temp copy
    /// otherwise — the caller prints which.
    private static func probeDouyinDatabaseV2(
        _ db: OpaquePointer, lines: inout [String]
    ) -> Int {
        var hits = 0
        lines.append("[UNIFYTABLE domain census]")
        let (domainRows, domainError) = probeQueryWithError(
            db, "SELECT DOMAIN, COUNT(*) FROM UNIFYTABLE GROUP BY DOMAIN ORDER BY DOMAIN")
        if let domainError {
            lines.append("  domain census FAILED: \(domainError)")
        }
        for row in domainRows where row.count >= 2 {
            lines.append("  domain \(row[0].text ?? "?"): \(row[1].integer ?? -1) row(s)")
        }
        let (keyRows, keyError) = probeQueryWithError(
            db, "SELECT KEY FROM UNIFYTABLE WHERE DOMAIN=?1 ORDER BY KEY",
            bindings: [douyinStorageDomain])
        if let keyError {
            lines.append("  key list FAILED: \(keyError)")
        } else {
            lines.append("  keys under \(douyinStorageDomain): "
                + keyRows.compactMap { $0.first?.text }.joined(separator: ", "))
        }

        lines.append("[experiment rows]")
        for rowKey in douyinStorageRows {
            guard let data = douyinReadRow(db, rowKey) else {
                lines.append("  row \(rowKey): MISSING")
                continue
            }
            lines.append("  row \(rowKey): \(data.count) bytes, "
                + "head8 hex: \(douyinHexPrefix(data, 8)), "
                + "ascii: \(douyinASCII(data.prefix(8)))")
            if rowKey == douyinStorageRows.first {
                // Probe v3 item 3: blob identity, so two probe
                // runs (e.g. before / after a Douyin cold start)
                // can be compared for a silent rewrite.
                lines.append("    blob sha256 first16: "
                    + "\(BackupEngine.sha256Hex(of: data).prefix(16)) (\(data.count) bytes)")
            }
            if data.starts(with: Data("ttzip".utf8)) {
                switch douyinTTZipContentSize(data) {
                case .size(let declared):
                    lines.append("    ttzip content size: \(declared)")
                case .unknown:
                    lines.append("    ttzip content size: UNKNOWN (streaming frame, no content-size field)")
                case .error:
                    lines.append("    ttzip content size: ERROR (not a zstd frame)")
                case nil:
                    break
                }
            }
            if let dict = douyinDecodeBlock(data) {
                let keys = (dict.allKeys as? [String] ?? []).sorted()
                lines.append("    decoded: \(keys.count) top-level keys; "
                    + "sample: \(keys.prefix(40).joined(separator: ", "))")
                let present = douyinGlassKeys.filter { dict[$0] != nil }
                lines.append("    glass keys present (\(present.count)/\(douyinGlassKeys.count)): "
                    + present.joined(separator: ", "))
                if !present.isEmpty { hits += 1 }
                if let master = dict[douyinMasterKey] {
                    lines.append("    master \(douyinMasterKey): \(probeMasterDescription(master))")
                } else {
                    lines.append("    master \(douyinMasterKey): absent")
                }
                if rowKey == douyinStorageRows.first {
                    // Probe v3 item 1: v2 verified only the
                    // master key's value; if any of the other
                    // 29 keys carries a shape the tab bar
                    // reader rejects, the whole block can read
                    // as off. Dump every glass key's current
                    // value + type for this row.
                    lines.append("    glass key values (\(douyinGlassKeys.count)):")
                    for key in douyinGlassKeys {
                        lines.append("      \(key): \(probeGlassValueDescription(dict[key]))")
                    }
                    // Probe v5 (C7, douyin-native-opensource-
                    // 20261226.md): the nested group-key model
                    // the corrected writer uses has only
                    // TikTok-side proof so far — every earlier
                    // probe checked the 30 flat keys and never
                    // looked for the group. Check the group key
                    // directly in this row's root dictionary so
                    // the next report can promote or kill the
                    // model on Douyin evidence.
                    hits += probeDouyinGroupConfig(dict, lines: &lines)
                }
                if rowKey == "aweme.snssdk.com.v1.settings" {
                    // Probe v6: the writer syncs the group in
                    // the settings row too, but C7 only ever
                    // group-checked persistDataKey — a stale
                    // group here would be invisible. Same check,
                    // settings label.
                    hits += probeDouyinGroupConfig(
                        dict, label: "settings root", lines: &lines)
                }
            } else {
                lines.append("    decode: FAILED (\(douyinDecodeStage(data)))")
            }
        }

        // Whole-table census: which (DOMAIN, KEY) rows carry
        // any of the 30 glass keys after decoding — not just
        // the four rows the writer knows. Capped so a huge
        // store cannot turn the probe into a hang (row count
        // and per-row size), and decode failures are reported
        // with their row and stage instead of skipped silently.
        lines.append("[glass keys across all UNIFYTABLE rows]")
        let (allRows, allError) = probeQueryWithError(
            db, "SELECT DOMAIN, KEY, DATA FROM UNIFYTABLE")
        if let allError {
            lines.append("  census FAILED: \(allError)")
        } else {
            var scanned = 0
            var failures: [String] = []
            for row in allRows.prefix(2000) where row.count >= 3 {
                let data = row[2].data
                guard data.count <= 4 * 1024 * 1024 else { continue }
                scanned += 1
                guard let dict = douyinDecodeBlock(data) else {
                    failures.append("\(row[0].text ?? "?")/\(row[1].text ?? "?"): "
                        + douyinDecodeStage(data))
                    continue
                }
                let present = douyinGlassKeys.filter { dict[$0] != nil }
                if !present.isEmpty {
                    hits += 1
                    lines.append("  \(row[0].text ?? "?") / \(row[1].text ?? "?"): "
                        + present.joined(separator: ", "))
                }
            }
            lines.append("  scanned \(scanned) row(s) (caps: 2000 rows, 4MB per row)")
            for failure in failures.prefix(20) {
                lines.append("  undecodable: \(failure)")
            }
            if failures.count > 20 {
                lines.append("  … and \(failures.count - 20) more undecodable row(s)")
            }
        }

        lines.append("[triggers]")
        let (triggers, triggerError) = probeQueryWithError(
            db, "SELECT name, sql FROM sqlite_master WHERE type='trigger' ORDER BY name")
        if let triggerError {
            lines.append("  trigger list FAILED: \(triggerError)")
        }
        if triggers.isEmpty, triggerError == nil {
            lines.append("  (none)")
        }
        for trigger in triggers where trigger.count >= 2 {
            lines.append("  \(trigger[0].text ?? "?"): \(trigger[1].text ?? "")")
        }
        return hits
    }

    /// Probe v5 (C7): does Douyin's persistDataKey root
    /// dictionary carry the nested liquid-glass group, and in
    /// what shape? Reports presence, every subkey with its
    /// value type, the expected boolean subkeys, and the
    /// C8 candidate key (in the written set since 60000029). Returns
    /// 1 when the group key is present at all — the evidence
    /// this check exists to collect — else 0.
    private static func probeDouyinGroupConfig(
        _ dict: NSDictionary, label: String = "persistDataKey root",
        lines: inout [String]
    ) -> Int {
        lines.append("    [group-key check (C7) in \(label)]")
        guard let raw = dict[douyinGroupKey] else {
            lines.append("      group \(douyinGroupKey): ABSENT")
            lines.append("      candidate \(douyinCandidateKey): not reached (no group) [C8]")
            return 0
        }
        guard let group = raw as? NSDictionary else {
            lines.append("      group \(douyinGroupKey): present but NOT a dictionary: "
                + probeGlassValueDescription(raw))
            return 1
        }
        let subkeys = (group.allKeys as? [String] ?? []).sorted()
        lines.append("      group \(douyinGroupKey): present, "
            + "\(subkeys.count) subkey(s): \(subkeys.joined(separator: ", "))")
        for key in subkeys {
            lines.append("        \(key): \(probeGlassValueDescription(group[key]))")
        }
        for key in douyinGroupSubkeys where group[key] == nil && key != douyinCandidateKey {
            lines.append("        \(key): absent (expected glass subkey)")
        }
        if let candidate = group[douyinCandidateKey] {
            lines.append("      candidate \(douyinCandidateKey): present in group: "
                + probeGlassValueDescription(candidate) + " [C8, written set since 60000029]")
        } else {
            lines.append("      candidate \(douyinCandidateKey): absent in group [C8]")
        }
        return 1
    }

    // MARK: - Douyin probe v6: ab_chunk under the writer's own lease

    /// Chunk file the ported writer syncs inside
    /// `Documents/infra-filestorage/ab_chunk/regular` (the
    /// Libra groupData copy), and its metadata sibling.
    private static let douyinChunkFileName =
        "com.aweme.TTKLibraCommonManager.groupData.chunk"
    private static let douyinChunkMetaName = "__metadata"

    /// Decode one FvS1 chunk file: 8-byte head
    /// {0x46 0x76 0x53 0x31, 1, 0, 0, 0}, a little-endian
    /// payload length, then a JSON dictionary — the same
    /// framing TikTokCodec.chunkObject validates on the
    /// writer side, re-implemented here so the probe stays
    /// self-contained.
    private static func probeFvS1Decode(_ data: Data) -> NSDictionary? {
        let head: [UInt8] = [0x46, 0x76, 0x53, 0x31, 1, 0, 0, 0]
        guard data.count >= 12, data.count <= 64 * 1024 * 1024 else { return nil }
        let bytes = [UInt8](data)
        guard Array(bytes[0..<8]) == head else { return nil }
        let size = Int(bytes[8]) | Int(bytes[9]) << 8
            | Int(bytes[10]) << 16 | Int(bytes[11]) << 24
        guard size == data.count - 12 else { return nil }
        let object = try? JSONSerialization.jsonObject(
            with: data.subdata(in: 12..<data.count))
        return object as? NSDictionary
    }

    /// Depth-first search for the liquid-glass group key in
    /// a decoded chunk dictionary. Returns the dotted path
    /// and the group dictionary when found.
    private static func probeFindGroup(
        _ dict: NSDictionary, path: String, depth: Int
    ) -> (path: String, group: NSDictionary)? {
        if let raw = dict[douyinGroupKey] as? NSDictionary {
            return (path + douyinGroupKey, raw)
        }
        guard depth < 4 else { return nil }
        for (key, value) in dict {
            guard let key = key as? String,
                  let nested = value as? NSDictionary else { continue }
            if let found = probeFindGroup(
                nested, path: path + key + ".", depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    /// Probe v6: read the ab_chunk store the way the writer
    /// reaches it — GX lease on the container root, plain
    /// FileManager underneath — and decode the chunk pair.
    /// Earlier probes collected this store through the
    /// Hotd0g shim without a grant for the Documents
    /// subtree, so "not present / not readable" could not
    /// distinguish a missing store from an ungranted one.
    /// Returns 1 when the glass group is found in a chunk.
    private static func probeDouyinABChunkV6(
        container: String, lines: inout [String]
    ) -> Int {
        lines.append("[ab_chunk deep probe (v6)]")
        let handle = GXCustomizationAccess.acquirePath(container)
        if handle == Int64.max {
            lines.append("  container lease: covered by saved token (no live lease)")
        } else if handle >= 0 {
            lines.append("  container lease: acquired via GX")
        } else {
            lines.append("  container lease: FAILED (handle \(handle)); "
                + "ab_chunk verdict unavailable")
            return 0
        }
        defer {
            if handle > 0, handle != Int64.max {
                worse_query_release(handle)
            }
        }
        let fm = FileManager.default
        let chunkRoot = container + "/Documents/infra-filestorage/ab_chunk"
        let regular = chunkRoot + "/regular"
        func describe(_ label: String, _ path: String) {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory) else {
                lines.append("  \(label): ABSENT")
                return
            }
            if isDirectory.boolValue {
                let names = (try? fm.contentsOfDirectory(atPath: path)) ?? []
                lines.append("  \(label): directory, \(names.count) entries")
            } else if let attributes = try? fm.attributesOfItem(atPath: path) {
                let size = (attributes[.size] as? NSNumber)?.intValue ?? -1
                let mtime = attributes[.modificationDate] as? Date
                lines.append("  \(label): file, \(size) bytes, mtime "
                    + (mtime.map { probeTimestampFormatter.string(from: $0) }
                        ?? "unknown"))
            }
        }
        describe("Documents/infra-filestorage/ab_chunk", chunkRoot)
        describe("ab_chunk/regular", regular)
        var regularNames: [String] = []
        var regularIsDirectory: ObjCBool = false
        if fm.fileExists(atPath: regular, isDirectory: &regularIsDirectory),
           regularIsDirectory.boolValue {
            regularNames = ((try? fm.contentsOfDirectory(atPath: regular))
                ?? []).sorted()
            for name in regularNames {
                describe("regular/\(name)", regular + "/" + name)
            }
        }
        var hits = 0
        for name in regularNames {
            let path = regular + "/" + name
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  data.count <= probeV4FileCap else {
                lines.append("  decode \(name): unreadable or over cap")
                continue
            }
            let occurrences = probeOccurrenceCount(data, Data("ttk_tabbar".utf8))
            guard let object = probeFvS1Decode(data) else {
                lines.append("  decode \(name): not an FvS1 JSON chunk "
                    + "(ttk_tabbar raw occurrences: \(occurrences))")
                continue
            }
            let topKeys = (object.allKeys as? [String] ?? []).sorted()
            lines.append("  decode \(name): FvS1 JSON, "
                + "\(topKeys.count) top-level key(s)")
            if name == douyinChunkMetaName {
                if let status = object["status"] {
                    lines.append("    status: "
                        + probeGlassValueDescription(status))
                }
                if let sizes = object["sizes"] as? NSDictionary {
                    for entry in (sizes.allKeys as? [String] ?? []).sorted() {
                        lines.append("    sizes[\(entry)]: "
                            + probeGlassValueDescription(sizes[entry]))
                    }
                }
                if let keys = object["keys"] as? [Any] {
                    lines.append("    keys: \(keys.count) registered")
                }
                continue
            }
            lines.append("    ttk_tabbar raw occurrences: \(occurrences)")
            if let found = probeFindGroup(object, path: "", depth: 0) {
                hits += 1
                let group = found.group
                let subkeys = (group.allKeys as? [String] ?? []).sorted()
                lines.append("    group found at \(found.path): "
                    + "\(subkeys.count) subkey(s)")
                for key in subkeys {
                    lines.append("      \(key): "
                        + probeGlassValueDescription(group[key]))
                }
                for key in douyinGroupSubkeys where group[key] == nil && key != douyinCandidateKey {
                    lines.append("      \(key): absent (expected glass subkey)")
                }
                if let candidate = group[douyinCandidateKey] {
                    lines.append("      candidate \(douyinCandidateKey): present: "
                        + probeGlassValueDescription(candidate)
                        + " [C8, written set since 60000029]")
                } else {
                    lines.append("      candidate \(douyinCandidateKey): "
                        + "absent in group [C8]")
                }
            } else {
                lines.append("    group \(douyinGroupKey): ABSENT in this chunk")
            }
        }
        // Which store did Douyin touch most recently? The
        // launch-maintained store is the one it reads.
        func mtimeOf(_ path: String) -> Date? {
            (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        }
        let sqlitePath = container + "/Library/AWEStorage/UnifyStorage.sqlite"
        let mtimePairs: [(String, Date?)] = [
            ("UnifyStorage.sqlite", mtimeOf(sqlitePath)),
            ("UnifyStorage.sqlite-wal", mtimeOf(sqlitePath + "-wal")),
            ("ab_chunk chunk", mtimeOf(regular + "/" + douyinChunkFileName)),
            ("ab_chunk __metadata", mtimeOf(regular + "/" + douyinChunkMetaName)),
        ]
        for (label, date) in mtimePairs {
            lines.append("  mtime \(label): "
                + (date.map { probeTimestampFormatter.string(from: $0) }
                    ?? "unavailable"))
        }
        return hits
    }

    /// Probe v3 item 1: one glass key's current value + type.
    /// Strings are clipped at 80 characters; dictionaries list
    /// their subkey names only. `nil` (key absent from the
    /// decoded block) reads "absent".
    private static func probeGlassValueDescription(_ value: Any?) -> String {
        guard let value else { return "absent" }
        if let number = value as? NSNumber {
            return probeIsBoolean(number)
                ? "bool \(number.boolValue)" : "number \(number.stringValue)"
        }
        if let string = value as? String {
            let clipped = string.count > 80
                ? String(string.prefix(80)) + "…" : string
            return "string \"\(clipped)\""
        }
        if let dict = value as? [String: Any] {
            return "dict (\(dict.count) keys: "
                + dict.keys.sorted().joined(separator: ", ") + ")"
        }
        if let array = value as? [Any] { return "array count=\(array.count)" }
        return "other \(type(of: value))"
    }

    /// How the master key's value is represented in a decoded
    /// block (60000017 item 8): the writer's bool reader accepts
    /// NSNumber and string shapes; a dictionary or another
    /// shape would read as off no matter what it contains.
    private static func probeMasterDescription(_ value: Any) -> String {
        if let number = value as? NSNumber {
            return probeIsBoolean(number)
                ? "bool \(number.boolValue)" : "number \(number.stringValue)"
        }
        if let string = value as? String { return "string \"\(string)\"" }
        if let dict = value as? [String: Any] {
            return "dict keys: \(dict.keys.sorted().joined(separator: ", "))"
        }
        if let array = value as? [Any] { return "array count=\(array.count)" }
        return "other \(type(of: value))"
    }

    private static let probeEntryCap = 500
    private static let probeHitCap = 200

    /// Recursive AWEStorage listing. Sizes come from reading
    /// each file through hotd0g (there is no stat-size API on
    /// that channel); unreadable files report an unknown size
    /// instead of failing the probe.
    private static func collectProbeEntries(
        root: String, relative: String, depth: Int,
        into entries: inout [(relative: String, size: Int?)]
    ) {
        guard depth <= 3, entries.count < probeEntryCap else { return }
        let directory = relative.isEmpty ? root : root + "/" + relative
        for name in Hotd0g.listDirectory(directory) {
            guard entries.count < probeEntryCap else { return }
            let childRelative = relative.isEmpty ? name : relative + "/" + name
            let childPath = root + "/" + childRelative
            let children = depth < 3 ? Hotd0g.listDirectory(childPath) : []
            if !children.isEmpty {
                entries.append((childRelative + "/", nil))
                collectProbeEntries(
                    root: root, relative: childRelative, depth: depth + 1, into: &entries)
            } else {
                let size = ((try? Hotd0g.readOptional(childPath)) ?? nil)?.count
                entries.append((childRelative, size))
            }
        }
    }

    /// Schema dump + key search over a read-only temp copy of
    /// UnifyStorage.sqlite.
    private static func probeDouyinDatabase(data: Data, lines: inout [String]) -> Int {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GX-DouyinProbe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("UnifyStorage.sqlite")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: copy, options: .atomic)
        } catch {
            lines.append("  temp copy failed: \(error.localizedDescription)")
            return 0
        }
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(copy.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(rc)"
            if let handle { sqlite3_close(handle) }
            lines.append("  sqlite open (read-only) failed: \(message)")
            return 0
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 3000)
        // Belt and braces on top of the read-only open flag.
        sqlite3_exec(db, "PRAGMA query_only=ON;", nil, nil, nil)

        let (objects, objectsError) = probeQueryWithError(
            db, "SELECT type, name FROM sqlite_master "
                + "WHERE name NOT LIKE 'sqlite_%' ORDER BY type, name")
        if let objectsError {
            lines.append("  sqlite_master query FAILED: \(objectsError)")
        }
        var tables: [(type: String, name: String, columns: [String])] = []
        for row in objects {
            guard row.count >= 2, let type = row[0].text, let name = row[1].text else { continue }
            let columnRows = probeQuery(
                db, "PRAGMA table_info(\(probeQuotedIdentifier(name)))")
            let columnNames = columnRows.compactMap { row -> String? in
                row.count >= 2 ? row[1].text : nil
            }
            let columnPairs = columnRows.compactMap { row -> String? in
                guard row.count >= 3, let column = row[1].text else { return nil }
                let declared = row[2].text ?? ""
                return declared.isEmpty ? column : "\(column):\(declared)"
            }
            let countRows = probeQuery(
                db, "SELECT COUNT(*) FROM \(probeQuotedIdentifier(name))")
            let rowCount = countRows.first?.first?.integer.map(String.init) ?? "?"
            lines.append("  \(type) \(name) rows=\(rowCount) columns=[\(columnPairs.joined(separator: ", "))]")
            tables.append((type: type, name: name, columns: columnNames))
        }
        if tables.isEmpty {
            lines.append("  no tables/views in sqlite_master")
            return 0
        }

        var hits = 0
        var seen = Set<String>()
        for table in tables where table.type == "table" || table.type == "view" {
            let keyColumns = table.columns.filter { column in
                let lower = column.lowercased()
                return lower.contains("key") || lower == "name" || lower.hasSuffix("_name")
                    || lower == "id" || lower.hasSuffix("_id") || lower.contains("identifier")
            }
            let valueColumns = table.columns.filter { column in
                let lower = column.lowercased()
                return lower.contains("value") || lower.contains("data")
                    || lower.contains("config") || lower.contains("experiment")
            }
            guard !keyColumns.isEmpty, !valueColumns.isEmpty else { continue }
            for keyColumn in keyColumns {
                for valueColumn in valueColumns where valueColumn != keyColumn {
                    let patterns = douyinProbePatterns.map {
                        "%" + $0.replacingOccurrences(of: "_", with: "\\_") + "%"
                    }
                    let clauses = patterns.map { _ in
                        "lower(CAST(\(probeQuotedIdentifier(keyColumn)) AS TEXT)) LIKE ? ESCAPE '\\'"
                    }.joined(separator: " OR ")
                    let sql = "SELECT \(probeQuotedIdentifier(keyColumn)), "
                        + "\(probeQuotedIdentifier(valueColumn)) "
                        + "FROM \(probeQuotedIdentifier(table.name)) "
                        + "WHERE \(clauses) LIMIT \(probeHitCap + 1)"
                    let rows = probeQuery(db, sql, bindings: patterns)
                    if rows.count > probeHitCap {
                        lines.append("  … \(table.name).\(keyColumn) hits truncated at \(probeHitCap)")
                    }
                    for row in rows.prefix(probeHitCap) {
                        guard row.count >= 2, let key = row[0].text,
                              douyinKeyMatchesProbe(key) else { continue }
                        let identity = "\(table.name)|\(keyColumn)|\(key)|\(valueColumn)"
                        guard seen.insert(identity).inserted else { continue }
                        hits += 1
                        lines.append("  HIT table=\(table.name) keyColumn=\(keyColumn) "
                            + "key=\(key) valueColumn=\(valueColumn) "
                            + "value=\(probeValueSummary(row[1]))")
                    }
                }
            }
        }
        if hits == 0 {
            lines.append("  no candidate key rows in UnifyStorage.sqlite")
        }
        return hits
    }

    /// Library/Preferences plist key scan with the same
    /// patterns. Returns the number of matching keys.
    private static func probeDouyinPreferences(container: String, lines: inout [String]) -> Int {
        let directory = container + "/Library/Preferences"
        lines.append("[Library/Preferences]")
        let names = Hotd0g.listDirectory(directory)
            .filter { $0.lowercased().hasSuffix(".plist") }
            .sorted()
        if names.isEmpty {
            lines.append("  no readable .plist files")
            return 0
        }
        var hits = 0
        for name in names {
            let path = directory + "/" + name
            let data = ((try? Hotd0g.readOptional(path)) ?? nil)
            guard let data else {
                lines.append("  \(name) (unreadable)")
                continue
            }
            guard let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil),
                  let dict = plist as? [String: Any] else {
                lines.append("  \(name) (\(data.count) bytes, not a dictionary plist)")
                continue
            }
            lines.append("  \(name) (\(data.count) bytes, \(dict.count) top-level keys)")
            var found: [String] = []
            collectProbePlistHits(dict, prefix: "", depth: 0, into: &found)
            for line in found.prefix(probeHitCap) {
                lines.append("  HIT plist=\(name) \(line)")
                hits += 1
            }
            if found.count > probeHitCap {
                lines.append("  … \(name) hits truncated at \(probeHitCap)")
            }
        }
        return hits
    }

    private static func collectProbePlistHits(
        _ dict: [String: Any], prefix: String, depth: Int, into found: inout [String]
    ) {
        guard depth <= 4 else { return }
        for key in dict.keys.sorted() {
            let path = prefix.isEmpty ? key : prefix + "." + key
            let value = dict[key] as Any
            if douyinKeyMatchesProbe(key) {
                found.append("key=\(path) value=\(probeValueSummary(foundationValue: value))")
            }
            if let nested = value as? [String: Any] {
                collectProbePlistHits(nested, prefix: path, depth: depth + 1, into: &found)
            }
        }
    }

    // MARK: - Probe value summaries (desensitised)

    /// One SQLite cell, kept as raw bytes plus its storage
    /// class so summaries never need the decoded string.
    struct DouyinProbeCell {
        var typeName: String
        var text: String?
        var integer: Int64?
        var data: Data
    }

    static func probeValueSummary(_ cell: DouyinProbeCell) -> String {
        var summary = "\(cell.typeName) len=\(cell.data.count) "
            + "sha256=\(String(BackupEngine.sha256Hex(of: cell.data).prefix(8)))"
        if let structured = probeStructuredSummary(data: cell.data) {
            summary += " " + structured
        }
        return summary
    }

    static func probeValueSummary(foundationValue value: Any) -> String {
        if let dict = value as? [String: Any] {
            return "dict \(probeDictionarySummary(dict))"
        }
        if let array = value as? [Any] {
            return "array count=\(array.count)"
        }
        if let data = value as? Data {
            var summary = "data len=\(data.count) "
                + "sha256=\(String(BackupEngine.sha256Hex(of: data).prefix(8)))"
            if let structured = probeStructuredSummary(data: data) {
                summary += " " + structured
            }
            return summary
        }
        if let number = value as? NSNumber {
            return probeIsBoolean(number)
                ? "bool=\(number.boolValue)" : "number=\(number.stringValue)"
        }
        if let string = value as? String {
            let data = Data(string.utf8)
            var summary = "text len=\(data.count) "
                + "sha256=\(String(BackupEngine.sha256Hex(of: data).prefix(8)))"
            if let structured = probeStructuredSummary(data: data) {
                summary += " " + structured
            }
            return summary
        }
        return "other type=\(type(of: value))"
    }

    /// If the bytes parse as a JSON/plist dictionary, list its
    /// subkey names with boolean/numeric subvalues (string
    /// subvalues stay desensitised). Arrays report count and
    /// element kinds only.
    private static func probeStructuredSummary(data: Data) -> String? {
        let trimmed = data.drop(while: { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
        if trimmed.first == UInt8(ascii: "{") || trimmed.first == UInt8(ascii: "[") {
            guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
            if let dict = object as? [String: Any] {
                return "json \(probeDictionarySummary(dict))"
            }
            if let array = object as? [Any] {
                return "json array count=\(array.count)"
            }
            return nil
        }
        if data.starts(with: Data("bplist".utf8)) || trimmed.first == UInt8(ascii: "<") {
            guard let object = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) else { return nil }
            if let dict = object as? [String: Any] {
                return "plist \(probeDictionarySummary(dict))"
            }
            if let array = object as? [Any] {
                return "plist array count=\(array.count)"
            }
        }
        return nil
    }

    private static func probeDictionarySummary(_ dict: [String: Any]) -> String {
        let parts = dict.keys.sorted().prefix(50).map { key -> String in
            let value = dict[key] as Any
            if let number = value as? NSNumber {
                return probeIsBoolean(number)
                    ? "\(key)=bool:\(number.boolValue)"
                    : "\(key)=number:\(number.stringValue)"
            }
            if let nested = value as? [String: Any] {
                return "\(key)=dict[\(nested.keys.sorted().prefix(20).joined(separator: ","))]"
            }
            if let array = value as? [Any] {
                return "\(key)=array[\(array.count)]"
            }
            if let string = value as? String {
                let data = Data(string.utf8)
                return "\(key)=text(len=\(data.count),"
                    + "sha256=\(String(BackupEngine.sha256Hex(of: data).prefix(8))))"
            }
            if let data = value as? Data {
                return "\(key)=data(len=\(data.count),"
                    + "sha256=\(String(BackupEngine.sha256Hex(of: data).prefix(8))))"
            }
            return "\(key)=\(type(of: value))"
        }
        let suffix = dict.count > 50 ? ", …(\(dict.count) subkeys)" : ""
        return "{\(parts.joined(separator: ", "))\(suffix)}"
    }

    private static func probeIsBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// Double-quoted SQLite identifier with embedded quotes
    /// escaped, for table/column names read from sqlite_master.
    static func probeQuotedIdentifier(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static let probeSQLiteTransient =
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Runs one read-only query and returns raw cells. A failed
    /// prepare/step returns no rows; the schema dump above
    /// still shows what exists.
    private static func probeQuery(
        _ db: OpaquePointer, _ sql: String, bindings: [String] = []
    ) -> [[DouyinProbeCell]] {
        probeQueryWithError(db, sql, bindings: bindings).rows
    }

    /// probeQuery plus the sqlite error text when the prepare
    /// fails (60000017 probe v2): v1 swallowed prepare errors,
    /// so "the copy has no UNIFYTABLE" could mean the table was
    /// missing OR the query never ran — the two readings point
    /// at opposite fixes, so the probe now prints which one it
    /// was, with sqlite's own message.
    private static func probeQueryWithError(
        _ db: OpaquePointer, _ sql: String, bindings: [String] = []
    ) -> (rows: [[DouyinProbeCell]], error: String?) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let stmt = statement else {
            let message = String(cString: sqlite3_errmsg(db))
            if let statement { sqlite3_finalize(statement) }
            return ([], message)
        }
        defer { sqlite3_finalize(stmt) }
        for (index, binding) in bindings.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), binding, -1, probeSQLiteTransient)
        }
        var rows: [[DouyinProbeCell]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [DouyinProbeCell] = []
            for column in 0..<sqlite3_column_count(stmt) {
                row.append(probeCell(stmt, column))
            }
            rows.append(row)
            if rows.count > 10_000 { break }
        }
        return (rows, nil)
    }

    private static func probeCell(_ stmt: OpaquePointer, _ column: Int32) -> DouyinProbeCell {
        switch sqlite3_column_type(stmt, column) {
        case SQLITE_INTEGER:
            let value = sqlite3_column_int64(stmt, column)
            return DouyinProbeCell(
                typeName: "integer", text: String(value), integer: value,
                data: Data(String(value).utf8))
        case SQLITE_FLOAT:
            let value = sqlite3_column_double(stmt, column)
            return DouyinProbeCell(
                typeName: "real", text: String(value), integer: nil,
                data: Data(String(value).utf8))
        case SQLITE_TEXT:
            guard let pointer = sqlite3_column_text(stmt, column) else {
                return DouyinProbeCell(typeName: "text", text: "", integer: nil, data: Data())
            }
            let count = Int(sqlite3_column_bytes(stmt, column))
            let data = Data(bytes: pointer, count: max(0, count))
            return DouyinProbeCell(
                typeName: "text", text: String(decoding: data, as: UTF8.self),
                integer: nil, data: data)
        case SQLITE_BLOB:
            guard let pointer = sqlite3_column_blob(stmt, column) else {
                return DouyinProbeCell(typeName: "blob", text: nil, integer: nil, data: Data())
            }
            let count = Int(sqlite3_column_bytes(stmt, column))
            return DouyinProbeCell(
                typeName: "blob", text: nil, integer: nil,
                data: Data(bytes: pointer, count: max(0, count)))
        default:
            return DouyinProbeCell(typeName: "null", text: nil, integer: nil, data: Data())
        }
    }
}
