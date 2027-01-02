// SPDX-License-Identifier: GPL-3.0-only
//
//  RingtoneLibraryMapping.swift
//  Line I1 / T-01: Ringtones.plist field mapping for imported tones.
//
//  Mechanism reference: 3106 v3.2.14 (QuinnTangO/3106, GPL-3.0),
//  Features/RingtoneFX/RMXRingtoneService.swift — writing the tone
//  file alone does not make Settings list it; the media library
//  keeps an index at
//  /private/var/mobile/Media/iTunes_Control/iTunes/Ringtones.plist
//  whose root `Ringtones` dictionary maps each tone file name to
//  {GUID, Name, Total Time}. This file reimplements that mapping
//  against LilaShift's own hotd0g channel; no upstream code is
//  copied verbatim. See Licenses/ThirdPartyNotices.txt.
//
//  Write discipline (three-piece set, same as the tone import):
//  the current plist is backed up into the local backups folder
//  before any change, the merged plist is written as binary plist
//  preserving the root dictionary and every unrelated entry, and
//  the result is verified by reading it back and comparing the
//  entry that was just written. Removing a tone removes its
//  mapping entry the same way. A mapping failure never deletes
//  the tone file; it is reported so the UI can say the tone was
//  imported but is not indexed yet.

import Foundation

enum RingtoneLibraryMapping {
    static let plistPath =
        "/private/var/mobile/Media/iTunes_Control/iTunes/Ringtones.plist"

    struct Entry: Equatable, Sendable {
        let fileName: String
        let guid: String
        let name: String
        let totalTime: Double
    }

    /// Builds one mapping entry. The GUID is derived from the
    /// file name so re-importing the same tone updates its entry
    /// in place instead of accumulating duplicates.
    static func makeEntry(fileName: String, displayName: String,
                          durationSeconds: Double) -> Entry {
        let digest = BackupEngine.sha256Hex(of: Data(fileName.utf8))
        let hex = String(digest.prefix(32)).uppercased()
        let guidPart1 = String(hex.prefix(8))
        let guidPart2 = String(hex.dropFirst(8).prefix(4))
        let guidPart3 = String(hex.dropFirst(12).prefix(4))
        let guidPart4 = String(hex.dropFirst(16).prefix(4))
        let guidPart5 = String(hex.dropFirst(20).prefix(12))
        let guidParts: [String] = [guidPart1, guidPart2, guidPart3,
                                   guidPart4, guidPart5]
        let guid = guidParts.joined(separator: "-")
        return Entry(fileName: fileName, guid: guid, name: displayName,
                     totalTime: max(0, min(durationSeconds, 30)))
    }

    /// Pure merge: returns a new root dictionary with `entry`
    /// upserted under the `Ringtones` dictionary. Every other
    /// root key and every other tone entry is preserved verbatim.
    static func mergedPlist(root: [String: Any], entry: Entry) -> [String: Any] {
        var out = root
        var tones = (root["Ringtones"] as? [String: Any]) ?? [:]
        tones[entry.fileName] = [
            "GUID": entry.guid,
            "Name": entry.name,
            "Total Time": entry.totalTime,
        ]
        out["Ringtones"] = tones
        return out
    }

    /// Pure removal: returns a new root dictionary without the
    /// entry for `fileName`; the root dictionary itself is kept
    /// even when it becomes empty.
    static func removingFromPlist(root: [String: Any], fileName: String) -> [String: Any] {
        var out = root
        var tones = (root["Ringtones"] as? [String: Any]) ?? [:]
        tones.removeValue(forKey: fileName)
        out["Ringtones"] = tones
        return out
    }

    static func readRoot() -> [String: Any] {
        guard let data = (try? Hotd0g.readOptional(plistPath)) ?? nil,
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dict = object as? [String: Any] else { return [:] }
        return dict
    }

    /// Missing and unreadable are different states for a
    /// writer: merging into an empty reading of a plist that
    /// exists but cannot be parsed would erase every other
    /// tone's entry. Writers consult this before touching
    /// anything; read-only callers keep using readRoot().
    enum RootState {
        case missing
        case unreadable
        case loaded([String: Any])
    }

