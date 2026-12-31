// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SQLite3
import ZIPFoundation

/// Lossless Voice Memos & call-recording audio export (A16).
///
/// Mechanism follows Erosion-CN's `VoiceMemosAIView` (Kianuni,
/// GPL-3.0), reimplemented for LilaShift's access helper: the Voice
/// Memos app container (`com.apple.VoiceMemos`, via the LaunchServices
/// cache) and its AppGroup (`group.com.apple.VoiceMemos.shared`) are
/// discovered read-only, `CloudRecordings.db` is parsed through an
/// APFS clonefile snapshot (the live database is never locked), and
/// the `.m4a` / `.qta` / `.wav` / `.caf` audio files are listed with
/// their custom titles and durations. Export copies the original
/// audio bytes unchanged (single file share, or a batch `.zip`);
/// nothing is ever written into the Voice Memos container.
///
/// Privacy boundary: this reads the user's OWN voice memos — the
/// recordings they made themselves. It does not read other people's
/// data, and it never modifies or deletes a recording.
enum VoiceMemoExport {
    struct Recording: Identifiable, Equatable, Codable {
        let id: String
        let fileURL: URL
        let displayTitle: String
        let originalFileName: String
        let durationSeconds: Double?
        let createdAt: Date
        let fileSizeBytes: Int64
    }

    struct RecordingMeta: Equatable {
        let title: String
        let duration: Double?
    }

    static let voiceMemosBundleID = "com.apple.VoiceMemos"
    static let voiceMemosGroupID = "group.com.apple.VoiceMemos.shared"
    static let mediaRecordingsPath = "/private/var/mobile/Media/Recordings"
    static let audioExtensions: Set<String> = ["m4a", "qta", "wav", "caf"]

    /// Candidate roots for recordings: the Voice Memos app container,
    /// its AppGroup, and the directly readable Media recordings
    /// directory (never granted through worse_query when it is not a
    /// container). Empty on the simulator, where no container exists.
    /// The container is resolved with the three-level discovery
    /// (cache, inventory, scan), not the cache-only lookup — a
    /// cache miss here used to hide every recording on devices
    /// where nothing had resolved the container before.
    static func discoverRoots() -> [URL] {
        var roots: [URL] = []
        #if os(iOS) && !targetEnvironment(simulator)
        if let container = GXCustomizationAccess.resolveDataContainer(for: voiceMemosBundleID),
           !container.isEmpty {
            let url = URL(fileURLWithPath: container, isDirectory: true)
            roots.append(url)
        }
        for group in AppGroupDiscovery.groups(for: voiceMemosBundleID) {
            roots.append(group.url)
        }
        #endif
        let media = URL(fileURLWithPath: mediaRecordingsPath, isDirectory: true)
        if FileManager.default.isReadableFile(atPath: media.path) {
            roots.append(media)
        }
        return roots
    }

    /// Lists recordings under the given roots. Pure over the file
    /// system (no container discovery), so tests can pass temp dirs.
    static func recordings(in roots: [URL]) -> [Recording] {
        let fm = FileManager.default
        var metadataByFileName: [String: RecordingMeta] = [:]
        var audioFiles: [URL] = []
        var seenCanonicalPaths = Set<String>()
        for root in roots {
            for dir in candidateDirectories(under: root) {
                guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
                for name in names {
                    let fullURL = dir.appendingPathComponent(name)
                    let lower = name.lowercased()
                    if lower.hasSuffix(".db") && (lower.contains("recording") || lower.contains("voicememo")) {
                        for (key, value) in parseCloudRecordingsDB(at: fullURL.path) where metadataByFileName[key] == nil {
                            metadataByFileName[key] = value
                        }
                    } else if audioExtensions.contains(fullURL.pathExtension.lowercased()) {
                        let canonical = fullURL.standardizedFileURL.path
                        if seenCanonicalPaths.insert(canonical).inserted {
                            audioFiles.append(fullURL)
                        }
                    }
                }
            }
        }
        var items: [Recording] = []
        for url in audioFiles {
            var st = stat()
            guard stat(url.path, &st) == 0, st.st_size > 0 else { continue }
            let fileName = url.lastPathComponent
            let baseName = url.deletingPathExtension().lastPathComponent
            let meta = metadataByFileName[fileName] ?? metadataByFileName[baseName]
            let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            let title = (meta?.title.isEmpty == false) ? meta!.title : baseName
            items.append(Recording(id: url.path, fileURL: url, displayTitle: title,
                                   originalFileName: fileName, durationSeconds: meta?.duration,
                                   createdAt: mtime, fileSizeBytes: Int64(st.st_size)))
        }
        items.sort { $0.createdAt > $1.createdAt }
        return items
    }

