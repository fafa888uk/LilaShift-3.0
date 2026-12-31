import Foundation
import SQLite3
import XCTest
@testable import GestaltX

/// Voice memo export tests (A16, Erosion-CN `VoiceMemosAIView`):
/// the pure helpers (filename sanitizing, duration formatting,
/// label normalization), the CloudRecordings.db parse against a
/// fixture database, the recording listing over a temp root, and
/// the ZIP export (original bytes unchanged). No device is needed.
final class VoiceMemoExportTests: XCTestCase {
    func testSanitizeFileName() {
        XCTAssertEqual(VoiceMemoExport.sanitizeFileName("My memo"), "My memo")
        XCTAssertEqual(VoiceMemoExport.sanitizeFileName("a/b:c?d*e\"f<g>h|i"), "a_b_c_d_e_f_g_h_i")
        XCTAssertEqual(VoiceMemoExport.sanitizeFileName(""), "Recording")
        XCTAssertEqual(VoiceMemoExport.sanitizeFileName("   "), "Recording")
    }

    func testFormatDuration() {
        XCTAssertEqual(VoiceMemoExport.formatDuration(0), "00:00")
        XCTAssertEqual(VoiceMemoExport.formatDuration(65), "01:05")
        XCTAssertEqual(VoiceMemoExport.formatDuration(3661), "1:01:01")
        XCTAssertEqual(VoiceMemoExport.formatDuration(-5), "00:00")
    }

    func testNormalizeRecordingLabel() {
        // A custom label wins over a timestamp sorting label.
        XCTAssertEqual(VoiceMemoExport.normalizeRecordingLabel(
            sortingLabel: "2026-11-17T10:00:00Z", customLabel: "Interview"), "Interview")
        // A bare timestamp becomes "Recording <date>" (the clock
        // part depends on the runner's timezone, so only the date
        // and the prefix are asserted).
        let stamped = VoiceMemoExport.normalizeRecordingLabel(
            sortingLabel: "2026-11-17T10:00:00Z", customLabel: "")
        XCTAssertTrue(stamped.hasPrefix("Recording 2026-11-17"), "Got: \(stamped)")
        // A non-timestamp sorting label is used as-is.
        XCTAssertEqual(VoiceMemoExport.normalizeRecordingLabel(
            sortingLabel: "Morning notes", customLabel: ""), "Morning notes")
        XCTAssertEqual(VoiceMemoExport.normalizeRecordingLabel(sortingLabel: "", customLabel: ""), "")
    }

