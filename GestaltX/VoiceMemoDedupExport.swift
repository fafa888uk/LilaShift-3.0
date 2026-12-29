// SPDX-License-Identifier: GPL-3.0-only
//
//  VoiceMemoDedupExport.swift
//  Line I1 / T-10: voice-memo lossless export with hard-link
//  de-duplication and flat naming, merged with the model-cache
//  statistics that used to live on a separate page.
//
//  Follows 3106 v3.2.14 (QuinnTangO/3106, GPL-3.0)
//  Features/CrossMediaFX/RMXVoiceCore.swift: the same recording
//  is reachable through the app container, its AppGroup and the
//  Media recordings directory, often as hard links to one inode.
//  Identity is therefore (st_dev, st_ino), not the path: each
//  physical recording is exported exactly once, under a flat
//  "date + title" name, and copies are verified by size after
//  writing. The export half is LilaShift's own VoiceMemoExport
//  discovery; the statistics half reuses ModelCacheProbe. See
//  Licenses/ThirdPartyNotices.txt.

import Darwin
import Foundation

enum VoiceMemoDedupExport {
    struct FileIdentity: Hashable, Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
    }

    static func identity(of url: URL) -> FileIdentity? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return FileIdentity(device: UInt64(st.st_dev), inode: UInt64(st.st_ino))
    }

    /// Recordings with duplicate physical files removed: the
    /// first path (in the caller's order) wins for each inode.
    static func deduplicated(_ recordings: [VoiceMemoExport.Recording])
        -> (unique: [VoiceMemoExport.Recording], duplicates: Int) {
        var seen = Set<FileIdentity>()
        var unique: [VoiceMemoExport.Recording] = []
        var duplicates = 0
        for recording in recordings {
            if let identity = identity(of: recording.fileURL) {
                if seen.contains(identity) {
                    duplicates += 1
                    continue
                }
                seen.insert(identity)
            }
            unique.append(recording)
        }
        return (unique, duplicates)
    }

    /// Flat export name: "2026-12-29 1430 Title.m4a". The title
    /// is sanitised through VoiceMemoExport's own rules; a
    /// collision inside the destination gets a " (2)" suffix —
    /// an existing export is never overwritten.
    static func flatFileName(for recording: VoiceMemoExport.Recording,
                             in directory: URL) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let stamp = formatter.string(from: recording.createdAt)
        let ext = recording.fileURL.pathExtension.isEmpty
            ? "m4a" : recording.fileURL.pathExtension
        let title = VoiceMemoExport.sanitizeFileName(recording.displayTitle)
        var candidate = "\(stamp) \(title).\(ext)"
        var counter = 2
        while FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(candidate).path) {
            candidate = "\(stamp) \(title) (\(counter)).\(ext)"
            counter += 1
        }
        return candidate
    }

    struct ExportOutcome: Equatable, Sendable {
        let exported: Int
        let duplicatesSkipped: Int
        let bytesCopied: Int64
        let directory: URL
    }

    /// Exports the de-duplicated set into a fresh folder inside
    /// the app's Documents, verifying each copy's size against
    /// the source before counting it.
    static func exportAll(recordings: [VoiceMemoExport.Recording]) throws -> ExportOutcome {
        let (unique, duplicates) = deduplicated(recordings)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let directory = FunToolsPaths.documents
            .appendingPathComponent("VoiceMemoExport-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var exported = 0
        var bytes: Int64 = 0
        for recording in unique {
            let name = flatFileName(for: recording, in: directory)
            let destination = directory.appendingPathComponent(name)
            try FileManager.default.copyItem(at: recording.fileURL, to: destination)
            let size = Int64((try? destination.resourceValues(
                forKeys: [.fileSizeKey]).fileSize) ?? -1)
            guard size == recording.fileSizeBytes else {
                try? FileManager.default.removeItem(at: destination)
                throw NSError(domain: "LilaShift.VoiceMemoExport", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: L("A copied recording failed size verification and was removed; the export stopped."),
                ])
            }
            exported += 1
            bytes += size
        }
        return ExportOutcome(exported: exported, duplicatesSkipped: duplicates,
                             bytesCopied: bytes, directory: directory)
    }
}