    /// Subdirectories a Voice Memos container keeps recordings in.
    static func candidateDirectories(under root: URL) -> [URL] {
        [root,
         root.appendingPathComponent("Recordings"),
         root.appendingPathComponent("Documents"),
         root.appendingPathComponent("Documents/Recordings"),
         root.appendingPathComponent("Library/Application Support/com.apple.voicememos/Recordings")]
    }

    /// Parses a `CloudRecordings.db` through an APFS clonefile
    /// snapshot (read-only). Returns filename/stem → title + duration.
    /// Returns an empty map when the database or its recording table
    /// is absent — never throws for a missing database.
    static func parseCloudRecordingsDB(at dbPath: String) -> [String: RecordingMeta] {
        guard let map = try? SQLiteSnapshotHelper.withClonedDatabase(at: dbPath, body: { db -> [String: RecordingMeta] in
            let tables = SQLiteSnapshotHelper.allTables(in: db)
            guard let targetTable = tables.first(where: { $0.uppercased().contains("CLOUDRECORDING") || $0.uppercased() == "ZRECORDING" }) else {
                return [:]
            }
            let cols = SQLiteSnapshotHelper.columnNames(in: targetTable, db: db)
            let pathCol = cols.contains("ZPATH") ? "ZPATH" : (cols.contains("ZFILENAME") ? "ZFILENAME" : nil)
            guard let validPathCol = pathCol else { return [:] }
            let sortLabelExpr = cols.contains("ZCUSTOMLABELFORSORTING") ? "ZCUSTOMLABELFORSORTING" : "''"
            let customLabelExpr = cols.contains("ZCUSTOMLABEL") ? "ZCUSTOMLABEL" : "''"
            let durCol = cols.contains("ZDURATION") ? "ZDURATION" : "NULL"
            let sql = "SELECT \(validPathCol), \(sortLabelExpr), \(customLabelExpr), \(durCol) FROM \"\(targetTable)\" WHERE \(validPathCol) IS NOT NULL;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  let validStmt = stmt else {
                return [:]
            }
            defer { sqlite3_finalize(validStmt) }
            var out: [String: RecordingMeta] = [:]
            while sqlite3_step(validStmt) == SQLITE_ROW {
                guard let rawPath = SQLiteSnapshotHelper.stringCol(validStmt, 0), !rawPath.isEmpty else { continue }
                let sortLabel = SQLiteSnapshotHelper.stringCol(validStmt, 1) ?? ""
                let customLabel = SQLiteSnapshotHelper.stringCol(validStmt, 2) ?? ""
                let label = normalizeRecordingLabel(sortingLabel: sortLabel, customLabel: customLabel)
                let duration = SQLiteSnapshotHelper.doubleCol(validStmt, 3)
                let lastComp = (rawPath as NSString).lastPathComponent
                let stem = (lastComp as NSString).deletingPathExtension
                let meta = RecordingMeta(title: label, duration: duration)
                out[lastComp] = meta
                out[stem] = meta
            }
            return out
        }) else {
            return [:]
        }
        return map
    }

    /// Picks the display label: a custom label wins over the
    /// timestamp-style sorting label; a bare timestamp becomes
    /// "Recording <date>".
    static func normalizeRecordingLabel(sortingLabel: String, customLabel: String) -> String {
        let candidates = [sortingLabel, customLabel]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for candidate in candidates {
            if iso.date(from: candidate) == nil && isoFrac.date(from: candidate) == nil {
                return candidate
            }
        }
        if let first = candidates.first,
           let parsed = iso.date(from: first) ?? isoFrac.date(from: first) {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm"
            return "Recording \(df.string(from: parsed))"
        }
        return candidates.first ?? ""
    }

    /// Replaces filename-unsafe characters. Never returns empty.
    static func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Recording" : cleaned
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    /// The container root a recording file lives under: its parent
    /// directory, minus the known candidate-directory suffix when the
    /// file sits in one of the subdirectories `candidateDirectories`
    /// enumerates. Pure over the path, so tests can pin it.
    static func containerRoot(for fileURL: URL) -> URL {
        let parent = fileURL.deletingLastPathComponent()
        // Longest suffix first, so "Documents/Recordings" wins over
        // its own "Recordings" tail.
        let suffixes = ["Library/Application Support/com.apple.voicememos/Recordings",
                        "Documents/Recordings", "Recordings", "Documents"]
        for suffix in suffixes where parent.path.hasSuffix("/" + suffix) {
            return URL(fileURLWithPath: String(parent.path.dropLast(suffix.count + 1)), isDirectory: true)
        }
        return parent
    }

    /// Copies one recording into the staging directory while holding
    /// the device-access lease for its container root: the recording
    /// lives in another app's container, whose resolution lease was
    /// released before the path returned, so the bare-path copy the
    /// export used before ran with no sandbox extension held. A
    /// recording whose lease cannot be taken is skipped, like a copy
    /// failure. Off-device (simulator, tests) there is no lease
    /// mechanism and the source is a plain directory, so the copy
    /// runs directly.
    private static func copyUnderLease(_ rec: Recording, to destination: URL) -> Bool {
        let fm = FileManager.default
        #if os(iOS) && !targetEnvironment(simulator)
        var copied = false
        guard GXCustomizationAccess.withLease(for: containerRoot(for: rec.fileURL).path,
                                              { copied = (try? fm.copyItem(at: rec.fileURL, to: destination)) != nil }) else {
            return false
        }
        return copied
        #else
        return (try? fm.copyItem(at: rec.fileURL, to: destination)) != nil
        #endif
    }

    // MARK: - Structured batch export (LS-AUDIT-0002 / LS-AUDIT-0003)

    /// Why one requested recording did not reach the delivered
    /// archive. Every item that is not delivered appears in
    /// `ExportResult.failedItems` with one of these reasons — a
    /// partial export is never reported as plain success.
    struct ItemFailure: Equatable {
        enum Reason: String, Equatable {
            case sourceMissing
            case zeroByteFile
            case duplicateSelection
            case copyFailed
            case archiveWriteFailed
            case verificationFailed
            case workspaceUnavailable
        }
        let recordingID: String
        let title: String
        let reason: Reason
    }

    enum CompletionState: String, Equatable {
        case complete
        case partial
        case failed
        case cancelled
    }

    /// The full outcome of one export task. Counting contract:
    /// `requestedCount` is the raw input size; `selectedCount` is
    /// the unique recordings in it; every selected recording ends
    /// in exactly one terminal bucket, so
    /// `selectedCount == verifiedCount + failedCount + skippedCount + cancelledCount`
    /// always holds. `foundCount` and `copiedCount` are process
    /// counters (sources seen / copies made) and are not part of
    /// that partition: a cancelled task may have copied files that
    /// were then discarded with the task. `archiveURL` is non-nil
    /// only when a complete, read-back-verified archive exists.
    struct ExportResult: Equatable {
        let taskID: UUID
        let requestedCount: Int
        let selectedCount: Int
        let foundCount: Int
        let copiedCount: Int
        let verifiedCount: Int
        let failedCount: Int
        let skippedCount: Int
        let cancelledCount: Int
        let failedItems: [ItemFailure]
        let failureReasons: [String]
        let archiveURL: URL?
        let completionState: CompletionState
        let cleanupError: String?
    }

    /// Root directory name holding one subdirectory per export task.
    static let exportTasksRootName = "VoiceMemoExportTasks"
    /// Archive member base names are truncated to this length so a
    /// very long title can never make the copy fail and silently
    /// drop the recording (VM-009).
    static let maxArchiveBaseNameLength = 180

    /// The isolated workspace of one export task: its own staging,
    /// verification and archive paths, named by the task's UUID —
    /// never by a wall-clock timestamp, so two exports in the same
    /// second (or running concurrently) cannot collide (VM-010…012).
    static func taskDirectory(for taskID: UUID, root: URL = FileManager.default.temporaryDirectory) -> URL {
        root.appendingPathComponent(exportTasksRootName, isDirectory: true)
            .appendingPathComponent(taskID.uuidString, isDirectory: true)
    }

    /// Removes one task's workspace. Idempotent: a task that is
    /// already gone is not an error. Returns a traceable error
    /// description when the removal itself fails, nil on success.
    /// Only ever removes that task's own directory.
    @discardableResult
    static func cleanupTask(_ taskID: UUID, root: URL = FileManager.default.temporaryDirectory) -> String? {
        let dir = taskDirectory(for: taskID, root: root)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return nil }
        do {
            try fm.removeItem(at: dir)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Exports the recordings as one verified ZIP, in a workspace
    /// owned by `taskID`. Never throws: every failure is folded
    /// into the returned `ExportResult`. When the result has no
    /// archive (failed / cancelled) the task workspace is removed
    /// before returning, so a failed export leaves nothing behind;
    /// when it has an archive the caller owns the workspace and
    /// must release it with `cleanupTask` after staging the share.
    static func exportRecordings(_ recordings: [Recording],
                                 taskID: UUID = UUID(),
                                 taskRoot: URL = FileManager.default.temporaryDirectory,
                                 isCancelled: @escaping () -> Bool = { Task.isCancelled }) -> ExportResult {
        let fm = FileManager.default

        // Deduplicate the selection: a recording asked for twice is
        // archived once and the extra request is reported as
        // skipped, never silently duplicated (VM-022).
        var seenIDs = Set<String>()
        var unique: [Recording] = []
        var failures: [ItemFailure] = []
        var skippedCount = 0
        for rec in recordings {
            if seenIDs.insert(rec.id).inserted {
                unique.append(rec)
            } else {
                skippedCount += 1
                failures.append(ItemFailure(recordingID: rec.id, title: rec.displayTitle, reason: .duplicateSelection))
            }
        }

        let taskDir = taskDirectory(for: taskID, root: taskRoot)
        let stagingDir = taskDir.appendingPathComponent("staging", isDirectory: true)
        let verifyDir = taskDir.appendingPathComponent("verify", isDirectory: true)

        // Builds the terminal result. Buckets must partition the
        // selection; `verified` is only ever the count of members
        // of the delivered, verified archive.
        func makeResult(state: CompletionState, found: Int, copied: Int, verified: Int,
                        failed: Int, cancelled: Int, archive: URL?, cleanupError: String?) -> ExportResult {
            ExportResult(taskID: taskID,
                         requestedCount: recordings.count,
                         selectedCount: unique.count,
                         foundCount: found,
                         copiedCount: copied,
                         verifiedCount: verified,
                         failedCount: failed,
                         skippedCount: skippedCount,
                         cancelledCount: cancelled,
                         failedItems: failures,
                         failureReasons: failureSummaries(for: failures),
                         archiveURL: archive,
                         completionState: state,
                         cleanupError: cleanupError)
        }
        // Terminal path with no deliverable archive: the workspace
        // is removed here so failed and cancelled tasks never leak
        // staging directories (VM-013 / VM-017).
        func finishWithoutArchive(state: CompletionState, found: Int, copied: Int,
                                  failed: Int, cancelled: Int) -> ExportResult {
            let cleanupError = cleanupTask(taskID, root: taskRoot)
            return makeResult(state: state, found: found, copied: copied, verified: 0,
                              failed: failed, cancelled: cancelled, archive: nil,
                              cleanupError: cleanupError)
        }

        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: verifyDir, withIntermediateDirectories: true)
        } catch {
            for rec in unique {
                failures.append(ItemFailure(recordingID: rec.id, title: rec.displayTitle, reason: .workspaceUnavailable))
            }
            return finishWithoutArchive(state: .failed, found: 0, copied: 0,
                                        failed: unique.count, cancelled: 0)
        }

        var foundCount = 0
        var copiedCount = 0
        var failedCount = 0
        var copiedItems: [(rec: Recording, memberName: String, stagedURL: URL)] = []
        var usedNames = Set<String>()
        var cancelled = false
        for rec in unique {
            if isCancelled() { cancelled = true; break }
            var st = stat()
            guard stat(rec.fileURL.path, &st) == 0 else {
                failedCount += 1
                failures.append(ItemFailure(recordingID: rec.id, title: rec.displayTitle, reason: .sourceMissing))
                continue
            }
            foundCount += 1
            // Zero-byte policy: an empty file is skipped with an
            // explicit reason — it never enters the archive
            // silently (VM-005).
            guard st.st_size > 0 else {
                skippedCount += 1
                failures.append(ItemFailure(recordingID: rec.id, title: rec.displayTitle, reason: .zeroByteFile))
                continue
            }
            let memberName = uniqueMemberName(for: rec, usedNames: &usedNames)
            let stagedURL = stagingDir.appendingPathComponent(memberName)
            guard copyUnderLease(rec, to: stagedURL) else {
                failedCount += 1
                failures.append(ItemFailure(recordingID: rec.id, title: rec.displayTitle, reason: .copyFailed))
                continue
            }
            copiedCount += 1
            copiedItems.append((rec: rec, memberName: memberName, stagedURL: stagedURL))
        }

        if cancelled || isCancelled() {
            // Everything not already failed or skipped — including
            // copies already made — is undelivered because of the
            // cancellation, and counts as cancelled.
            let cancelledCount = unique.count - failedCount - skippedCount
            return finishWithoutArchive(state: .cancelled, found: foundCount, copied: copiedCount,
                                        failed: failedCount, cancelled: cancelledCount)
        }

        guard copiedCount > 0 else {
            return finishWithoutArchive(state: .failed, found: foundCount, copied: copiedCount,
                                        failed: failedCount, cancelled: 0)
        }

        // Write the archive inside the task workspace. The name
        // carries the task ID, so it is unique even within one
        // second; the human-readable timestamp is decoration only.
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd_HHmmss"
        let archiveName = "LilaShift_VoiceMemos_\(stamp.string(from: Date()))_\(taskID.uuidString.prefix(8)).zip"
        let archiveURL = taskDir.appendingPathComponent(archiveName)
        var writeFailed = false
        do {
            let archive = try Archive(url: archiveURL, accessMode: .create)
            for item in copiedItems {
                if isCancelled() { cancelled = true; break }
                try archive.addEntry(with: item.memberName, fileURL: item.stagedURL, compressionMethod: .deflate)
            }
        } catch {
            writeFailed = true
        }
        if cancelled || isCancelled() {
            let cancelledCount = unique.count - failedCount - skippedCount
            return finishWithoutArchive(state: .cancelled, found: foundCount, copied: copiedCount,
                                        failed: failedCount, cancelled: cancelledCount)
        }
        if writeFailed {
            for item in copiedItems {
                failures.append(ItemFailure(recordingID: item.rec.id, title: item.rec.displayTitle, reason: .archiveWriteFailed))
            }
            return finishWithoutArchive(state: .failed, found: foundCount, copied: copiedCount,
                                        failed: failedCount + copiedItems.count, cancelled: 0)
        }

        // Read the archive back and prove it: the member list must
        // match the copied set exactly, and every member must
        // extract (CRC checked by ZIPFoundation) byte-identical to
        // its staged copy (VM-024 / VM-025). Any mismatch discards
        // the whole archive — a package that cannot be proven is
        // not delivered.
        var verified = false
        if !isCancelled() {
            verified = (try? verifyArchive(at: archiveURL, expected: copiedItems, verifyDir: verifyDir)) ?? false
        }
        if isCancelled() {
            let cancelledCount = unique.count - failedCount - skippedCount
            return finishWithoutArchive(state: .cancelled, found: foundCount, copied: copiedCount,
                                        failed: failedCount, cancelled: cancelledCount)
        }
        guard verified else {
            for item in copiedItems {
                failures.append(ItemFailure(recordingID: item.rec.id, title: item.rec.displayTitle, reason: .verificationFailed))
            }
            return finishWithoutArchive(state: .failed, found: foundCount, copied: copiedCount,
                                        failed: failedCount + copiedItems.count, cancelled: 0)
        }

        let state: CompletionState = (failedCount == 0 && skippedCount == 0) ? .complete : .partial
        return makeResult(state: state, found: foundCount, copied: copiedCount, verified: copiedCount,
                          failed: failedCount, cancelled: 0, archive: archiveURL, cleanupError: nil)
    }

    /// The archive member name for one recording: sanitized title
    /// (truncated so it always fits), original extension, and a
    /// numeric suffix when the name is already taken in this
    /// archive — duplicates are renamed, never overwritten.
    private static func uniqueMemberName(for rec: Recording, usedNames: inout Set<String>) -> String {
        let ext = rec.fileURL.pathExtension.isEmpty ? "m4a" : rec.fileURL.pathExtension
        var base = sanitizeFileName(rec.displayTitle)
        if base.count > maxArchiveBaseNameLength {
            base = String(base.prefix(maxArchiveBaseNameLength))
        }
        var candidate = "\(base).\(ext)"
        var suffix = 2
        while usedNames.contains(candidate.lowercased()) {
            candidate = "\(base)_\(suffix).\(ext)"
            suffix += 1
        }
        usedNames.insert(candidate.lowercased())
        return candidate
    }

    /// Internal verification failure. Never user-facing: the
    /// export folds it into the structured `.verificationFailed`
    /// item reason, so it carries no localized message.
    private enum ExportVerificationError: Error {
        case unexpectedMember
        case stagingFailed
        case corruptMember
        case memberDiffers
        case incompleteArchive
    }

    /// Read-back verification of a written archive against the
    /// staged copies it was built from. Throws on any mismatch.
    private static func verifyArchive(at archiveURL: URL,
                                      expected: [(rec: Recording, memberName: String, stagedURL: URL)],
                                      verifyDir: URL) throws -> Bool {
        let fm = FileManager.default
        let check = try Archive(url: archiveURL, accessMode: .read)
        let expectedByName = Dictionary(uniqueKeysWithValues: expected.map { ($0.memberName, $0.stagedURL) })
        var seenNames = Set<String>()
        var entryCount = 0
        for entry in check {
            entryCount += 1
            guard entry.type == .file,
                  let stagedURL = expectedByName[entry.path],
                  seenNames.insert(entry.path).inserted else {
                throw ExportVerificationError.unexpectedMember
            }
            let extractedURL = verifyDir.appendingPathComponent(entry.path)
            guard fm.createFile(atPath: extractedURL.path, contents: nil) else {
                throw ExportVerificationError.stagingFailed
            }
            let handle = try FileHandle(forWritingTo: extractedURL)
            let crc = try check.extract(entry, bufferSize: 64 * 1024) { chunk in
                try handle.write(contentsOf: chunk)
            }
            try handle.close()
            guard crc == entry.checksum else {
                throw ExportVerificationError.corruptMember
            }
            guard filesEqual(stagedURL, extractedURL) else {
                throw ExportVerificationError.memberDiffers
            }
        }
        guard entryCount == expected.count, seenNames == Set(expectedByName.keys) else {
            throw ExportVerificationError.incompleteArchive
        }
        return true
    }

    /// Chunked byte equality for two files (bounded memory).
    private static func filesEqual(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let sizeA = (try? fm.attributesOfItem(atPath: a.path))?[.size] as? NSNumber,
              let sizeB = (try? fm.attributesOfItem(atPath: b.path))?[.size] as? NSNumber,
              sizeA == sizeB,
              let handleA = try? FileHandle(forReadingFrom: a),
              let handleB = try? FileHandle(forReadingFrom: b) else {
            return false
        }
        defer {
            try? handleA.close()
            try? handleB.close()
        }
        while true {
            let chunkA = handleA.readData(ofLength: 64 * 1024)
            let chunkB = handleB.readData(ofLength: 64 * 1024)
            if chunkA != chunkB { return false }
            if chunkA.isEmpty { return true }
        }
    }

    /// One human-readable summary line per distinct failure reason,
    /// in first-appearance order.
    private static func failureSummaries(for failures: [ItemFailure]) -> [String] {
        var order: [ItemFailure.Reason] = []
        var counts: [ItemFailure.Reason: Int] = [:]
        for failure in failures {
            if counts[failure.reason] == nil { order.append(failure.reason) }
            counts[failure.reason, default: 0] += 1
        }
        return order.map { reason in
            let n = counts[reason] ?? 0
            switch reason {
            case .sourceMissing: return "\(n) recording(s) could not be found."
            case .zeroByteFile: return "\(n) empty recording(s) were skipped."
            case .duplicateSelection: return "\(n) duplicate selection(s) were skipped."
            case .copyFailed: return "\(n) recording(s) could not be copied."
            case .archiveWriteFailed: return "The ZIP archive could not be written."
            case .verificationFailed: return "The ZIP archive failed verification."
            case .workspaceUnavailable: return "The export workspace could not be created."
            }
        }
    }

    /// Copies a verified export archive into a shareable
    /// `TemporaryExport`. The task workspace stays in place; the
    /// caller releases it with `cleanupTask` once the share is
    /// staged (the share sheet cleans up its own copy afterwards).
    static func stageArchive(from result: ExportResult) throws -> TemporaryExport {
        guard let archiveURL = result.archiveURL else {
            throw CustomizationFailure("Could not export the file.")
        }
        return try TemporaryExport(copying: archiveURL, name: archiveURL.lastPathComponent)
    }

    /// Legacy throwing entry point, kept for existing callers: a
    /// standalone zip in the temporary directory that the caller
    /// owns and removes afterwards. Partial exports return the
    /// verified archive of the items that could be read; throws
    /// when no recording could be read at all.
    static func zipRecordings(_ recordings: [Recording]) throws -> URL {
        let result = exportRecordings(recordings)
        guard let archiveURL = result.archiveURL else {
            throw CustomizationFailure("Could not read any recording audio file.")
        }
        let standalone = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift_VoiceMemos_\(UUID().uuidString).zip")
        do {
            try FileManager.default.copyItem(at: archiveURL, to: standalone)
        } catch {
            cleanupTask(result.taskID)
            throw error
        }
        cleanupTask(result.taskID)
        return standalone
    }

    /// Legacy throwing entry point, kept for existing callers:
    /// zips the recordings and stages the zip as a shareable
    /// export, leaving no temp file behind either way.
    static func stagedExport(for recordings: [Recording]) throws -> TemporaryExport {
        let result = exportRecordings(recordings)
        guard result.archiveURL != nil else {
            throw CustomizationFailure("Could not read any recording audio file.")
        }
        do {
            let made = try stageArchive(from: result)
            cleanupTask(result.taskID)
            return made
        } catch {
            cleanupTask(result.taskID)
            throw error
        }
    }
}
