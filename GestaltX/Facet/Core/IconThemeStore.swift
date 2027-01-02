// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeStore.swift
//  Custom app icons via WebClips (`ApplicationBundleIdentifier`) + automatic
//  in-place swap in SpringBoard's `IconState.plist` so the original app icon
//  moves to the App Library automatically on NeoSpring respring.
//

import Combine
import Foundation
import UIKit
import Darwin

enum IconThemeError: LocalizedError {
    case invalidInput(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let s): return s
        case .io(let s): return L("Read/write failed:") + " " + s
        }
    }
}

struct HomeScreenApp: Identifiable, Hashable {
    let bundleID: String
    let displayName: String

    var id: String { bundleID }
}

struct ThemedIconRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let bundleID: String
    let webclipID: String
    let title: String
    let hideOriginal: Bool
    let createdAt: Date
    /// Layout already restored but the .webclip directory could
    /// not be deleted (EPERM); kept so the user can retry the
    /// cleanup or long-press-delete the leftover icon. Optional
    /// so records saved by older builds still decode.
    var pendingCleanup: Bool? = nil
}

final class IconThemeStore {
    static let shared = IconThemeStore()

    private let fm = FileManager.default
    private let libraryRoot = "/private/var/mobile/Library"
    private let webClipsDir = "/private/var/mobile/Library/WebClips"
    private let iconStatePath = "/private/var/mobile/Library/SpringBoard/IconState.plist"
    private let desiredIconStatePath = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"

    private let inPlaceBasePath = "/private/var/mobile/Library/SpringBoard/.facet-icontheme"

