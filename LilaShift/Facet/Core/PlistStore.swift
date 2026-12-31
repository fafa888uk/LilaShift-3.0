// SPDX-License-Identifier: GPL-3.0-only
//
//  PlistStore.swift
//  Direct preference edits with per-key snapshots. Never replace the entire
//  domain with a backup: other settings may have changed in the meantime.

import Foundation
import Darwin

enum PlistDomain: String, CaseIterable {
    case springboard = "com.apple.springboard"
    case globalPreferences = ".GlobalPreferences"
    case camera = "com.apple.camera"
    case coreAnimation = "com.apple.coreanimation"
    case pasteboard = "com.apple.Pasteboard"
    case accessibility = "com.apple.Accessibility"
    case safari = "com.apple.mobilesafari"
    // R2 tools line (checklist 180/187): system OTA preference domains
    // and the sharing daemon domain. All three live directly under
    // /private/var/mobile/Library/Preferences/, so the shared write
    // path (grant, cfprefsd flush, read-back verify) applies as-is.
    case softwareUpdateServices = "com.apple.softwareupdateservicesd"
    case mobileSoftwareUpdate = "com.apple.MobileSoftwareUpdate"
    case sharingd = "com.apple.sharingd"
    // Watch cross-version pairing (Facet v0.2.6 write set): the
    // NanoRegistry compatibility domain, read by the pairing
    // stack from this same file under Library/Preferences.
    case nanoRegistry = "com.apple.NanoRegistry"
    // Line F2 key-catalog domains (preference-key batches): every
    // domain below is a plain file under
    // /private/var/mobile/Library/Preferences/, so the shared
    // write path (grant, cfprefsd flush, read-back verify) applies
    // as-is. Raw values are the on-disk domain identifiers.
    case preferences = "com.apple.Preferences"
    case mobilePhone = "com.apple.mobilephone"
    case mobileSlideshow = "com.apple.mobileslideshow"
    case backboardd = "com.apple.backboardd"
    case demoSettings = "com.apple.demo-settings"
    case softwareUpdateSettings = "com.apple.softwareupdatesettings"
    case softwareUpdateServicesUIiOS = "com.apple.softwareupdateservices.ui.ios"
    case telephonyUtilities = "com.apple.TelephonyUtilities"
    case coreTelephony = "com.apple.coretelephony"
    case wifiUI = "com.apple.wifi.ui"
    case callHistory = "com.apple.CallHistory"
    case coreMotion = "com.apple.coremotion" // Facet spelling; Samae writes com.apple.CoreMotion — the lowercase form is the one the paired-domain mechanism was verified against
    case appStore = "com.apple.AppStore"
    case chronod = "com.apple.chronod"
    case telephonyPreferences = "com.apple.TelephonyPreferences"
    case cameraCapture = "com.apple.cameracapture"
    case uiKit = "com.apple.UIKit"
    case systemStatus = "com.apple.systemstatus"
    case systemStatusUI = "com.apple.SystemStatusUI"
    case ccPerformanceTrace = "com.apple.control-center.PerformanceTraceModule"

    var fileName: String { rawValue + ".plist" }
}

enum PlistStoreError: LocalizedError {
    case io(String)
    var errorDescription: String? {
        switch self {
        case .io(let s): return L("Read/write failed:") + " " + s
        }
    }
}

final class PlistStore {
    static let shared = PlistStore()

    let accessMethod = FacetAccessTier.current.channelLabel + " · Library/Preferences"
    private let transaction = NSLock()
    private let recordKey = "Facet.prefs.written.v1"
    private let inPlaceBackupDir = "/private/var/mobile/Library/SpringBoard/.facet-prefs"

    // MARK: - cfprefsd cache sync (upstream Facet v0.2.6, e2494e1)

    private typealias CFPreferencesFlushFn = @convention(c) (CFString, CFString) -> Void