    func testParseCloudRecordingsDB() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let dbPath = dir.appendingPathComponent("CloudRecordings.db").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &db), SQLITE_OK)
        defer { if let db { sqlite3_close(db) } }
        let schema = """
        CREATE TABLE ZCLOUDRECORDING (ZPATH TEXT, ZCUSTOMLABELFORSORTING TEXT, ZCUSTOMLABEL TEXT, ZDURATION REAL);
        INSERT INTO ZCLOUDRECORDING VALUES ('/Recordings/20261117-100000.m4a', '2026-11-17T10:00:00Z', 'Interview', 125.5);
        INSERT INTO ZCLOUDRECORDING VALUES ('/Recordings/20261117-110000.m4a', '2026-11-17T11:00:00Z', '', 60.0);
        INSERT INTO ZCLOUDRECORDING VALUES (NULL, '', '', NULL);
        """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, &error), SQLITE_OK)
        let map = VoiceMemoExport.parseCloudRecordingsDB(at: dbPath)
        XCTAssertEqual(map["20261117-100000.m4a"]?.title, "Interview")
        XCTAssertEqual(map["20261117-100000.m4a"]?.duration, 125.5)
        XCTAssertEqual(map["20261117-100000"]?.title, "Interview")
        XCTAssertTrue(map["20261117-110000.m4a"]?.title.hasPrefix("Recording 2026-11-17") == true)
        XCTAssertEqual(map["20261117-110000.m4a"]?.duration, 60.0)
    }

    func testParseMissingDatabaseReturnsEmpty() {
        XCTAssertTrue(VoiceMemoExport.parseCloudRecordingsDB(at: "/tmp/definitely-not-a-database.db").isEmpty)
    }

    func testRecordingsListingOverTempRoot() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("VoiceMemoExportTests_\(UUID().uuidString)", isDirectory: true)
        let recDir = root.appendingPathComponent("Recordings", isDirectory: true)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let audio = Data("fake-audio-bytes".utf8)
        try audio.write(to: recDir.appendingPathComponent("20261117-100000.m4a"), options: .atomic)
        try "not audio".write(to: recDir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        // An empty audio file is skipped.
        try Data().write(to: recDir.appendingPathComponent("empty.m4a"), options: .atomic)
        let list = VoiceMemoExport.recordings(in: [root])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].originalFileName, "20261117-100000.m4a")
        XCTAssertEqual(list[0].displayTitle, "20261117-100000")
        XCTAssertEqual(list[0].fileSizeBytes, Int64(audio.count))
    }

    func testContainerRootStripsCandidateSuffixes() {
        // A file directly in the container root: the root is its parent.
        XCTAssertEqual(VoiceMemoExport.containerRoot(for: URL(fileURLWithPath: "/c/abc/memo.m4a")).path, "/c/abc")
        // Files in each enumerated candidate subdirectory resolve to
        // the same container root.
        XCTAssertEqual(VoiceMemoExport.containerRoot(for: URL(fileURLWithPath: "/c/abc/Recordings/memo.m4a")).path, "/c/abc")
        XCTAssertEqual(VoiceMemoExport.containerRoot(for: URL(fileURLWithPath: "/c/abc/Documents/memo.m4a")).path, "/c/abc")
        XCTAssertEqual(VoiceMemoExport.containerRoot(for: URL(fileURLWithPath: "/c/abc/Documents/Recordings/memo.m4a")).path, "/c/abc")
        XCTAssertEqual(VoiceMemoExport.containerRoot(
            for: URL(fileURLWithPath: "/c/abc/Library/Application Support/com.apple.voicememos/Recordings/memo.m4a")).path, "/c/abc")
        // A directory that merely ends in a similar name is not a
        // candidate suffix and stays the root itself.
        XCTAssertEqual(VoiceMemoExport.containerRoot(for: URL(fileURLWithPath: "/c/abc/MyRecordings/memo.m4a")).path,
                       "/c/abc/MyRecordings")
    }

    func testZipCopyRunsUnderLeaseForContainerRoot() throws {
        // Contract pin (P2-3): the zip copy must run while holding a
        // lease for the recording's container root — the bare-path
        // copy it replaced held no sandbox extension. Only code
        // counts: full-line comments are removed first.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("LilaShift/VoiceMemoExport.swift"),
                              encoding: .utf8)
        let code = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertFalse(code.contains("ContainerAccess"),
                       "VoiceMemoExport must not reference the lexical gate at all")
        guard let helper = code.range(of: "copyUnderLease"),
              let lease = code.range(of: "GXCustomizationAccess.withLease(for: containerRoot(for: rec.fileURL).path",
                                     range: helper.lowerBound..<code.endIndex),
              let copy = code.range(of: "fm.copyItem(at: rec.fileURL",
                                    range: lease.lowerBound..<code.endIndex) else {
            XCTFail("The zip copy must run inside a withLease for the container root")
            return
        }
        XCTAssertTrue(lease.lowerBound < copy.lowerBound,
                      "The lease must be taken before the copy runs")
        XCTAssertTrue(code.contains("copyUnderLease(rec, to:"),
                      "zipRecordings must copy through the leased helper")
    }

    func testZipRecordingsKeepsOriginalBytes() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("VoiceMemoZipTests_\(UUID().uuidString)", isDirectory: true)
        let recDir = root.appendingPathComponent("Recordings", isDirectory: true)
        try fm.createDirectory(at: recDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let audio = Data("fake-audio-bytes-1234".utf8)
        try audio.write(to: recDir.appendingPathComponent("memo.m4a"), options: .atomic)
        let list = VoiceMemoExport.recordings(in: [root])
        XCTAssertEqual(list.count, 1)
        let zipURL = try VoiceMemoExport.zipRecordings(list)
        defer { try? fm.removeItem(at: zipURL) }
        XCTAssertTrue(fm.fileExists(atPath: zipURL.path))
        XCTAssertTrue((try fm.attributesOfItem(atPath: zipURL.path)[.size] as? Int64 ?? 0) > 0)
        // The ZIP unzips to a file with the original bytes.
        let outDir = fm.temporaryDirectory.appendingPathComponent("VoiceMemoUnzip_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: outDir) }
        try fm.unzipItem(at: zipURL, to: outDir)
        let unzipped = try fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(unzipped.count, 1)
        XCTAssertEqual(try Data(contentsOf: unzipped[0]), audio)
    }
}

