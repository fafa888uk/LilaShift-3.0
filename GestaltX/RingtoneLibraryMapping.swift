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

    private static func backupCurrentPlist() {
        guard let data = (try? Hotd0g.readOptional(plistPath)) ?? nil else { return }
        try? FunToolsPaths.ensure(FunToolsPaths.backups)
        try? data.write(to: FunToolsPaths.backups.appendingPathComponent(
            "Ringtones.plist.bak"), options: .atomic)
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
        backupCurrentPlist()
        let merged = mergedPlist(root: readRoot(), entry: entry)
        return writeAndVerify(root: merged) { root in
            guard let tones = root["Ringtones"] as? [String: Any],
                  let stored = tones[fileName] as? [String: Any] else { return false }
            return (stored["GUID"] as? String) == entry.guid
                && (stored["Name"] as? String) == entry.name
        }
    }

    /// Removes a deleted tone from the index, verified by read-back.
    @discardableResult
    static func unregister(fileName: String) -> Bool {
        Hotd0g.consumeSavedTokens()
        backupCurrentPlist()
        let pruned = removingFromPlist(root: readRoot(), fileName: fileName)
        return writeAndVerify(root: pruned) { root in
            ((root["Ringtones"] as? [String: Any]) ?? [:])[fileName] == nil
        }
    }

    /// Whether the index currently lists this tone file.
    static func isIndexed(fileName: String) -> Bool {
        ((readRoot()["Ringtones"] as? [String: Any]) ?? [:])[fileName] != nil
    }
}
