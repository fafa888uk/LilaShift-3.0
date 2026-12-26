// SPDX-License-Identifier: GPL-3.0-only
//
//  CallToneStore.swift
//  Silence the iOS call-recording disclosure tones by replacing
//  them with self-generated silence of the same duration, through
//  the existing token channel. File names/paths cross-checked
//  2026-12-19 against AirBeep (LinkPass888) and Facet (huami),
//  both GPL-3.0; no upstream audio assets or code are used.
//  Originals are backed up before the first write and restored
//  byte-for-byte; the immutable lock is opt-in, default off
//  (unlock before uninstalling, or the tones stay locked).

import AVFAudio
import Foundation

enum CallToneError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
    static func zh(_ chinese: String, _ english: String) -> CallToneError {
        .message(LilaCopy.localized(chinese, english))
    }
}

struct CallToneStatus: Sendable {
    var present: [String] = []
    /// Names whose path exists but is a DIRECTORY, not a tone file
    /// (iOS 27 repair, cross-checked against the 0.2.3 fix for this
    /// exact failure): such a path must be treated as absent —
    /// reading it throws EISDIR and used to fail the whole status /
    /// silence / restore flow even though the other tones were fine.
    var blockedByDirectory: [String] = []
    var silenced = false
    var locked = false
    var hasBackup = false
}

enum CallToneStore {
    static let directory = "/private/var/mobile/Library/CallServices/Greetings/default"
    static let fileNames = ["StartDisclosureWithTone.m4a",
                            "StartDisclosure.caf",
                            "StopDisclosure.caf"]

    static var backupDirectoryForCustom: URL { backupDirectory }