    private static let cfPrefsFlushFn: CFPreferencesFlushFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let sym = dlsym(rtldDefault, "_CFPreferencesFlushCachesForIdentifier") else {
            return nil
        }
        return unsafeBitCast(sym, to: CFPreferencesFlushFn.self)
    }()

    /// Forces `cfprefsd` (`handleFlushSourceForDomainMessage:`, XPC op 4 — unguarded
    /// for all sandboxed clients) to synchronously flush any pending dirty changes to
    /// disk, clear its in-memory `_plist` cache and cached fd, and bump the domain's
    /// shared-memory generation counter so running processes reload from disk.
    func flushPreferencesDaemon(for domain: PlistDomain) {
        guard let flush = Self.cfPrefsFlushFn else { return }
        if domain == .globalPreferences {
            flush(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser)
        } else {
            flush(domain.rawValue as CFString, kCFPreferencesCurrentUser)
        }
    }

    // MARK: - Keys Facet has written (for restore)

    private func recordedKeys(_ domain: PlistDomain) -> [String] {
        let map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        return map[domain.rawValue] ?? []
    }

    private func legacySnapshotURL(_ domain: PlistDomain) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Facet/PreferenceBackups")
            .appendingPathComponent(domain.fileName)
    }

    private func snapshotPath(_ domain: PlistDomain) -> String {
        inPlaceBackupDir + "/" + domain.rawValue + ".snapshot.plist"
    }

    private func ownerKey(_ domain: PlistDomain) -> String {
        "Facet.prefs.owners.v1." + domain.rawValue
    }

    // Caller holds transaction. Only retire a legacy file after checking
    // the new copy, never just because a destination exists.
    private func backup(_ domain: PlistDomain) throws -> PreferenceBackup {
        let metadata = UserDefaults.standard.object(forKey: ownerKey(domain))
        guard metadata == nil || metadata is [String: String] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let legacyURL = legacySnapshotURL(domain)
        let legacy = try StoredFile.readIfPresent(legacyURL)
        let current = try Hotd0g.readOptional(snapshotPath(domain))
        var saved = try PreferenceBackup(read: { current ?? legacy },
                                         owners: metadata as? [String: String] ?? [:])
        if let legacy {
            if let current, current != legacy { throw CocoaError(.fileReadCorruptFile) }
            if current == nil { try saveBytes(legacy, domain: domain) }
            try FileManager.default.removeItem(at: legacyURL)
        }
        saved.includeLegacyKeys(recordedKeys(domain))
        return saved
    }

    private func saveBytes(_ data: Data, domain: PlistDomain) throws {
        try Hotd0g.ensureDirectory(inPlaceBackupDir)
        let path = snapshotPath(domain)
        // A partial restore must not truncate another page's history.
        // 60000009 (F-14): through the Hotd0g channel, not a
        // Foundation atomic write — the temp-file + rename dance
        // is exactly what a sandbox extension does not cover
        // (Hotd0g.swift's own header), so on token-only installs
        // the snapshot write could fail on every save and block
        // every PlistStore write at the backup stage. The
        // read-back equality check below stays as the guard.
        try Hotd0g.writeCreating(path, data)
        guard try Hotd0g.readOptional(path) == data else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func persist(_ backup: PreferenceBackup, domain: PlistDomain) throws {
        if let data = try backup.encoded() {
            try saveBytes(data, domain: domain)
        } else if try Hotd0g.readOptional(snapshotPath(domain)) != nil {
            try Hotd0g.remove(snapshotPath(domain))
        }
        UserDefaults.standard.set(backup.owners, forKey: ownerKey(domain))
        // Any remaining legacy names are in the persisted snapshot now.
        clearRecorded(domain)
    }

    private func snapshot(_ domain: PlistDomain, keys: Set<String>, current: [String: Any],
                          owner: PreferenceBackup.Owner) throws {
        var saved = try backup(domain)
        do {
            try saved.capture(keys, current: current, owner: owner)
        } catch is PreferenceBackup.Conflict {
            throw PlistStoreError.io(LilaCopy.localized(
                "此设置已有其他页面的备份。请先在原页面还原。",
                "Another page owns this backup. Restore it there first."))
        }
        try persist(saved, domain: domain)
    }

    func backupDate(_ domain: PlistDomain) -> Date? {
        Hotd0g.modificationDate(snapshotPath(domain))
            ?? (try? legacySnapshotURL(domain).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func originalValues(for domain: PlistDomain, keys: Set<String>,
                        owner: PreferenceBackup.Owner) throws -> [String: [Any]] {
        transaction.lock()
        defer { transaction.unlock() }
        return try backup(domain).scoped(keys, owner: owner)
    }

    private func clearRecorded(_ domain: PlistDomain) {
        var map = UserDefaults.standard.dictionary(forKey: recordKey) as? [String: [String]] ?? [:]
        map.removeValue(forKey: domain.rawValue)
        UserDefaults.standard.set(map, forKey: recordKey)
    }

    // MARK: - Direct system plist I/O via hotd0g

    /// Reads the real system preference file under `/private/var/mobile/Library/Preferences/`.
    /// We must NOT use `CFPreferencesCopyAppValue` / `CFPreferencesSetAppValue` for
    /// `com.apple.springboard`, because iOS redirects sandboxed app-domain calls to
    /// the app's own container plist where SpringBoard never reads them.
    func value(forKey key: String, domain: PlistDomain) -> Any? {
        readDiskDictionary(domain)?[key]
    }

    /// Reads the entire preference dictionary once (avoids repeated hotd0g grants during load).
    func dictionary(for domain: PlistDomain) -> [String: Any] {
        readDiskDictionary(domain) ?? [:]
    }

    /// Verification must distinguish a failed read from a genuinely empty plist.
    func verifiedDictionary(for domain: PlistDomain) throws -> [String: Any] {
        guard let dictionary = readDiskDictionary(domain) else {
            throw CocoaError(.fileReadUnknown)
        }
        return dictionary
    }

    func allKeys(_ domain: PlistDomain) -> [String] {
        Array(dictionary(for: domain).keys).sorted()
    }

    private func readDiskDictionary(_ domain: PlistDomain) -> [String: Any]? {
        guard (try? Hotd0g.grant("/private/var/mobile/Library")) != nil else { return nil }
        // Flush cfprefsd first so pending in-memory changes are committed
        // to disk and the daemon drops its cached _plist / fd before we
        // read (upstream Facet v0.2.6, e2494e1).
        flushPreferencesDaemon(for: domain)
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        // Read through Hotd0g's open() path, not FileManager:
        // the consumed sandbox extension covers plain syscalls,
        // and Foundation may route through services the
        // extension does not cover.
        guard let data = (try? Hotd0g.readOptional(path)) ?? nil,
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let parsed = obj as? [String: Any] else { return nil }
        return parsed
    }

    func hasBackup(_ domain: PlistDomain) -> Bool {
        !recordedKeys(domain).isEmpty || Hotd0g.fileExists(snapshotPath(domain))
            || FileManager.default.fileExists(atPath: legacySnapshotURL(domain).path)
    }

    // MARK: - Write

    /// Applies `changes` directly to `/private/var/mobile/Library/Preferences/<domain>.plist`.
    /// Always returns `true` (direct-file write) because `cfprefsd` caches preferences in memory
    /// and requires a full device reboot to reload disk edits.
    @discardableResult
    func write(_ domain: PlistDomain, changes: [String: Any?], owner: PreferenceBackup.Owner,
               log: (String) -> Void) throws -> Bool {
        guard !changes.isEmpty else { return false }
        transaction.lock()
        defer { transaction.unlock() }
        for (key, value) in changes {
            FacetLog.shared.append("[prefs] set \(key) = \(value.map { "\($0)" } ?? "<remove>") in \(domain.fileName)")
        }
        try writeFileFallback(domain, changes: changes, captureFor: owner, log: log)
        return true
    }

    /// Writes the plist file directly after granting `/private/var/mobile/Library`.
    private func writeFileFallback(_ domain: PlistDomain, changes: [String: Any?],
                                   captureFor owner: PreferenceBackup.Owner?, log: (String) -> Void) throws {
        do {
            try Hotd0g.grant("/private/var/mobile/Library")
        } catch {
            // Name the stage, then let FacetAccessTier supply
            // the tier-correct cause: with a pasted token this
            // means the token does not cover Library (or went
            // stale at the last reboot); for direct signings —
            // whose shim grants by itself — the old text sent
            // the user to regenerate a token they never use,
            // which could not change the outcome. Only the
            // random-bundle tier hears about tokens now.
            throw PlistStoreError.io(
                LilaCopy.localized(
                    "获取 Library 访问权限失败（授权阶段）。",
                    "Library access grant failed (grant stage). ")
                + FacetAccessTier.failureText(
                    underlying: error.localizedDescription,
                    target: "/private/var/mobile/Library"))
        }
        let path = "/private/var/mobile/Library/Preferences/" + domain.fileName
        let url = URL(fileURLWithPath: path)
        // Flush cfprefsd before reading so any pending dirty keys in memory
        // are committed to disk first and cfprefsd drops its cached
        // _plist / fd (upstream Facet v0.2.6, e2494e1). Read through
        // Hotd0g first, like readDiskDictionary: the consumed sandbox
        // extension covers plain syscalls, not every Foundation route
        // (upstream Facet v0.2.6, 2ab2de0).
        flushPreferencesDaemon(for: domain)
        let existing = try Hotd0g.readOptional(path) ?? (try StoredFile.readIfPresent(url))
        var dict = try existing.map { try StoredFile.dictionary($0, at: url) } ?? [:]
        if let owner {
            do {
                try snapshot(domain, keys: Set(changes.keys), current: dict, owner: owner)
            } catch {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "备份原值失败（备份阶段，未写入）：\(error.localizedDescription)",
                        "Backing up original values failed (backup stage, nothing written): \(error.localizedDescription)"))
            }
        }
        for (key, value) in changes {
            if let value {
                dict[key] = value
            } else {
                dict.removeValue(forKey: key)
            }
        }
        // Preflight validation, upstream Facet v0.2.6 (2ab2de0): the
        // encoded bytes must carry the binary-plist magic and re-parse
        // as a dictionary before anything touches the disk.
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0),
              data.starts(with: Data("bplist00".utf8)),
              (try? StoredFile.dictionary(data, at: url)) != nil else {
            throw PlistStoreError.io("could not encode valid binary plist for \(domain.fileName)")
        }
        // Write in place through Hotd0g (open O_WRONLY, no truncate on
        // open): Foundation's write may go through a temp file + rename
        // the sandbox extension does not cover. Unlock first if
        // the plist carries the immutable flag, restore after.
        let wasLocked = Hotd0g.isLocked(path) == true
        if wasLocked {
            do { try Hotd0g.setLocked(path, false) } catch {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "解除 \(domain.fileName) 锁定失败（解锁阶段）：\(error.localizedDescription)",
                        "Unlocking \(domain.fileName) failed (unlock stage): \(error.localizedDescription)"))
            }
        }
        defer { if wasLocked { try? Hotd0g.setLocked(path, true) } }
        // Rollback, upstream Facet v0.2.6 (2ab2de0): if the write or the
        // read-back verification fails, restore the exact previous bytes
        // (or remove a file this write created) before reporting the
        // failure, so a failed apply never leaves a half-written domain.
        // The per-key originals snapshot above stays the restore path
        // for successful writes.
        do {
            do {
                if existing != nil {
                    try Hotd0g.write(path, data)
                } else {
                    try Hotd0g.writeCreating(path, data)
                }
            } catch {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "写入 \(domain.fileName) 失败（写入阶段）：\(error.localizedDescription)",
                        "Writing \(domain.fileName) failed (write stage): \(error.localizedDescription)"))
            }
            // Semantic read-back: cfprefsd may normalize the file,
            // so byte equality is the wrong check here (upstream's
            // writeVerified byte compare serves plain files via
            // Hotd0g.writeVerified). Every changed key must read back
            // with the intended value (or be absent when removed).
            let readBack = readDiskDictionary(domain) ?? [:]
            for (key, value) in changes {
                let matches: Bool
                if let value {
                    matches = (readBack[key] as? NSObject)?.isEqual(value as? NSObject) ?? false
                } else {
                    matches = readBack[key] == nil
                }
                guard matches else {
                    throw PlistStoreError.io(
                        LilaCopy.localized(
                            "写入后回读不一致（校验阶段）：\(key) 未确认落盘，请重启后再看或用还原恢复。",
                            "Read-back mismatch (verify stage): \(key) not confirmed on disk; reboot and check, or restore."))
                }
            }
        } catch {
            // Line I2 self-heal hardening: the rollback write used to
            // be best-effort (`try?`) and silent. A failed rollback
            // is now an explicit failure state of its own — aligned
            // with the MG path's "restore failed" report — so a
            // half-written domain is never masked by the original
            // error. (The semantic per-key read-back above stays:
            // byte equality is the wrong check here because
            // cfprefsd normalizes preference files — deliberate
            // deviation, kept.)
            var rollbackFailed = false
            do {
                if let existing {
                    try Hotd0g.write(path, existing)
                } else {
                    try Hotd0g.remove(path)
                }
            } catch { rollbackFailed = true }
            if rollbackFailed {
                throw PlistStoreError.io(
                    LilaCopy.localized(
                        "恢复失败：\(domain.fileName) 写入失败且回写原文件也失败，文件可能处于不一致状态。请勿继续写入，先重启设备再检查。原始错误：\(error.localizedDescription)",
                        "Restore failed: writing \(domain.fileName) failed and writing the original file back also failed; the file may be inconsistent. Do not keep writing — reboot and check. Original error: \(error.localizedDescription)"))
            }
            throw error
        }
        // Flush cfprefsd again after the verified disk write to clear any
        // race-read cache and increment the domain's shmem generation
        // counter (upstream Facet v0.2.6, e2494e1).
        flushPreferencesDaemon(for: domain)
        if domain == .globalPreferences, let probeKey = changes.keys.first {
            _ = CFPreferencesCopyValue(
                probeKey as CFString,
                kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
        }
        FacetLog.shared.append("[prefs] wrote + verified + synced cfprefsd for \(changes.count) key(s) in \(domain.fileName) — reboot required")
        log("wrote + verified + synced cfprefsd (\(changes.count) key(s)) in \(domain.fileName) (reboot required)")
    }

    // MARK: - Restore

    /// Re-read under lock. A page's cached plan alone must never authorize
    /// resetting a key or dropping its backup.
    @discardableResult
    func restore(_ domain: PlistDomain, keys: Set<String>, owner: PreferenceBackup.Owner,
                 requireAll: Bool = false,
                 verify: (([String: Any]) throws -> Void)? = nil,
                 log: (String) -> Void) throws -> Bool {
        guard !keys.isEmpty else { return false }
        transaction.lock()
        defer { transaction.unlock() }
        var saved = try backup(domain)
        let restored = try saved.restore(keys, owner: owner) { changes in
            guard !requireAll || changes.count == keys.count else {
                throw PlistStoreError.io(LilaCopy.localized(
                    "备份已变化，请重新读取。", "Backup changed; reload the page."))
            }
            try writeFileFallback(domain, changes: changes, captureFor: nil, log: log)
            if let verify { try verify(verifiedDictionary(for: domain)) }
        }
        if restored { try persist(saved, domain: domain) }
        return restored
    }

    /// Total recorded originals across every domain (one-click
    /// restore scan). Unreadable domains count as zero here; the
    /// restore path below throws on them instead of skipping.
    func totalRecordedOriginals() -> Int {
        var total = 0
        for domain in PlistDomain.allCases {
            transaction.lock()
            if let saved = try? backup(domain) { total += saved.originals.count }
            transaction.unlock()
        }
        return total
    }

    /// One-click restore: write back every recorded original in
    /// every domain, bucketed by recorded owner so each key goes
    /// through the same owner-scoped, verified restore path the
    /// individual pages use. Returns how many keys were actually
    /// consumed from the backups (before/after difference), so a
    /// key another owner still holds is never counted as restored.
    func restoreAllRecorded(log: (String) -> Void) throws -> Int {
        var total = 0
        for domain in PlistDomain.allCases {
            let buckets: [(PreferenceBackup.Owner, Set<String>)]
            let before: Int
            transaction.lock()
            do {
                let saved = try backup(domain)
                before = saved.originals.count
                var grouped: [PreferenceBackup.Owner: Set<String>] = [:]
                for key in saved.originals.keys {
                    // Unowned (pre-ownership) keys permit any owner;
                    // bucket them with springBoard, matching the
                    // legacy ownership assigned in includeLegacyKeys.
                    let owner = saved.owners[key]
                        .flatMap(PreferenceBackup.Owner.init(rawValue:)) ?? .springBoard
                    grouped[owner, default: []].insert(key)
                }
                buckets = grouped.map { ($0.key, $0.value) }
            } catch {
                transaction.unlock()
                throw error
            }
            transaction.unlock()
            guard !buckets.isEmpty else { continue }
            for (owner, keys) in buckets {
                _ = try restore(domain, keys: keys, owner: owner, log: log)
            }
            transaction.lock()
            let after = (try? backup(domain))?.originals.count ?? before
            transaction.unlock()
            total += max(0, before - after)
        }
        return total
    }

    // MARK: - Diagnostics

    func diagnostics() -> String {
        transaction.lock()
        defer { transaction.unlock() }
        var lines: [String] = ["access: \(accessMethod)"]
        for domain in PlistDomain.allCases {
            guard let saved = try? backup(domain) else {
                lines.append("\(domain.rawValue): backup read failed")
                continue
            }
            let recorded = saved.originals.keys.sorted()
            lines.append("\(domain.rawValue): written=\(recorded.count)")
            var sample: [String] = []
            for key in recorded.prefix(6) {
                if let v = value(forKey: key, domain: domain) { sample.append("\(key)=\(v)") }
            }
            if !sample.isEmpty { lines.append("   " + sample.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }
}