// MARK: - Structured export task tests (LS-AUDIT-0002 / LS-AUDIT-0003 / LS-AUDIT-0013)
//
// One test per audit scenario VM-001…VM-025. The export engine is
// pure over the file system, so every scenario runs on synthetic
// fixtures in temp directories — never on real user recordings.

private final class CancelGate {
    private var checks = 0
    private let lock = NSLock()
    private let threshold: Int
    init(threshold: Int) { self.threshold = threshold }
    func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        checks += 1
        return checks > threshold
    }
}

final class VoiceMemoExportTaskTests: XCTestCase {
    private var fm: FileManager { FileManager.default }

    private func makeSourceDir() throws -> URL {
        let dir = fm.temporaryDirectory.appendingPathComponent("VoiceMemoTaskTests_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeRecording(in dir: URL, name: String, title: String, bytes: Data) throws -> VoiceMemoExport.Recording {
        let url = dir.appendingPathComponent(name)
        try bytes.write(to: url, options: .atomic)
        return VoiceMemoExport.Recording(id: url.path, fileURL: url, displayTitle: title,
                                         originalFileName: name, durationSeconds: nil,
                                         createdAt: Date(), fileSizeBytes: Int64(bytes.count))
    }

    private func ghostRecording(name: String, title: String) -> VoiceMemoExport.Recording {
        let url = URL(fileURLWithPath: "/nonexistent-voicememo-fixtures/\(name)")
        return VoiceMemoExport.Recording(id: url.path, fileURL: url, displayTitle: title,
                                         originalFileName: name, durationSeconds: nil,
                                         createdAt: Date(), fileSizeBytes: 10)
    }

    private func unzippedMembers(of archiveURL: URL) throws -> [String: Data] {
        let outDir = fm.temporaryDirectory.appendingPathComponent("VoiceMemoTaskUnzip_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: outDir) }
        try fm.unzipItem(at: archiveURL, to: outDir)
        var out: [String: Data] = [:]
        for url in try fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil) {
            out[url.lastPathComponent] = try Data(contentsOf: url)
        }
        return out
    }

    private func runConcurrent(_ jobs: [[VoiceMemoExport.Recording]]) -> [Int: VoiceMemoExport.ExportResult] {
        let lock = NSLock()
        var results: [Int: VoiceMemoExport.ExportResult] = [:]
        let group = DispatchGroup()
        for (index, job) in jobs.enumerated() {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                let result = VoiceMemoExport.exportRecordings(job)
                lock.lock()
                results[index] = result
                lock.unlock()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
        return results
    }

    private func sourceText(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    // VM-001: everything requested is archived and verified.
    func testVM001AllSucceedComplete() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "Beta", bytes: Data("BBBB".utf8))
        let result = VoiceMemoExport.exportRecordings([a, b])
        XCTAssertEqual(result.completionState, .complete)
        XCTAssertEqual(result.requestedCount, 2)
        XCTAssertEqual(result.selectedCount, 2)
        XCTAssertEqual(result.foundCount, 2)
        XCTAssertEqual(result.copiedCount, 2)
        XCTAssertEqual(result.verifiedCount, 2)
        XCTAssertEqual(result.failedCount, 0)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(result.cancelledCount, 0)
        XCTAssertTrue(result.failedItems.isEmpty)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(Set(members.keys), ["Alpha.m4a", "Beta.m4a"])
        XCTAssertEqual(members["Alpha.m4a"], Data("AAAA".utf8))
        XCTAssertEqual(members["Beta.m4a"], Data("BBBB".utf8))
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-002 (LS-AUDIT-0002): one of three recordings vanished before
    // the export — the outcome must say so, not report plain success.
    func testVM002PartialMissingIsExplicit() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "Beta", bytes: Data("BBBB".utf8))
        let ghost = ghostRecording(name: "gone.m4a", title: "Gone")
        let result = VoiceMemoExport.exportRecordings([a, b, ghost])
        XCTAssertEqual(result.completionState, .partial)
        XCTAssertEqual(result.requestedCount, 3)
        XCTAssertEqual(result.selectedCount, 3)
        XCTAssertEqual(result.verifiedCount, 2)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.failedItems.count, 1)
        XCTAssertEqual(result.failedItems.first?.recordingID, ghost.id)
        XCTAssertEqual(result.failedItems.first?.reason, .sourceMissing)
        XCTAssertFalse(result.failureReasons.isEmpty)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(Set(members.keys), ["Alpha.m4a", "Beta.m4a"])
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-003: nothing requested can be read — explicit failure, no archive.
    func testVM003AllMissingFails() {
        let result = VoiceMemoExport.exportRecordings([
            ghostRecording(name: "g1.m4a", title: "G1"),
            ghostRecording(name: "g2.m4a", title: "G2"),
        ])
        XCTAssertEqual(result.completionState, .failed)
        XCTAssertEqual(result.failedCount, 2)
        XCTAssertEqual(result.verifiedCount, 0)
        XCTAssertNil(result.archiveURL)
    }