    private var legacyBaseDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Facet/IconTheme", isDirectory: true)
    }

    private var baseDir: URL {
        URL(fileURLWithPath: inPlaceBasePath, isDirectory: true)
    }

    private var backupsDir: URL {
        baseDir.appendingPathComponent("Backups", isDirectory: true)
    }

    private var thumbnailsDir: URL {
        baseDir.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    private var recordsURL: URL {
        baseDir.appendingPathComponent("records.json")
    }

    private var iconStateBackupURL: URL {
        backupsDir.appendingPathComponent("IconState.plist")
    }

    private var desiredIconStateBackupURL: URL {
        backupsDir.appendingPathComponent("DesiredIconState.plist")
    }

    private func migrateLegacyIfNeeded() {
        guard fm.fileExists(atPath: legacyBaseDir.path) else { return }
        try? Hotd0g.grant(libraryRoot)
        try? Hotd0g.ensureDirectory(backupsDir.path)
        try? Hotd0g.ensureDirectory(thumbnailsDir.path)
        let pairs: [(URL, String)] = [
            (legacyBaseDir.appendingPathComponent("records.json"), recordsURL.path),
            (legacyBaseDir.appendingPathComponent("Backups/IconState.plist"), iconStateBackupURL.path),
            (legacyBaseDir.appendingPathComponent("Backups/DesiredIconState.plist"), desiredIconStateBackupURL.path),
        ]
        for (src, dst) in pairs where fm.fileExists(atPath: src.path) {
            if !Hotd0g.fileExists(dst), let data = try? Data(contentsOf: src) {
                try? Hotd0g.writeCreating(dst, data)
            }
            if Hotd0g.fileExists(dst) {
                try? fm.removeItem(at: src)
            }
        }
        let legacyThumbs = legacyBaseDir.appendingPathComponent("Thumbnails", isDirectory: true)
        if let items = try? fm.contentsOfDirectory(at: legacyThumbs, includingPropertiesForKeys: nil) {
            for item in items {
                let dst = thumbnailsDir.appendingPathComponent(item.lastPathComponent).path
                if !Hotd0g.fileExists(dst), let data = try? Data(contentsOf: item) {
                    try? Hotd0g.writeCreating(dst, data)
                }
                if Hotd0g.fileExists(dst) {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    var hasLayoutBackup: Bool {
        migrateLegacyIfNeeded()
        return Hotd0g.fileExists(iconStateBackupURL.path)
    }

    var backupDate: Date? {
        migrateLegacyIfNeeded()
        return Hotd0g.modificationDate(iconStateBackupURL.path)
    }

    // MARK: - Records & Thumbnails

    func loadRecords() -> [ThemedIconRecord] {
        (try? readRecords()) ?? []
    }

    /// A failed read must never turn into an empty list during a mutation.
    private func readRecords() throws -> [ThemedIconRecord] {
        migrateLegacyIfNeeded()
        guard let data = try Hotd0g.readOptional(recordsURL.path) else {
            return []
        }
        let list = try JSONDecoder().decode([ThemedIconRecord].self, from: data)
        guard list.allSatisfy({ !$0.webclipID.isEmpty && !$0.webclipID.contains("/") }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveRecords(_ records: [ThemedIconRecord]) throws {
        try Hotd0g.ensureDirectory(baseDir.path)
        let data = try JSONEncoder().encode(records)
        try Hotd0g.writeCreating(recordsURL.path, data)
    }

    func thumbnailData(for record: ThemedIconRecord) -> Data? {
        migrateLegacyIfNeeded()
        let url = thumbnailsDir.appendingPathComponent("\(record.webclipID).png")
        if let thumb = (try? Hotd0g.readOptional(url.path)) ?? nil {
            return thumb
        }
        let clipIcon = "\(webClipsDir)/\(record.webclipID).webclip/icon.png"
        return (try? Hotd0g.readOptional(clipIcon)) ?? nil
    }

    private func saveThumbnail(_ pngData: Data, webclipID: String) {
        try? Hotd0g.ensureDirectory(thumbnailsDir.path)
        let url = thumbnailsDir.appendingPathComponent("\(webclipID).png")
        try? Hotd0g.writeCreating(url.path, pngData)
    }

    private func removeThumbnail(webclipID: String) {
        let url = thumbnailsDir.appendingPathComponent("\(webclipID).png")
        try? Hotd0g.remove(url.path)
    }

    // MARK: - Scan Home Screen Apps from IconState.plist

    func scanHomeScreenApps() throws -> [HomeScreenApp] {
        try Hotd0g.grant(libraryRoot)
        guard let data = fm.contents(atPath: iconStatePath),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            throw IconThemeError.io("IconState.plist could not be read")
        }
        var found: [String] = []
        var seen = Set<String>()

        func collect(_ value: Any?) {
            if let str = value as? String {
                // Skip WebClip 32-hex IDs; keep standard reverse-DNS bundle IDs.
                if str.contains("."), seen.insert(str).inserted {
                    found.append(str)
                }
            } else if let arr = value as? [Any] {
                for item in arr { collect(item) }
            } else if let d = value as? [String: Any] {
                if let sub = d["iconLists"] { collect(sub) }
            }
        }

        collect(dict["buttonBar"])
        collect(dict["iconLists"])

        return found.map { id in
            HomeScreenApp(bundleID: id, displayName: Self.friendlyName(for: id))
        }
    }

    // MARK: - Apply Custom Icon

    func apply(bundleID: String, title: String, iconPNG: Data, hideOriginal: Bool,
               log: (String) -> Void) throws -> ThemedIconRecord {
        let cleanID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.contains(".") else {
            throw IconThemeError.invalidInput(L("Enter a valid Bundle ID (for example com.tencent.xin)."))
        }
        guard !cleanTitle.isEmpty else {
            throw IconThemeError.invalidInput(L("Enter a display name for the icon."))
        }

        try Hotd0g.grant(libraryRoot)
        try backupIconStateIfNeeded(log)

        // Reuse existing webclip if this bundleID was already themed.
        var records = try readRecords()
        let existingIndex = records.firstIndex { $0.bundleID == cleanID }
        let webclipID = existingIndex.map { records[$0].webclipID }
            ?? UUID().uuidString.replacingOccurrences(of: "-", with: "")

        // 1. Create WebClips/<id>.webclip with a *forced* grant
        // for WebClips itself before mkdir. The Library grant
        // above (IconState backup) made every later plain grant
        // of WebClips a cache no-op — in Hotd0g.grant's coverage
        // check and in the shim's granted-ancestor cache — so
        // the WebClips directory's own sandbox extension was
        // never consumed and creating the clip directory came
        // back EPERM on device (58000059). The delete path had
        // the same bug; creation now uses the same forced-grant
        // order it was fixed with.
        let clipDir = try createWebClipDirectory(webclipID: webclipID, log: log)

        // 2. Write icon.png
        let iconPath = "\(clipDir)/icon.png"
        try writeRawFile(iconPath, data: iconPNG)
        log("wrote \(webclipID).webclip/icon.png (\(iconPNG.count)B)")

        // 3. Write Info.plist with ApplicationBundleIdentifier (direct app launch, no Safari)
        let info: [String: Any] = [
            "ApplicationBundleIdentifier": cleanID,
            "Title": cleanTitle,
            "FullScreen": true,
            "ClassicMode": false,
            "IconIsPrecomposed": true,
            "IconIsScreenShotBased": false,
            "RemovalDisallowed": false,
            "URL": "https://facet.local",
        ]
        guard let infoData = try? PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0) else {
            throw IconThemeError.io("could not encode WebClip Info.plist")
        }
        try writeRawFile("\(clipDir)/Info.plist", data: infoData)
        log("wrote \(webclipID).webclip/Info.plist → \(cleanID)")

        // Phase 2: read back icon and Info.plist; never report
        // success on a write that did not land.
        let iconBack = try Hotd0g.readOptional(iconPath)
        let infoBack = try Hotd0g.readOptional("\(clipDir)/Info.plist")
        let parsed = infoBack.flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }
        guard iconBack == iconPNG,
              parsed?["ApplicationBundleIdentifier"] as? String == cleanID,
              parsed?["Title"] as? String == cleanTitle else {
            throw IconThemeError.io(LilaCopy.localized("图标写入后回读校验未通过。原布局备份已保留，请刷新主屏幕后重试。", "Icon write did not verify on read-back. The original layout backup is kept; refresh SpringBoard and retry."))
        }
        log("icon read-back verified for \(cleanID)")

        // 4. Update IconState.plist (+ DesiredIconState.plist if present)
        if hideOriginal {
            let swapped = try swapInIconState(from: cleanID, to: webclipID, appendIfMissing: true, log: log)
            log(swapped ? "replaced \(cleanID) in place with \(webclipID)" : "added \(webclipID) to home screen")
        } else {
            _ = try appendToIconStateIfAbsent(webclipID, log: log)
            log("added \(webclipID) to home screen (kept original)")
        }

        let record = ThemedIconRecord(
            id: existingIndex.map { records[$0].id } ?? UUID(),
            bundleID: cleanID,
            webclipID: webclipID,
            title: cleanTitle,
            hideOriginal: hideOriginal,
            createdAt: Date()
        )
        if let idx = existingIndex {
            records[idx] = record
        } else {
            records.insert(record, at: 0)
        }
        try saveRecords(records)
        saveThumbnail(iconPNG, webclipID: webclipID)
        return record
    }

    // MARK: - Restore Single / All

    func restore(_ record: ThemedIconRecord, log: (String) -> Void) throws {
        try Hotd0g.grant(libraryRoot)
        let clipDir = "\(webClipsDir)/\(record.webclipID).webclip"
        var records = try readRecords()
        guard records.contains(where: { $0.id == record.id && $0.webclipID == record.webclipID }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }

        if record.hideOriginal {
            _ = try swapInIconState(from: record.webclipID, to: record.bundleID, appendIfMissing: false, log: log)
            log("restored \(record.bundleID) in IconState.plist")
        } else {
            try removeFromIconState(record.webclipID, log: log)
            log("removed \(record.webclipID) from IconState.plist")
        }

        let removal = removeWebClipDirectory(clipDir, log: log)
        if removal.removed {
            log("removed \(record.webclipID).webclip")
            records.removeAll { $0.id == record.id }
            try saveRecords(records)
            removeThumbnail(webclipID: record.webclipID)
            return
        }
        // The layout is already restored; a leftover .webclip
        // must not fail the restore or lose the record. Mark it
        // pending cleanup and tell the user the two real ways
        // out: retry here, or long-press-delete the leftover
        // icon (clips are created removable). Re-importing the
        // token does not fix this EPERM and is not suggested.
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index].pendingCleanup = true
        }
        try saveRecords(records)
        throw IconThemeError.io(
            LilaCopy.localized(
                "原图标已恢复到主屏幕记录，自定义图标文件待清理：\(removal.detail)。请刷新 SpringBoard 后长按主屏幕上的自定义图标删除残留，或稍后在本页点「重试清理」。",
                "The original icon is back in the layout; the custom icon file is pending cleanup: \(removal.detail). Refresh SpringBoard, then long-press the custom icon on the Home Screen to delete the leftover, or retry cleanup here later."))
    }

    /// restoreAll plus the number of themed-icon records it
    /// cleared, so callers reporting the outcome do not have
    /// to hardcode a count they never measured.
    func restoreAllReturningCount(log: (String) -> Void) throws -> Int {
        let count = try readRecords().count
        try restoreAll(log: log)
        return count
    }

    func restoreAll(log: (String) -> Void) throws {
        try Hotd0g.grant(libraryRoot)
        migrateLegacyIfNeeded()
        let records = try readRecords()
        // Validate both snapshots before deleting any clips or their recovery records.
        guard let primary = try Hotd0g.readOptional(iconStateBackupURL.path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let desired = try Hotd0g.readOptional(desiredIconStateBackupURL.path)
        _ = try StoredFile.dictionary(primary, at: iconStateBackupURL)
        if let desired {
            _ = try StoredFile.dictionary(desired, at: desiredIconStateBackupURL)
        }
        try writeRawFile(iconStatePath, data: primary)
        log("restored original IconState.plist")
        if let desired {
            try writeRawFile(desiredIconStatePath, data: desired)
            log("restored original DesiredIconState.plist")
        }

        var pending: [ThemedIconRecord] = []
        var pendingDetails: [String] = []
        for rec in records {
            let removal = removeWebClipDirectory(
                "\(webClipsDir)/\(rec.webclipID).webclip", log: log)
            if removal.removed {
                removeThumbnail(webclipID: rec.webclipID)
            } else {
                var marked = rec
                marked.pendingCleanup = true
                pending.append(marked)
                pendingDetails.append(removal.detail)
            }
        }
        log("removed \(records.count - pending.count) WebClip(s), \(pending.count) pending cleanup")
        try saveRecords(pending)
        if pending.isEmpty {
            try? Hotd0g.remove(iconStateBackupURL.path)
            try? Hotd0g.remove(desiredIconStateBackupURL.path)
            return
        }
        throw IconThemeError.io(
            LilaCopy.localized(
                "原布局已恢复，\(pending.count) 个自定义图标文件待清理：\(pendingDetails.joined(separator: "；"))。请刷新 SpringBoard 后长按主屏幕上的自定义图标删除残留，或稍后在本页点「重试清理」。",
                "The original layout is restored; \(pending.count) custom icon file(s) are pending cleanup: \(pendingDetails.joined(separator: "; ")). Refresh SpringBoard, then long-press the custom icons on the Home Screen to delete the leftovers, or retry cleanup here later."))
    }

    // MARK: - IconState.plist Helpers

    private func backupIconStateIfNeeded(_ log: (String) -> Void) throws {
        migrateLegacyIfNeeded()
        try Hotd0g.ensureDirectory(backupsDir.path)
        for (path, data, _) in try layouts() {
            let url = path == iconStatePath ? iconStateBackupURL : desiredIconStateBackupURL
            if let saved = try Hotd0g.readOptional(url.path) {
                _ = try StoredFile.dictionary(saved, at: url)
                continue
            }
            try Hotd0g.writeCreating(url.path, data)
            log("backed up \(url.lastPathComponent) (\(data.count)B)")
        }
    }

    /// Only the secondary layout may be absent. Decode both before any edits.
    private func layouts() throws -> [(String, Data, [String: Any])] {
        var result: [(String, Data, [String: Any])] = []
        for path in [iconStatePath, desiredIconStatePath] {
            let url = URL(fileURLWithPath: path)
            guard let data = try StoredFile.readIfPresent(url) else {
                if path == iconStatePath {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                continue
            }
            result.append((path, data, try StoredFile.dictionary(data, at: url)))
        }
        return result
    }

    private func swapInIconState(from oldID: String, to newID: String,
                                 appendIfMissing: Bool, log: (String) -> Void) throws -> Bool {
        var swappedPrimary = false
        for (path, _, layout) in try layouts() {
            var dict = layout

            var replaced = false
            if let bar = dict["buttonBar"] {
                dict["buttonBar"] = replaceValue(bar, from: oldID, to: newID, replaced: &replaced)
            }
            if let lists = dict["iconLists"] {
                dict["iconLists"] = replaceValue(lists, from: oldID, to: newID, replaced: &replaced)
            }

            if !replaced && appendIfMissing && !containsIdentifier(dict, id: newID) {
                var pages = (dict["iconLists"] as? [Any]) ?? []
                if var lastPage = pages.last as? [Any] {
                    lastPage.append(newID)
                    pages[pages.count - 1] = lastPage
                } else {
                    pages.append([newID])
                }
                dict["iconLists"] = pages
            }

            guard let encoded = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
                throw IconThemeError.io("could not encode \((path as NSString).lastPathComponent)")
            }
            try writeRawFile(path, data: encoded)
            if path == iconStatePath { swappedPrimary = replaced }
        }
        return swappedPrimary
    }

    private func appendToIconStateIfAbsent(_ newID: String, log: (String) -> Void) throws -> Bool {
        for (path, _, layout) in try layouts() {
            var dict = layout
            if containsIdentifier(dict, id: newID) { continue }
            var pages = (dict["iconLists"] as? [Any]) ?? []
            if var lastPage = pages.last as? [Any] {
                lastPage.append(newID)
                pages[pages.count - 1] = lastPage
            } else {
                pages.append([newID])
            }
            dict["iconLists"] = pages
            guard let encoded = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
                throw IconThemeError.io("could not encode \((path as NSString).lastPathComponent)")
            }
            try writeRawFile(path, data: encoded)
        }
        return true
    }

    private func removeFromIconState(_ targetID: String, log: (String) -> Void) throws {
        for (path, _, layout) in try layouts() {
            var dict = layout
            if let bar = dict["buttonBar"] {
                dict["buttonBar"] = removeValue(bar, target: targetID)
            }
            if let lists = dict["iconLists"] {
                dict["iconLists"] = removeValue(lists, target: targetID)
            }
            let encoded = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
            try writeRawFile(path, data: encoded)
        }
    }

    private func replaceValue(_ value: Any, from oldID: String, to newID: String, replaced: inout Bool) -> Any {
        if let str = value as? String {
            if str == oldID {
                replaced = true
                return newID
            }
            return str
        }
        if let arr = value as? [Any] {
            return arr.map { replaceValue($0, from: oldID, to: newID, replaced: &replaced) }
        }
        if var d = value as? [String: Any], let sub = d["iconLists"] {
            d["iconLists"] = replaceValue(sub, from: oldID, to: newID, replaced: &replaced)
            return d
        }
        return value
    }

    private func removeValue(_ value: Any, target: String) -> Any {
        if let arr = value as? [Any] {
            return arr.compactMap { item -> Any? in
                if let str = item as? String, str == target { return nil }
                return removeValue(item, target: target)
            }
        }
        if var d = value as? [String: Any], let sub = d["iconLists"] {
            d["iconLists"] = removeValue(sub, target: target)
            return d
        }
        return value
    }

    private func containsIdentifier(_ value: Any, id: String) -> Bool {
        if let str = value as? String { return str == id }
        if let arr = value as? [Any] { return arr.contains { containsIdentifier($0, id: id) } }
        if let d = value as? [String: Any] {
            return d.values.contains { containsIdentifier($0, id: id) }
        }
        return false
    }

    // MARK: - Low-level File Helpers

    /// Creates `WebClips/<webclipID>.webclip` for a new custom
    /// icon and returns its path.
    ///
    /// Grant order is the fix: a forced shim grant for WebClips
    /// itself runs *before* mkdir, bypassing the granted-ancestor
    /// caches that turned the old plain `Hotd0g.grant(webClipsDir)`
    /// into a no-op after Library was granted. mkdir is retried
    /// with the grant re-forced between attempts (the first grant
    /// may race token consumption in this process), and the new
    /// clip directory gets its own forced grant so the icon.png /
    /// Info.plist writes inside it hold an extension too. A final
    /// failure carries the grant result and WebClips stat, so
    /// EPERM can be told apart from a missing directory.
    private func createWebClipDirectory(webclipID: String,
                                        log: (String) -> Void) throws -> String {
        let clipDir = "\(webClipsDir)/\(webclipID).webclip"
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: clipDir, isDirectory: &isDir), isDir.boolValue {
            return clipDir
        }
        if !fm.fileExists(atPath: webClipsDir, isDirectory: &isDir) || !isDir.boolValue {
            // WebClips itself missing: only the Library grant can
            // create it. Then fall through — nothing inside it is
            // touched until the forced grant below has run.
            try Hotd0g.grant(libraryRoot)
            if mkdir(webClipsDir, 0o755) != 0, errno != EEXIST {
                throw IconThemeError.io(
                    "mkdir \(webClipsDir): \(String(cString: strerror(errno)))")
            }
        }

        var lastDetail = ""
        for attempt in 0..<3 {
            let grantDetail = Hotd0g.grantForced(webClipsDir)
            if attempt == 0 {
                log("forced grant \(webClipsDir): \(grantDetail)")
            }
            if mkdir(clipDir, 0o755) == 0 || errno == EEXIST {
                let clipGrant = Hotd0g.grantForced(clipDir)
                log("created \(webclipID).webclip (clip grant: \(clipGrant))")
                return clipDir
            }
            let code = errno
            lastDetail = "mkdir \(clipDir): \(String(cString: strerror(code)))"
                + " (errno \(code)); grant WebClips: \(grantDetail)"
            if code != EPERM && code != EACCES { break }
        }
        var st = stat()
        if stat(webClipsDir, &st) == 0 {
            log(String(format: "WebClips stat: uid=%d gid=%d mode=%o flags=0x%x",
                       st.st_uid, st.st_gid, st.st_mode & 0o7777, st.st_flags))
        }
        throw IconThemeError.io(lastDetail)
    }

    private func writeRawFile(_ path: String, data: Data) throws {
        // 60000009 (F-05): this used to open(O_TRUNC) and stream
        // the bytes itself — a mid-write failure (including an
        // EINTR it treated as fatal) left IconState.plist already
        // truncated, and no layout write was ever read back. It
        // now goes through Hotd0g.writeVerified: the hardened
        // descriptor write (all bytes land before any truncate,
        // EINTR retried, fsync), a read-back comparison, and a
        // rollback of the previous bytes on mismatch — the same
        // standard as the rest of the tree. The forced parent
        // grant retry is preserved: a cached ancestor grant can
        // leave the parent directory without its own consumed
        // extension (the WebClips create path above).
        do {
            try Hotd0g.writeVerified(path, data, creating: true)
        } catch {
            let parent = (path as NSString).deletingLastPathComponent
            _ = Hotd0g.grantForced(parent)
            try Hotd0g.writeVerified(path, data, creating: true)
        }
    }

    private func removeWebClipDirectory(
        _ dir: String, log: (String) -> Void
    ) -> (removed: Bool, detail: String) {
        guard fm.fileExists(atPath: dir) else {
            // A prior attempt may have removed this clip before saving the records.
            return (true, "already gone")
        }
        // Deletion must go through hotd0g; plain FileManager is
        // EPERM. The old path granted WebClips (a no-op when a
        // Library token already covered it), listed children
        // (denied listing read as empty), swallowed every errno
        // and reported only "could not remove <id>.webclip".
        // Now: forced shim grants for WebClips and the clip
        // itself, known children unlinked even if listing is
        // denied, immutable flags cleared, retries, and the
        // real errno in the error.
        let result = Hotd0g.removeDirectoryRecursiveDetailed(
            dir, knownChildren: ["icon.png", "Info.plist"])
        if result.removed && !fm.fileExists(atPath: dir) {
            log("webclip delete: \(result.detail)")
            return (true, result.detail)
        }
        log("webclip delete failed (\(result.detail)); renaming aside")
        // Last resort: rename out of the .webclip suffix so
        // SpringBoard stops recognising the clip, then retry
        // deletion under the new name. Restore has already put
        // the original icon back in IconState, so a renamed
        // leftover is inert and must not fail the restore.
        let aside = Hotd0g.renameAsideAndRemove(dir)
        if aside.renamedTo != nil && !fm.fileExists(atPath: dir) {
            log("webclip \(aside.detail)")
            return (true, aside.detail)
        }
        return (false,
                "自定义图标删除失败（\((dir as NSString).lastPathComponent)）：\(result.detail)；\(aside.detail)")
    }

    // MARK: - Friendly App Name Lookup

    static func friendlyName(for bundleID: String) -> String {
        let known: [String: String] = [
            "com.tencent.xin": "WeChat · 微信",
            "com.tencent.mqq": "QQ",
            "com.alipay.iphoneclient": "Alipay · 支付宝",
            "com.ss.iphone.ugc.Aweme": "Douyin · 抖音",
            "com.zhiliaoapp.musically": "TikTok",
            "com.xingin.discover": "Xiaohongshu · 小红书",
            "tv.danmaku.bilianime": "Bilibili · 哔哩哔哩",
            "com.taobao.taobao4iphone": "Taobao · 淘宝",
            "com.360buy.jdmobile": "JD · 京东",
            "com.sina.weibo": "Weibo · 微博",
            "com.netease.cloudmusic": "NetEase Music · 网易云音乐",
            "com.tencent.QQMusic": "QQ Music · QQ音乐",
            "com.autonavi.amap": "Amap · 高德地图",
            "com.baidu.map": "Baidu Maps · 百度地图",
            "ph.telegra.Telegraph": "Telegram",
            "com.atebits.Tweetie2": "X",
            "com.burbn.instagram": "Instagram",
            "com.google.ios.youtube": "YouTube",
            "com.apple.Preferences": "Settings · 设置",
            "com.apple.mobilephone": "Phone · 电话",
            "com.apple.MobileSMS": "Messages · 信息",
            "com.apple.mobilesafari": "Safari",
            "com.apple.mobileslideshow": "Photos · 照片",
            "com.apple.camera": "Camera · 相机",
            "com.apple.Music": "Music · 音乐",
            "com.apple.AppStore": "App Store",
            "com.apple.Passbook": "Wallet · 钱包",
            "com.apple.mobilemail": "Mail · 邮件",
            "com.apple.mobilenotes": "Notes · 备忘录",
            "com.apple.mobilecal": "Calendar · 日历",
            "com.apple.mobiletimer": "Clock · 时钟",
            "com.apple.weather": "Weather · 天气",
            "com.apple.Maps": "Maps · 地图",
            "com.apple.DocumentsApp": "Files · 文件",
            "com.apple.shortcuts": "Shortcuts · 快捷指令",
            "com.apple.calculator": "Calculator · 计算器",
            "com.apple.Health": "Health · 健康",
            "com.apple.facetime": "FaceTime",
        ]
        if let name = known[bundleID] { return name }
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last
    }
}