    static func readRootState() -> RootState {
        guard Hotd0g.fileExists(plistPath) else { return .missing }
        guard let data = (try? Hotd0g.readOptional(plistPath)) ?? nil,
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dict = object as? [String: Any] else { return .unreadable }
        return .loaded(dict)
    }

    /// Backs the current plist up under a timestamped name so
    /// successive imports keep successive restore points
    /// instead of overwriting one fixed file. Returns false
    /// when a plist exists but the backup could not be
    /// written — callers must stop rather than modify the
    /// index with no way back.
    @discardableResult
    private static func backupCurrentPlist() -> Bool {
        guard let data = (try? Hotd0g.readOptional(plistPath)) ?? nil else {
            return !Hotd0g.fileExists(plistPath)
        }
        do {
            try FunToolsPaths.ensure(FunToolsPaths.backups)
            let stamp = Int(Date().timeIntervalSince1970)
            try data.write(to: FunToolsPaths.backups.appendingPathComponent(
                "Ringtones-\(stamp).plist.bak"), options: .atomic)
            return true
        } catch { return false }
    }

    /// The newest timestamped backup, for the restore entry
    /// point; nil when none exists.
    static func latestBackupURL() -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: FunToolsPaths.backups.path)) ?? []
        return names.filter { $0.hasPrefix("Ringtones-") && $0.hasSuffix(".plist.bak") }
            .sorted().last
            .map { FunToolsPaths.backups.appendingPathComponent($0) }
    }

    /// Writes a chosen backup back over the live plist and
    /// verifies by read-back.
    @discardableResult
    static func restoreLatestBackup() -> Bool {
        guard let url = latestBackupURL(),
              let data = try? Data(contentsOf: url) else { return false }
        do {
            try Hotd0g.write(plistPath, data)
        } catch { return false }
        guard let back = (try? Hotd0g.readOptional(plistPath)) ?? nil else { return false }
        return back == data
    }

    private static func writeAndVerify(root: [String: Any],
                                       check: ([String: Any]) -> Bool) -> Bool {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: root, format: .binary, options: 0) else { return false }
        do {
            if Hotd0g.fileExists(plistPath) {
                try Hotd0g.write(plistPath, data)
            } else {
                try Hotd0g.writeCreating(plistPath, data)
            }
        } catch { return false }
        return check(readRoot())
    }

    /// Registers an imported tone in the index. Returns true when
    /// the read-back entry matches what was written.
    @discardableResult
    static func register(fileName: String, displayName: String,
                         durationSeconds: Double) -> Bool {
        Hotd0g.consumeSavedTokens()
        let entry = makeEntry(fileName: fileName, displayName: displayName,
                              durationSeconds: durationSeconds)
        let root: [String: Any]
        switch readRootState() {
        case .unreadable: return false
        case .missing: root = [:]
        case .loaded(let loaded): root = loaded
        }
        guard backupCurrentPlist() else { return false }
        let merged = mergedPlist(root: root, entry: entry)
        return writeAndVerify(root: merged) { root in
            guard let tones = root["Ringtones"] as? [String: Any],
                  let stored = tones[fileName] as? [String: Any] else { return false }
            return (stored["GUID"] as? String) == entry.guid
                && (stored["Name"] as? String) == entry.name
                && ((stored["Total Time"] as? NSNumber)?.doubleValue
                    ?? (stored["Total Time"] as? Double)) == entry.totalTime
        }
    }

    /// Removes a deleted tone from the index, verified by read-back.
    @discardableResult
    static func unregister(fileName: String) -> Bool {
        Hotd0g.consumeSavedTokens()
        let root: [String: Any]
        switch readRootState() {
        case .unreadable: return false
        case .missing: return true
        case .loaded(let loaded): root = loaded
        }
        guard backupCurrentPlist() else { return false }
        let pruned = removingFromPlist(root: root, fileName: fileName)
        return writeAndVerify(root: pruned) { root in
            ((root["Ringtones"] as? [String: Any]) ?? [:])[fileName] == nil
        }
    }

    /// Whether the index currently lists this tone file.
    static func isIndexed(fileName: String) -> Bool {
        ((readRoot()["Ringtones"] as? [String: Any]) ?? [:])[fileName] != nil
    }
}