    // VM-004: an empty selection is an explicit failure, not a success.
    func testVM004EmptySelectionFails() {
        let result = VoiceMemoExport.exportRecordings([])
        XCTAssertEqual(result.completionState, .failed)
        XCTAssertEqual(result.requestedCount, 0)
        XCTAssertEqual(result.selectedCount, 0)
        XCTAssertNil(result.archiveURL)
    }

    // VM-005 (LS-AUDIT-0002): a zero-byte file is skipped with a
    // reason — it never slips into the archive silently.
    func testVM005ZeroByteSkippedWithReason() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let zeroURL = dir.appendingPathComponent("zero.m4a")
        try Data().write(to: zeroURL, options: .atomic)
        let zero = VoiceMemoExport.Recording(id: zeroURL.path, fileURL: zeroURL, displayTitle: "Zero",
                                             originalFileName: "zero.m4a", durationSeconds: nil,
                                             createdAt: Date(), fileSizeBytes: 0)
        let good = try makeRecording(in: dir, name: "good.m4a", title: "Good", bytes: Data("GG".utf8))
        let mixed = VoiceMemoExport.exportRecordings([zero, good])
        XCTAssertEqual(mixed.completionState, .partial)
        XCTAssertEqual(mixed.skippedCount, 1)
        XCTAssertEqual(mixed.failedItems.first?.recordingID, zero.id)
        XCTAssertEqual(mixed.failedItems.first?.reason, .zeroByteFile)
        let members = try unzippedMembers(of: XCTUnwrap(mixed.archiveURL))
        XCTAssertEqual(Set(members.keys), ["Good.m4a"])
        VoiceMemoExport.cleanupTask(mixed.taskID)