@MainActor
final class IconThemeModel: ObservableObject {
    @Published var records: [ThemedIconRecord] = []
    @Published var homeApps: [HomeScreenApp] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var offerRespring = false

    var hasLayoutBackup: Bool { IconThemeStore.shared.hasLayoutBackup }
    var backupDate: Date? { IconThemeStore.shared.backupDate }

    init() {
        records = IconThemeStore.shared.loadRecords()
    }

    func refreshApps() async {
        // Deadline (60000017): a stalled scan must not leave the
        // page waiting forever; on timeout the list stays as-is.
        if case .success(let apps) = await WorkDeadline.run(
            stage: L("Loading app icons…"), seconds: 30, {
                (try? IconThemeStore.shared.scanHomeScreenApps()) ?? []
            }) {
            homeApps = apps
        }
        records = IconThemeStore.shared.loadRecords()
    }

    func apply(bundleID: String, title: String, iconPNG: Data, hideOriginal: Bool) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Applying custom icon…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<ThemedIconRecord, Error> = await WorkDeadline.runResult(stage: busyTitle, seconds: 60) {
            do {
                let rec = try IconThemeStore.shared.apply(
                    bundleID: bundleID, title: title, iconPNG: iconPNG,
                    hideOriginal: hideOriginal, log: { collector.add($0) }
                )
                return .success(rec)
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Custom icon applied. Refresh SpringBoard to see it on your Home Screen.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
    }

    func restore(_ record: ThemedIconRecord) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await WorkDeadline.runResult(stage: busyTitle, seconds: 60) {
            do {
                try IconThemeStore.shared.restore(record, log: { collector.add($0) })
                return .success(())
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Original app icon restored. Refresh SpringBoard to apply.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
    }

    func restoreAll() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await WorkDeadline.runResult(stage: busyTitle, seconds: 60) {
            do {
                try IconThemeStore.shared.restoreAll(log: { collector.add($0) })
                return .success(())
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("All custom icons removed and original layout restored. Refresh SpringBoard to apply.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
    }
}