    private static var backupDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CallToneBackups", isDirectory: true)
    }

    private static func grant() throws {
        Hotd0g.consumeSavedTokens()
        do { try Hotd0g.grant("/private/var/mobile/Library") } catch {
            if !Hotd0g.hasTokenCoverage(for: directory) && !Hotd0g.isUnsandboxed {
                throw error
            }
        }
    }

    static func existingFilesForCustom() throws -> [(name: String, path: String, data: Data)] {
        try existing()
    }

    static func backupOriginalsForCustom(
        files: [(name: String, path: String, data: Data)]) throws {
        try FileManager.default.createDirectory(
            at: backupDirectory, withIntermediateDirectories: true)
        for file in files {
            let backup = backupDirectory.appendingPathComponent(file.name)
            if !FileManager.default.fileExists(atPath: backup.path) {
                try file.data.write(to: backup, options: .atomic)
            }
        }
    }

    /// True when `error` is the EISDIR failure produced by reading
    /// a path that is a directory (POSIX errno 21, or a message
    /// spelling it out). Pure string/errno check, unit-testable.
    static func isDirectoryError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(EISDIR) { return true }
        let text = error.localizedDescription
        return text.contains("Is a directory") || text.contains("errno 21")
    }

    /// Reads one tone file, mapping the directory-impostor case to
    /// nil (absent) instead of throwing, so one bad path cannot
    /// fail operations on the remaining tones.
    private static func readTone(at path: String) throws -> Data? {
        do {
            return try Hotd0g.readOptional(path)
        } catch {
            if isDirectoryError(error) { return nil }
            throw error
        }
    }

    private static func scan() throws
        -> (files: [(name: String, path: String, data: Data)], directories: [String]) {
        try grant()
        var found: [(String, String, Data)] = []
        var directories: [String] = []
        for name in fileNames {
            let path = directory + "/" + name
            do {
                if let data = try Hotd0g.readOptional(path), !data.isEmpty {
                    found.append((name, path, data))
                }
            } catch {
                if isDirectoryError(error) {
                    directories.append(name)
                } else {
                    throw error
                }
            }
        }
        return (found, directories)
    }

    private static func existing() throws -> [(name: String, path: String, data: Data)] {
        try scan().files
    }

    static func status() throws -> CallToneStatus {
        let scanned = try scan()
        let files = scanned.files
        var status = CallToneStatus()
        status.present = files.map(\.name)
        status.blockedByDirectory = scanned.directories
        // Locked means EVERY present file is locked (60000009,
        // F-16): "any file locked" reported a partial lockAfter
        // failure as fully locked.
        status.locked = !files.isEmpty && files.allSatisfy { Hotd0g.isLocked($0.path) == true }
        status.hasBackup = fileNames.contains {
            FileManager.default.fileExists(
                atPath: backupDirectory.appendingPathComponent($0).path)
        }
        // Silenced = a backup exists and current bytes differ from it.
        status.silenced = status.hasBackup && files.contains { file in
            let backup = backupDirectory.appendingPathComponent(file.name)
            guard let original = try? Data(contentsOf: backup) else { return false }
            return original != file.data
        }
        return status
    }

    /// Same-duration silence in the original container/format,
    /// generated locally with AVAudioFile (no bundled assets).
    static func silence(matching original: Data, fileName: String) throws -> Data {
        let suffix = (fileName as NSString).pathExtension.lowercased()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CallTone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sourceURL = folder.appendingPathComponent("source").appendingPathExtension(suffix)
        let outputURL = folder.appendingPathComponent("output").appendingPathExtension(suffix)
        try original.write(to: sourceURL)
        let source = try AVAudioFile(forReading: sourceURL)
        let frames = source.length
        guard frames > 0 else {
            throw CallToneError.zh("提示音文件为空，未写入。", "Tone file is empty; nothing written.")
        }
        try autoreleasepool {
            let writer = try AVAudioFile(forWriting: outputURL,
                                         settings: source.fileFormat.settings,
                                         commonFormat: .pcmFormatFloat32,
                                         interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat,
                                                frameCapacity: 8192) else {
                throw CallToneError.zh("无法生成静音文件。", "Could not generate the silent file.")
            }
            var remaining = frames
            while remaining > 0 {
                let count = AVAudioFrameCount(min(AVAudioFramePosition(8192), remaining))
                buffer.frameLength = count
                if let channels = buffer.floatChannelData {
                    for channel in 0..<Int(buffer.format.channelCount) {
                        memset(channels[channel], 0, Int(count) * MemoryLayout<Float>.size)
                    }
                }
                try writer.write(from: buffer)
                remaining -= AVAudioFramePosition(count)
            }
        }
        let result = try Data(contentsOf: outputURL)
        guard !result.isEmpty else {
            throw CallToneError.zh("静音文件生成失败，未写入。", "Silent file generation failed; nothing written.")
        }
        return result
    }

    static func setSilenced(_ silenced: Bool, lockAfter: Bool = false) throws -> CallToneStatus {
        let scanned = try scan()
        let files = scanned.files
        guard !files.isEmpty else {
            if !scanned.directories.isEmpty {
                throw CallToneError.zh(
                    "提示音路径被同名文件夹占用（\(scanned.directories.joined(separator: "、"))），无法当作文件处理；其余提示音也不存在，未写入。",
                    "Tone path(s) replaced by a directory (\(scanned.directories.joined(separator: ", "))) cannot be treated as files, and no other tones exist; nothing written.")
            }
            throw CallToneError.zh(
                "没找到通话录音提示音文件。需要 令牌通道，且系统版本包含该文件。",
                "No call-recording tone files found. This needs the token channel and an OS build that ships them.")
        }
        if silenced {
            clearCustomMarker()
            // Back up originals once, before the first write.
            try FileManager.default.createDirectory(
                at: backupDirectory, withIntermediateDirectories: true)
            for file in files {
                let backup = backupDirectory.appendingPathComponent(file.name)
                if !FileManager.default.fileExists(atPath: backup.path) {
                    try file.data.write(to: backup, options: .atomic)
                }
            }
            var written: [(path: String, original: Data)] = []
            do {
                for file in files {
                    try? Hotd0g.setLocked(file.path, false)
                    let silent = try silence(matching: file.data, fileName: file.name)
                    try Hotd0g.write(file.path, silent)
                    // Register for rollback BEFORE the read-back
                    // check (60000009, F-04): the file is already
                    // replaced at this point, so a mismatch must
                    // roll IT back too. It used to be appended only
                    // after verification passed, so the failing
                    // file kept the new bytes while the message
                    // claimed "rolled back".
                    written.append((file.path, file.data))
                    guard try Hotd0g.readOptional(file.path) == silent else {
                        throw CallToneError.zh("写入后回读不一致，已回滚。",
                                               "Read-back mismatch; rolled back.")
                    }
                }
            } catch {
                for entry in written { try? Hotd0g.write(entry.path, entry.original) }
                throw error
            }
            if lockAfter {
                for file in files { try? Hotd0g.setLocked(file.path, true) }
            }
        } else {
            try restore(files: files)
        }
        return try status()
    }

    static func restore() throws -> CallToneStatus {
        let files = try existing()
        guard !files.isEmpty else {
            throw CallToneError.zh("没找到通话录音提示音文件。",
                                   "No call-recording tone files found.")
        }
        try restore(files: files)
        return try status()
    }

    private static func restore(files: [(name: String, path: String, data: Data)]) throws {
        clearCustomMarker()
        var restored = 0
        var skipped: [String] = []
        for file in files {
            let backup = backupDirectory.appendingPathComponent(file.name)
            guard let original = try? Data(contentsOf: backup) else {
                // 60000009 (F-16): a file with no backup used to be
                // skipped silently while the caller reported a
                // successful restore — the file stayed replaced
                // with no way back and no mention anywhere.
                skipped.append(file.name)
                continue
            }
            try? Hotd0g.setLocked(file.path, false)
            try Hotd0g.write(file.path, original)
            guard try Hotd0g.readOptional(file.path) == original else {
                throw CallToneError.zh("还原后回读不一致。", "Restore read-back mismatch.")
            }
            restored += 1
        }
        guard restored > 0 else {
            throw CallToneError.zh("没有原始提示音备份。", "No original tone backup exists.")
        }
        if !skipped.isEmpty {
            throw CallToneError.zh(
                "已还原 \(restored) 个文件；以下文件没有备份、仍保持替换状态：\(skipped.joined(separator: "、"))。",
                "Restored \(restored) file(s); these have no backup and remain replaced: \(skipped.joined(separator: ", ")).")
        }
    }
}