        let alone = VoiceMemoExport.exportRecordings([zero])
        XCTAssertEqual(alone.completionState, .failed)
        XCTAssertEqual(alone.skippedCount, 1)
        XCTAssertNil(alone.archiveURL)
    }

    // VM-006: two recordings with the same title are both archived
    // under distinct member names — never overwritten.
    func testVM006SameTitleBothArchived() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Memo", bytes: Data("one".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "Memo", bytes: Data("two".utf8))
        let result = VoiceMemoExport.exportRecordings([a, b])
        XCTAssertEqual(result.completionState, .complete)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(Set(members.keys), ["Memo.m4a", "Memo_2.m4a"])
        XCTAssertEqual(Set(members.values), Set([Data("one".utf8), Data("two".utf8)]))
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-007: titles differing only by case still get distinct names.
    func testVM007CaseVariantsBothArchived() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Memo", bytes: Data("one".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "MEMO", bytes: Data("two".utf8))
        let result = VoiceMemoExport.exportRecordings([a, b])
        XCTAssertEqual(result.completionState, .complete)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(members.count, 2)
        XCTAssertEqual(Set(members.keys.map { $0.lowercased() }).count, 2)
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-008: filename-unsafe characters in titles are sanitized.
    func testVM008SpecialCharactersSanitized() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "a/b:c?d*e", bytes: Data("x".utf8))
        let result = VoiceMemoExport.exportRecordings([a])
        XCTAssertEqual(result.completionState, .complete)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(Set(members.keys), ["a_b_c_d_e.m4a"])
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-009: a very long title must not silently drop the recording —
    // it is archived under a truncated name.
    func testVM009LongTitleNotDropped() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let longTitle = String(repeating: "x", count: 300)
        let a = try makeRecording(in: dir, name: "a.m4a", title: longTitle, bytes: Data("x".utf8))
        let result = VoiceMemoExport.exportRecordings([a])
        XCTAssertEqual(result.completionState, .complete)
        XCTAssertEqual(result.verifiedCount, 1)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(members.count, 1)
        XCTAssertTrue(members.keys.first!.hasPrefix("xxxx"))
        XCTAssertLessThanOrEqual(members.keys.first!.count, 220)
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-010 (LS-AUDIT-0003): two exports in the same second get
    // distinct archives; the second never touches the first package.
    func testVM010SameSecondSequentialExportsIsolated() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "Beta", bytes: Data("BBBB".utf8))
        let first = VoiceMemoExport.exportRecordings([a])
        let firstArchive = try XCTUnwrap(first.archiveURL)
        let firstBytes = try Data(contentsOf: firstArchive)
        let second = VoiceMemoExport.exportRecordings([b])
        let secondArchive = try XCTUnwrap(second.archiveURL)
        XCTAssertNotEqual(firstArchive, secondArchive)
        XCTAssertEqual(try Data(contentsOf: firstArchive), firstBytes)
        let members = try unzippedMembers(of: secondArchive)
        XCTAssertEqual(Set(members.keys), ["Beta.m4a"])
        VoiceMemoExport.cleanupTask(first.taskID)
        VoiceMemoExport.cleanupTask(second.taskID)
    }

    // VM-011 (LS-AUDIT-0003): two concurrent exports stay isolated.
    func testVM011TwoConcurrentExports() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "Beta", bytes: Data("BBBB".utf8))
        let results = runConcurrent([[a], [b]])
        let r0 = try XCTUnwrap(results[0])
        let r1 = try XCTUnwrap(results[1])
        XCTAssertEqual(r0.completionState, .complete)
        XCTAssertEqual(r1.completionState, .complete)
        XCTAssertNotEqual(r0.archiveURL, r1.archiveURL)
        XCTAssertEqual(Set(try unzippedMembers(of: XCTUnwrap(r0.archiveURL)).keys), ["Alpha.m4a"])
        XCTAssertEqual(Set(try unzippedMembers(of: XCTUnwrap(r1.archiveURL)).keys), ["Beta.m4a"])
        VoiceMemoExport.cleanupTask(r0.taskID)
        VoiceMemoExport.cleanupTask(r1.taskID)
    }

    // VM-012 (LS-AUDIT-0003): six concurrent exports stay isolated.
    func testVM012SixConcurrentExports() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        var jobs: [[VoiceMemoExport.Recording]] = []
        for i in 0..<6 {
            let rec = try makeRecording(in: dir, name: "r\(i).m4a", title: "Rec\(i)", bytes: Data("data-\(i)".utf8))
            jobs.append([rec])
        }
        let results = runConcurrent(jobs)
        var archives = Set<URL>()
        for i in 0..<6 {
            let result = try XCTUnwrap(results[i])
            XCTAssertEqual(result.completionState, .complete, "job \(i)")
            let archive = try XCTUnwrap(result.archiveURL)
            archives.insert(archive)
            let members = try unzippedMembers(of: archive)
            XCTAssertEqual(members, ["Rec\(i).m4a": Data("data-\(i)".utf8)])
            VoiceMemoExport.cleanupTask(result.taskID)
        }
        XCTAssertEqual(archives.count, 6)
    }

    // VM-013: cancelling one export leaves a concurrent export and
    // the sources untouched, and leaves no staging directory behind.
    func testVM013CancelOneOtherContinues() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        var four: [VoiceMemoExport.Recording] = []
        for i in 0..<4 {
            four.append(try makeRecording(in: dir, name: "c\(i).m4a", title: "C\(i)", bytes: Data("c\(i)".utf8)))
        }
        let gate = CancelGate(threshold: 2)
        let cancelled = VoiceMemoExport.exportRecordings(four, isCancelled: gate.isCancelled)
        XCTAssertEqual(cancelled.completionState, .cancelled)
        XCTAssertEqual(cancelled.copiedCount, 2)
        XCTAssertEqual(cancelled.cancelledCount, 4)
        XCTAssertEqual(cancelled.verifiedCount, 0)
        XCTAssertNil(cancelled.archiveURL)
        XCTAssertFalse(fm.fileExists(atPath: VoiceMemoExport.taskDirectory(for: cancelled.taskID).path),
                       "A cancelled export must not leave its task directory behind")
        for (i, rec) in four.enumerated() {
            XCTAssertEqual(try Data(contentsOf: rec.fileURL), Data("c\(i)".utf8),
                           "Cancelling must never modify the source recordings")
        }
        let other = VoiceMemoExport.exportRecordings([four[0]])
        XCTAssertEqual(other.completionState, .complete)
        VoiceMemoExport.cleanupTask(other.taskID)
    }

    // VM-014: one export failing outright does not affect another.
    func testVM014FailureDoesNotAffectOtherExport() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let good = try makeRecording(in: dir, name: "good.m4a", title: "Good", bytes: Data("GG".utf8))
        let results = runConcurrent([[ghostRecording(name: "x.m4a", title: "X")], [good]])
        let failed = try XCTUnwrap(results[0])
        let ok = try XCTUnwrap(results[1])
        XCTAssertEqual(failed.completionState, .failed)
        XCTAssertNil(failed.archiveURL)
        XCTAssertEqual(ok.completionState, .complete)
        VoiceMemoExport.cleanupTask(ok.taskID)
    }

    // VM-015 / VM-016: when the task workspace cannot be created the
    // export fails explicitly instead of crashing or half-writing.
    func testVM015WorkspaceCreationFailureIsExplicit() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let rec = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let blocker = dir.appendingPathComponent("blocker")
        try Data("x".utf8).write(to: blocker, options: .atomic)
        let badRoot = blocker.appendingPathComponent("tasks", isDirectory: true)
        let result = VoiceMemoExport.exportRecordings([rec], taskRoot: badRoot)
        XCTAssertEqual(result.completionState, .failed)
        XCTAssertNil(result.archiveURL)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.failedItems.first?.reason, .workspaceUnavailable)
        XCTAssertFalse(result.failureReasons.isEmpty)
    }

    // VM-017: cancellation mid-copy cleans the task directory and
    // never modifies the sources.
    func testVM017CancelMidCopyCleansUp() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        var three: [VoiceMemoExport.Recording] = []
        for i in 0..<3 {
            three.append(try makeRecording(in: dir, name: "m\(i).m4a", title: "M\(i)", bytes: Data("m\(i)".utf8)))
        }
        let gate = CancelGate(threshold: 1)
        let result = VoiceMemoExport.exportRecordings(three, isCancelled: gate.isCancelled)
        XCTAssertEqual(result.completionState, .cancelled)
        XCTAssertEqual(result.copiedCount, 1)
        XCTAssertEqual(result.cancelledCount, 3)
        XCTAssertNil(result.archiveURL)
        XCTAssertFalse(fm.fileExists(atPath: VoiceMemoExport.taskDirectory(for: result.taskID).path))
        for (i, rec) in three.enumerated() {
            XCTAssertEqual(try Data(contentsOf: rec.fileURL), Data("m\(i)".utf8))
        }
    }

    // VM-018: the export reads the source as it is at export time —
    // content replaced before the export is exported as-is.
    func testVM018SourceChangedBeforeCopyExportsCurrentBytes() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let rec = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("old".utf8))
        try Data("new".utf8).write(to: rec.fileURL, options: .atomic)
        let result = VoiceMemoExport.exportRecordings([rec])
        XCTAssertEqual(result.completionState, .complete)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(members["Alpha.m4a"], Data("new".utf8))
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-019: task cleanup removes exactly the task directory and is
    // safe to call twice.
    func testVM019CleanupIsIdempotent() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let rec = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let result = VoiceMemoExport.exportRecordings([rec])
        let taskDir = VoiceMemoExport.taskDirectory(for: result.taskID)
        XCTAssertTrue(fm.fileExists(atPath: taskDir.path))
        XCTAssertNil(VoiceMemoExport.cleanupTask(result.taskID))
        XCTAssertFalse(fm.fileExists(atPath: taskDir.path))
        XCTAssertNil(VoiceMemoExport.cleanupTask(result.taskID))
        XCTAssertTrue(fm.fileExists(atPath: rec.fileURL.path), "Cleanup must never touch the source recordings")
    }

    // VM-020 (LS-AUDIT-0013): starting a rescan clears the previous
    // scan's error message, so a successful rescan cannot keep
    // showing the old failure. Source contract, like the lease pin
    // above: the view is SwiftUI state, exercised here by its code.
    func testVM020RescanClearsPreviousError() throws {
        let text = try sourceText("LilaShift/LowPortViews.swift")
        guard let scanStart = text.range(of: "private func scan()"),
              let scanEnd = text.range(of: "private func exportRecordings", range: scanStart.lowerBound..<text.endIndex) else {
            XCTFail("VoiceMemoExportView.scan() not found")
            return
        }
        let scanBody = text[scanStart.lowerBound..<scanEnd.lowerBound]
        XCTAssertTrue(scanBody.contains("message = nil"),
                      "scan() must clear the previous message when a rescan starts")
    }

    // VM-021: a late-finishing export or scan must not overwrite the
    // state of a newer one — completions are applied only while
    // their task is still the active one. Source contract.
    func testVM021StaleCompletionsAreIgnored() throws {
        let text = try sourceText("LilaShift/LowPortViews.swift")
        XCTAssertTrue(text.contains("activeExportID == taskID"),
                      "Export completion must be dropped when the export is no longer active")
        XCTAssertTrue(text.contains("scanGeneration == generation"),
                      "Scan completion must be dropped when a newer scan has started")
    }

    // VM-022: selecting the same recording twice archives it once
    // and reports the duplicate as skipped.
    func testVM022DuplicateSelectionSkipped() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let rec = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let result = VoiceMemoExport.exportRecordings([rec, rec])
        XCTAssertEqual(result.requestedCount, 2)
        XCTAssertEqual(result.selectedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.failedItems.first?.reason, .duplicateSelection)
        XCTAssertEqual(result.completionState, .partial)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(members.count, 1)
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-023: a large recording exports byte-identically.
    func testVM023LargeRecording() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let big = Data(count: 33_554_432)
        let rec = try makeRecording(in: dir, name: "big.m4a", title: "Big", bytes: big)
        let result = VoiceMemoExport.exportRecordings([rec])
        XCTAssertEqual(result.completionState, .complete)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(members["Big.m4a"], big)
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-024: the archive member count matches the result's
    // verified count exactly.
    func testVM024MemberCountMatchesVerifiedCount() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let a = try makeRecording(in: dir, name: "a.m4a", title: "Alpha", bytes: Data("AAAA".utf8))
        let b = try makeRecording(in: dir, name: "b.m4a", title: "Beta", bytes: Data("BBBB".utf8))
        let c = try makeRecording(in: dir, name: "c.m4a", title: "Gamma", bytes: Data("CCCC".utf8))
        let result = VoiceMemoExport.exportRecordings([a, b, c])
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        XCTAssertEqual(members.count, result.verifiedCount)
        XCTAssertEqual(result.verifiedCount, 3)
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // VM-025: every member's bytes match its source byte for byte.
    func testVM025MemberBytesMatchSources() throws {
        let dir = try makeSourceDir()
        defer { try? fm.removeItem(at: dir) }
        let payloads: [(String, String, Data)] = [
            ("a.m4a", "Alpha", Data([0, 1, 2, 3, 255, 254])),
            ("b.wav", "Beta", Data("wave-bytes".utf8)),
            ("c.caf", "Gamma", Data(repeating: 0xAB, count: 1024)),
        ]
        var recordings: [VoiceMemoExport.Recording] = []
        for (name, title, bytes) in payloads {
            recordings.append(try makeRecording(in: dir, name: name, title: title, bytes: bytes))
        }
        let result = VoiceMemoExport.exportRecordings(recordings)
        XCTAssertEqual(result.completionState, .complete)
        let members = try unzippedMembers(of: XCTUnwrap(result.archiveURL))
        for (name, title, bytes) in payloads {
            let ext = (name as NSString).pathExtension
            XCTAssertEqual(members["\(title).\(ext)"], bytes)
        }
        VoiceMemoExport.cleanupTask(result.taskID)
    }

    // Legacy entry points keep their contract: the throwing zip
    // helper still throws when nothing can be read.
    func testLegacyZipRecordingsThrowsWhenNothingReadable() {
        XCTAssertThrowsError(try VoiceMemoExport.zipRecordings([ghostRecording(name: "g.m4a", title: "G")]))
    }
}
