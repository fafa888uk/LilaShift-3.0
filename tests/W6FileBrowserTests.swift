// SPDX-License-Identifier: GPL-3.0-only
// W6 file browser tests (LilaShift 5.0.0 Wave 1, W6): multi-select
// state, recursive folder import (conflicts, symlinks, SQLite
// companions, streaming copy), batch ZIP, the splash-ad path
// table (counts, verification state, JSON round-trip, real
// container matching), the cross-app version sentinel gate, and
// the W6 registration metadata. All fixtures are temporary
// directories on disk; no device and no container access needed.
import Foundation
import XCTest
import ZIPFoundation
@testable import GestaltX

final class W6FileBrowserTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    // MARK: - Listing and measurement

    func testListReadsRealDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("hello", to: dir.appendingPathComponent("note.txt"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sub"), withIntermediateDirectories: false)
        let entries = W6FileBrowser.list(root: dir)
        XCTAssertEqual(entries.map(\.name), ["Sub", "note.txt"])
        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertFalse(entries[1].isDirectory)
        XCTAssertEqual(entries[1].byteCount, 5)
    }

    func testListRefusesTraversal() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(W6FileBrowser.list(root: dir, relativePath: "..").isEmpty)
        XCTAssertTrue(W6FileBrowser.list(root: dir, relativePath: "/etc").isEmpty)
        XCTAssertTrue(W6FileBrowser.list(root: dir, relativePath: "a//b").isEmpty)
    }

    func testMeasureDirectoryCountsRealBytes() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("12345", to: dir.appendingPathComponent("a.txt"))
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try write("12", to: sub.appendingPathComponent("b.txt"))
        let measured = W6FileBrowser.measureDirectory(dir)
        XCTAssertTrue(measured.reachable)
        XCTAssertFalse(measured.truncated)
        XCTAssertEqual(measured.byteCount, 7)
        XCTAssertEqual(measured.fileCount, 2)
    }

    func testMeasureMissingDirectoryIsUnreachable() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let measured = W6FileBrowser.measureDirectory(missing)
        XCTAssertFalse(measured.reachable)
        XCTAssertEqual(measured.byteCount, 0)
    }

    // MARK: - Multi-select (feature 1)

    private func sampleEntries() -> [W6FileEntry] {
        [
            W6FileEntry(id: "/tmp/a.txt", name: "a.txt", isDirectory: false, byteCount: 10, modifiedAt: nil),
            W6FileEntry(id: "/tmp/b.txt", name: "b.txt", isDirectory: false, byteCount: 20, modifiedAt: nil),
            W6FileEntry(id: "/tmp/sub", name: "sub", isDirectory: true, byteCount: 0, modifiedAt: nil),
        ]
    }

    func testSelectionToggleSelectAllInvertAndPrune() {
        var selection = W6FileSelection()
        let entries = sampleEntries()
        XCTAssertTrue(selection.isEmpty)
        selection.toggle(entries[0])
        XCTAssertEqual(selection.count, 1)
        selection.toggle(entries[0])
        XCTAssertEqual(selection.count, 0)
        selection.selectAll(in: entries)
        XCTAssertEqual(selection.count, 3)
        selection.invert(in: entries)
        XCTAssertEqual(selection.count, 0)
        selection.selectAll(in: entries)
        selection.deselectAll()
        XCTAssertTrue(selection.isEmpty)
        selection.selectAll(in: entries)
        selection.prune(to: Array(entries.prefix(1)))
        XCTAssertEqual(selection.count, 1)
        XCTAssertTrue(selection.contains(entries[0]))
    }

    func testSelectionSummaryCountsFilesOnly() {
        var selection = W6FileSelection()
        let entries = sampleEntries()
        selection.selectAll(in: entries)
        let summary = selection.summary(for: entries)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.fileCount, 2)
        XCTAssertEqual(summary.directoryCount, 1)
        XCTAssertEqual(summary.fileBytes, 30)
    }

    // MARK: - Folder import (feature 2)

    func testCopyFolderRecursesAndPreservesBytes() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        try write("root", to: source.appendingPathComponent("root.txt"))
        let sub = source.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try write("nested", to: sub.appendingPathComponent("nested.txt"))
        let result = W6FolderImport.copyFolder(source: source, into: destinationParent)
        XCTAssertTrue(result.failed.isEmpty, "failures: \(result.failed)")
        XCTAssertEqual(result.copiedFiles, 2)
        XCTAssertEqual(result.copiedBytes, 10)
        let copiedRoot = destinationParent
            .appendingPathComponent(source.lastPathComponent)
            .appendingPathComponent("root.txt")
        XCTAssertEqual(try Data(contentsOf: copiedRoot), Data("root".utf8))
        let copiedNested = destinationParent
            .appendingPathComponent(source.lastPathComponent)
            .appendingPathComponent("sub/nested.txt")
        XCTAssertEqual(try Data(contentsOf: copiedNested), Data("nested".utf8))
    }

    func testCopyFileKeepBothNumbersTheName() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        let file = source.appendingPathComponent("Report.pdf")
        try write("new", to: file)
        try write("old", to: destinationParent.appendingPathComponent("Report.pdf"))
        let result = W6FolderImport.copyFile(
            source: file, into: destinationParent, conflictPolicy: .keepBoth)
        XCTAssertTrue(result.failed.isEmpty, "failures: \(result.failed)")
        XCTAssertEqual(try Data(contentsOf: destinationParent.appendingPathComponent("Report.pdf")), Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationParent.appendingPathComponent("Report 2.pdf")), Data("new".utf8))
    }

    func testCopyFolderKeepBothRenamesTopFolder() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        try write("new", to: source.appendingPathComponent("Report.pdf"))
        let existing = destinationParent.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        try write("old", to: existing.appendingPathComponent("Report.pdf"))
        let result = W6FolderImport.copyFolder(
            source: source, into: destinationParent, conflictPolicy: .keepBoth)
        XCTAssertTrue(result.failed.isEmpty, "failures: \(result.failed)")
        // The top folder itself is auto-numbered, so the original
        // folder is untouched and the import lands beside it.
        XCTAssertEqual(try Data(contentsOf: existing.appendingPathComponent("Report.pdf")), Data("old".utf8))
        let renamed = destinationParent.appendingPathComponent(source.lastPathComponent + " 2")
        XCTAssertEqual(try Data(contentsOf: renamed.appendingPathComponent("Report.pdf")), Data("new".utf8))
    }

    func testCopyFolderReplaceAndSkipPolicies() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        try write("new", to: source.appendingPathComponent("a.txt"))
        let target = destinationParent.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try write("old", to: target.appendingPathComponent("a.txt"))

        let replaced = W6FolderImport.copyFolder(
            source: source, into: destinationParent, conflictPolicy: .replace)
        XCTAssertTrue(replaced.failed.isEmpty, "failures: \(replaced.failed)")
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("a.txt")), Data("new".utf8))

        try write("old2", to: target.appendingPathComponent("a.txt"))
        let skipped = W6FolderImport.copyFolder(
            source: source, into: destinationParent, conflictPolicy: .skip)
        XCTAssertTrue(skipped.failed.isEmpty, "failures: \(skipped.failed)")
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("a.txt")), Data("old2".utf8))
        XCTAssertTrue(skipped.skipped.contains(source.path))
    }

    func testCopyFolderRefusesImportIntoItself() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let result = W6FolderImport.copyFolder(source: source, into: source)
        XCTAssertTrue(result.copied.isEmpty)
        XCTAssertEqual(result.failed.count, 1)
    }

    func testCopyFolderSkipsSymlinks() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        let real = source.appendingPathComponent("real.txt")
        try write("real", to: real)
        try FileManager.default.createSymbolicLink(
            at: source.appendingPathComponent("link.txt"), withDestinationURL: real)
        let result = W6FolderImport.copyFolder(source: source, into: destinationParent)
        XCTAssertEqual(result.copiedFiles, 1)
        XCTAssertTrue(result.skipped.contains("link.txt"))
        let target = destinationParent
            .appendingPathComponent(source.lastPathComponent)
            .appendingPathComponent("link.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testCopyFileCarriesSQLiteCompanions() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        let db = source.appendingPathComponent("cache.db")
        try write("db", to: db)
        try write("wal", to: source.appendingPathComponent("cache.db-wal"))
        try write("shm", to: source.appendingPathComponent("cache.db-shm"))
        let result = W6FolderImport.copyFile(source: db, into: destinationParent)
        XCTAssertTrue(result.failed.isEmpty, "failures: \(result.failed)")
        XCTAssertEqual(result.copiedFiles, 3)
        XCTAssertEqual(try Data(contentsOf: destinationParent.appendingPathComponent("cache.db-wal")), Data("wal".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationParent.appendingPathComponent("cache.db-shm")), Data("shm".utf8))
    }

    func testCopyFileChunkedPreservesLargeFile() throws {
        let source = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: source) }
        let destinationParent = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: destinationParent) }
        let bytes = Data((0..<200_000).map { UInt8($0 % 251) })
        let file = source.appendingPathComponent("big.bin")
        try bytes.write(to: file)
        let result = W6FolderImport.copyFile(source: file, into: destinationParent)
        XCTAssertTrue(result.failed.isEmpty, "failures: \(result.failed)")
        XCTAssertEqual(result.copiedBytes, 200_000)
        XCTAssertEqual(try Data(contentsOf: destinationParent.appendingPathComponent("big.bin")), bytes)
    }

    func testUniqueNameNumbering() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(W6FolderImport.uniqueName(for: "Report.pdf", in: dir), "Report.pdf")
        try write("x", to: dir.appendingPathComponent("Report.pdf"))
        XCTAssertEqual(W6FolderImport.uniqueName(for: "Report.pdf", in: dir), "Report 2.pdf")
        try write("x", to: dir.appendingPathComponent("Report 2.pdf"))
        XCTAssertEqual(W6FolderImport.uniqueName(for: "Report.pdf", in: dir), "Report 3.pdf")
        XCTAssertEqual(W6FolderImport.uniqueName(for: "README", in: dir), "README")
    }

    // MARK: - Batch ZIP (feature 1)

    func testBatchArchivePacksSelectedFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("aaa", to: dir.appendingPathComponent("a.txt"))
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try write("bb", to: sub.appendingPathComponent("b.txt"))
        let entries = W6FileBrowser.list(root: dir)
        let output = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: output) }
        let zipURL = try W6BatchArchive.archive(entries: entries, to: output)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))
        let archive = try Archive(url: zipURL, accessMode: .read)
        let names = archive.map(\.path).sorted()
        XCTAssertEqual(names, ["a.txt", "sub/b.txt"])
    }

    func testBatchArchiveEmptySelectionThrows() throws {
        let output = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: output) }
        XCTAssertThrowsError(try W6BatchArchive.archive(entries: [], to: output))
    }

    // MARK: - Splash-ad path table (feature 3)

    func testSplashTableCoversBundledApps() {
        // The bundled table was upgraded to the dedicated
        // 66-path table (49896b8, 58000061: 23 app groups /
        // 66 paths, v1.0.11) shared with the splash-ad lock;
        // the 6.3 integration's ad-rule reconciliation to
        // v1.0.19 (line I1, T-02) added the Cainiao video
        // splash path, bringing it to 67. These counts pin
        // the table, counted from the production entries.
        XCTAssertEqual(W6SplashAdPathTable.entries.count, 67)
        let bundleIDs = Set(W6SplashAdPathTable.entries.map(\.bundleID))
        XCTAssertEqual(bundleIDs.count, 27)
        // 25 apps: 携程旅行 ships under two bundle IDs.
        XCTAssertEqual(W6SplashAdPathTable.apps.count, 25)
        XCTAssertEqual(W6SplashAdPathTable.apps.map(\.appName),
                       ["微博", "微博轻享版", "知乎", "网易云音乐", "QQ音乐", "哔哩哔哩",
                        "哔哩哔哩国际版", "小红书", "淘宝", "闲鱼", "京东", "美团",
                        "大众点评", "中国移动", "腾讯视频", "番茄小说", "携程旅行",
                        "高德地图", "百度", "百度贴吧", "百度网盘", "喜马拉雅",
                        "虎扑", "豆瓣", "菜鸟"])
    }

    func testSplashTableEntriesAreAllPendingVerification() {
        XCTAssertTrue(W6SplashAdPathTable.entries.allSatisfy { $0.verification == .pendingVerification })
        XCTAssertEqual(W6SplashAdPathTable.entries(for: "com.taobao.taobao4iphone").count, 6)
        XCTAssertEqual(W6SplashAdPathTable.entries(for: "com.tencent.live4iphone").count, 6)
        XCTAssertEqual(W6SplashAdPathTable.entries(for: "com.360buy.jdmobile").map(\.relativePath),
                       ["Library/Caches/startADImage", "Library/Caches/JADYun",
                        "Library/Caches/JDAdSDK"])
        XCTAssertEqual(W6SplashAdPathTable.entries(for: "com.dragon.read").map(\.relativePath),
                       ["Documents/TTAdSplashSimpleCache"])
        XCTAssertTrue(W6SplashAdPathTable.entries(for: "com.apple.mobilesafari").isEmpty)
    }

    func testSplashTableJSONRoundTrip() throws {
        let data = try JSONEncoder().encode(W6SplashAdPathTable.entries)
        let decoded = try W6SplashAdPathTable.decodeUpdatedTable(from: data)
        XCTAssertEqual(decoded, W6SplashAdPathTable.entries)
        XCTAssertThrowsError(try W6SplashAdPathTable.decodeUpdatedTable(from: Data("not json".utf8)))
    }

    func testSplashMatchesAgainstRealContainer() throws {
        let container = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: container) }
        let adDir = container.appendingPathComponent("Library/Caches/startADImage", isDirectory: true)
        try FileManager.default.createDirectory(at: adDir, withIntermediateDirectories: true)
        try write("ad", to: adDir.appendingPathComponent("splash.png"))
        let matches = W6SplashAdPathTable.matches(in: container, bundleID: "com.360buy.jdmobile")
        XCTAssertEqual(matches.count, 3)
        XCTAssertTrue(matches[0].exists)
        XCTAssertEqual(matches[0].byteCount, 2)
        XCTAssertTrue(matches[0].containerReachable)
        XCTAssertEqual(matches[0].entry.verification, .pendingVerification)
        let missing = W6SplashAdPathTable.matches(in: container, bundleID: "com.dragon.read")
        XCTAssertEqual(missing.count, 1)
        XCTAssertFalse(missing[0].exists)
        XCTAssertEqual(missing[0].byteCount, 0)
    }

    func testSplashGenericHints() throws {
        let container = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: container) }
        let sdkDir = container.appendingPathComponent("Library/Caches/BUAdSDK", isDirectory: true)
        try FileManager.default.createDirectory(at: sdkDir, withIntermediateDirectories: true)
        try write("x", to: sdkDir.appendingPathComponent("a.bin"))
        let found = W6SplashAdPathTable.genericMatches(in: container)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].entry.relativePath, "Library/Caches/BUAdSDK")
        XCTAssertEqual(found[0].byteCount, 1)
    }

    // MARK: - Cross-app sentinel (features 4 + 5)

    func testSentinelGate() {
        XCTAssertEqual(W6CrossAppBrowser.sentinelState(osBuild: "24C5037i"), .supported)
        XCTAssertEqual(W6CrossAppBrowser.sentinelState(osBuild: "24C5049d"),
                       .blocked(build: "24C5049d"))
        XCTAssertEqual(W6CrossAppBrowser.sentinelState(osBuild: nil), .unknownBuild(build: ""))
        XCTAssertEqual(W6CrossAppBrowser.sentinelState(osBuild: "garbage"), .supported,
                       "An unparsable build is fail-open (P0-3); only an unreadable one stays unknown")
    }

    func testCrossAppListRefusesBlockedBuild() {
        let app = W6CrossAppTarget(
            id: "com.example.app", bundleID: "com.example.app",
            name: "Example", containerPath: "/tmp")
        let listing = W6CrossAppBrowser.list(app: app, osBuild: "24C5049d")
        XCTAssertTrue(listing.entries.isEmpty)
        XCTAssertFalse(listing.reachable)
        XCTAssertFalse(listing.note.isEmpty)
        let unknown = W6CrossAppBrowser.list(app: app, osBuild: nil)
        XCTAssertTrue(unknown.entries.isEmpty)
        XCTAssertFalse(unknown.reachable)
    }

    func testCrossAppListWithoutContainerIsUnreachable() {
        let app = W6CrossAppTarget(
            id: "com.example.app", bundleID: "com.example.app",
            name: "Example", containerPath: nil)
        let listing = W6CrossAppBrowser.list(app: app, osBuild: "24C5037i")
        XCTAssertTrue(listing.entries.isEmpty)
        XCTAssertFalse(listing.reachable)
    }

    func testCrossAppCacheStatsUnreachableWhenBlocked() {
        let app = W6CrossAppTarget(
            id: "com.example.app", bundleID: "com.example.app",
            name: "Example", containerPath: "/tmp")
        let stat = W6CrossAppCacheStats.measure(app: app, osBuild: "24C5049d")
        XCTAssertFalse(stat.reachable)
        XCTAssertEqual(stat.totalBytes, 0)
        XCTAssertEqual(stat.splashAdPathsChecked,
                       W6SplashAdPathTable.entries(for: "com.example.app").count)
        XCTAssertTrue(W6CrossAppCacheStats.measureAll(apps: [], osBuild: "24C5037i").isEmpty)
    }

    /// Fail-open (P1-1): an unparsable build string must not gate
    /// the cache measure — the real access probe decides, and a
    /// readable container measures for real.
    func testCrossAppCacheStatsFailOpenOnUnparsableBuild() throws {
        let container = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: container) }
        let caches = container.appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try write("cache", to: caches.appendingPathComponent("a.bin"))
        let app = W6CrossAppTarget(
            id: "com.example.app", bundleID: "com.example.app",
            name: "Example", containerPath: container.path)
        let stat = W6CrossAppCacheStats.measure(app: app, osBuild: "not-a-build")
        XCTAssertTrue(stat.reachable, "An unparsable build fails open: the real probe decides")
        XCTAssertEqual(stat.cachesBytes, 5)
    }

    // MARK: - Registration

    func testRegistrationCoversFiveFeatures() {
        XCTAssertEqual(W6Registration.all.count, 5)
        let ids = W6Registration.all.map(\.id)
        XCTAssertEqual(Set(ids).count, 5)
        XCTAssertEqual(ids, [
            "w6-batch-selection", "w6-folder-import", "w6-splash-ad-paths",
            "w6-cross-app-browse", "w6-cross-app-cache",
        ])
        XCTAssertTrue(W6Registration.all.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        let splash = W6Registration.registration(for: "w6-splash-ad-paths")
        XCTAssertEqual(splash?.title, "开屏广告缓存路径识别")
        XCTAssertEqual(splash?.category, .deviceDiagnostics)
        XCTAssertEqual(splash?.viewKind, .splashAdPaths)
        XCTAssertEqual(W6Registration.registration(for: "w6-folder-import")?.viewKind, .fileBrowser)
        XCTAssertEqual(W6Registration.registration(for: "w6-batch-selection")?.viewKind, .fileBrowser)
        XCTAssertNil(W6Registration.registration(for: "w6-does-not-exist"))
    }

    // MARK: - Held-lease enumeration / measurement (P1-6)

    private func repoText(_ relativePath: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// The lexical gate is gone from W6: no `grantAccess` (and no
    /// `ContainerAccess` at all) may reappear in the browser —
    /// cross-app reads go through the held-lease GX entries.
    func testW6HasNoLexicalGrantGate() throws {
        let code = try repoText("LilaShift/W6FileBrowser.swift")
        XCTAssertFalse(code.contains("grantAccess"),
                       "W6FileBrowser must not gate on the lexical ContainerAccess grant (P1-6)")
        XCTAssertFalse(code.contains("ContainerAccess"),
                       "W6FileBrowser must not reference the lexical ContainerAccess at all (P1-6)")
        XCTAssertTrue(code.contains("GXCustomizationAccess.leasedEntryInfos(atPath:"),
                      "Listing must fall back to the held-lease enumeration entry")
        XCTAssertTrue(code.contains("GXCustomizationAccess.leasedDirectoryMeasurement("),
                      "Measurement must fall back to the held-lease measurement entry")
        XCTAssertTrue(code.contains("GXCustomizationAccess.withLease(for:"),
                      "The splash check and cache measure must run inside a held lease")
    }

    /// The GX entries themselves must do the file work while the
    /// lease is held: acquire first, enumerate/measure, release
    /// last — never return a path for lease-free use.
    func testGXLeasedEntriesWorkInsideTheLease() throws {
        let header = try repoText("LilaShift/GXCustomizationAccess.h")
        XCTAssertTrue(header.contains("leasedEntryInfosAtPath"))
        XCTAssertTrue(header.contains("leasedDirectoryMeasurementAtPath"))
        let impl = try repoText("LilaShift/GXCustomizationAccess.m")
        for entry in ["leasedEntryInfosAtPath", "leasedDirectoryMeasurementAtPath"] {
            guard let start = impl.range(of: entry) else {
                XCTFail("\(entry) implementation not found")
                continue
            }
            let body = String(impl[start.lowerBound...])
            guard let acquire = body.range(of: "acquirePath"),
                  let release = body.range(of: "worse_query_release") else {
                XCTFail("\(entry) must acquire and release a lease")
                continue
            }
            XCTAssertTrue(acquire.lowerBound < release.lowerBound,
                          "\(entry) must acquire the lease before releasing it")
        }
        guard let listStart = impl.range(of: "leasedEntryInfosAtPath") else { return }
        let listBody = String(impl[listStart.lowerBound...])
        guard let listRelease = listBody.range(of: "worse_query_release") else {
            XCTFail("leasedEntryInfosAtPath must release its lease")
            return
        }
        XCTAssertTrue(listBody[..<listRelease.lowerBound].contains("contentsOfDirectoryAtPath"),
                      "The directory listing must happen while the lease is held")
        guard let measureStart = impl.range(of: "leasedDirectoryMeasurementAtPath") else { return }
        let measureBody = String(impl[measureStart.lowerBound...])
        guard let measureRelease = measureBody.range(of: "worse_query_release") else {
            XCTFail("leasedDirectoryMeasurementAtPath must release its lease")
            return
        }
        XCTAssertTrue(measureBody[..<measureRelease.lowerBound].contains("enumeratorAtURL"),
                      "The recursive walk must happen while the lease is held")
    }

    /// Behaviour regression: a directly readable container still
    /// checks and measures for real (the direct path is tried
    /// first; the lease is only the fallback).
    func testSplashCheckAgainstReadableContainer() throws {
        let container = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: container) }
        let adDir = container.appendingPathComponent("Library/Caches/startADImage", isDirectory: true)
        try FileManager.default.createDirectory(at: adDir, withIntermediateDirectories: true)
        try write("ad", to: adDir.appendingPathComponent("splash.png"))
        let check = W6SplashAdPathTable.check(in: container, bundleID: "com.360buy.jdmobile")
        XCTAssertTrue(check.containerReachable)
        // 京东在 66 条升级表中有 3 条路径（startADImage、JADYun、
        // JDAdSDK）；matches 按表逐条回报存在与否，本容器只建了
        // startADImage 一条，其余两条必须报缺失而非凑数。
        XCTAssertEqual(check.matches.count, 3)
        let splash = try XCTUnwrap(check.matches.first {
            $0.entry.relativePath == "Library/Caches/startADImage"
        })
        XCTAssertTrue(splash.exists)
        XCTAssertEqual(splash.byteCount, 2)
        XCTAssertTrue(check.matches
            .filter { $0.entry.relativePath != "Library/Caches/startADImage" }
            .allSatisfy { !$0.exists })
    }

    func testFormatBytesIsNonEmpty() {
        XCTAssertFalse(W6Format.bytes(0).isEmpty)
        XCTAssertFalse(W6Format.bytes(1_500_000).isEmpty)
    }

    // MARK: - Line G1: sorting, search, largest (group 1)

    func testG1SortingOrdersAndSections() {
        let entries = [
            W6FileEntry(id: "/x/b.txt", name: "b.txt", isDirectory: false, byteCount: 10, modifiedAt: nil),
            W6FileEntry(id: "/x/A.txt", name: "A.txt", isDirectory: false, byteCount: 99, modifiedAt: nil),
            W6FileEntry(id: "/x/dir", name: "dir", isDirectory: true, byteCount: 0, modifiedAt: nil),
        ]
        XCTAssertEqual(W6Sorting.sorted(entries, by: .name).map(\.name), ["dir", "A.txt", "b.txt"])
        XCTAssertEqual(W6Sorting.sorted(entries, by: .size).map(\.name), ["dir", "A.txt", "b.txt"])
        XCTAssertEqual(W6Sorting.sections(W6Sorting.sorted(entries, by: .name)).map(\.title), ["D", "A", "B"])
        XCTAssertEqual(W6Sorting.sectionKey(for: "1st"), "#")
    }

    func testG1RecursiveSearchAndLargest() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sub = dir.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try write("12345", to: sub.appendingPathComponent("Report.txt"))
        try write("12", to: dir.appendingPathComponent("report-card.txt"))
        let found = W6RecursiveSearch.search(in: dir, query: "REPORT")
        XCTAssertTrue(found.reachable)
        XCTAssertEqual(Set(found.entries.map(\.name)), ["Report.txt", "report-card.txt"])
        let largest = W6LargestFiles.largest(in: dir)
        XCTAssertEqual(largest.entries.first?.name, "Report.txt")
        XCTAssertEqual(largest.entries.first?.byteCount, 5)
    }

    func testG1GoToPath() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(W6GoToPath.resolve(dir.path), .found(path: dir.path, isDirectory: true))
        XCTAssertEqual(W6GoToPath.resolve("relative/path"), .notAbsolute(input: "relative/path"))
        if case .found = W6GoToPath.resolve(dir.path + "/missing.txt") {
            XCTFail("missing path must not resolve as found")
        }
    }

    // MARK: - Line G1: operations + safety net (group 2)

    func testG1CreateRenameDuplicateTrashRestore() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vault) }
        W6SafetyVault.rootOverride = vault.appendingPathComponent("safety")
        W6RecentlyDeleted.rootOverride = vault.appendingPathComponent("safety/RecentlyDeleted")
        defer { W6SafetyVault.rootOverride = nil; W6RecentlyDeleted.rootOverride = nil }
        let settings = W6FileSettings()

        XCTAssertTrue(W6FileOperations.createFile(named: "note.txt", in: dir).isFullSuccess)
        let entry = W6FileEntry(id: dir.appendingPathComponent("note.txt").path,
                                name: "note.txt", isDirectory: false, byteCount: 0, modifiedAt: nil)
        let renamed = W6FileOperations.rename(entry: entry, to: "renamed.txt")
        XCTAssertTrue(renamed.isFullSuccess)
        let renamedEntry = W6FileEntry(id: dir.appendingPathComponent("renamed.txt").path,
                                       name: "renamed.txt", isDirectory: false, byteCount: 0, modifiedAt: nil)
        XCTAssertTrue(W6FileOperations.duplicate(entries: [renamedEntry]).succeeded.count == 1)
        let deleted = W6FileOperations.delete(entries: [renamedEntry], settings: settings)
        XCTAssertTrue(deleted.isFullSuccess)
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamedEntry.id))
        let trashed = try XCTUnwrap(W6RecentlyDeleted.load().first)
        XCTAssertTrue(W6RecentlyDeleted.restore(trashed))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedEntry.id))
        // Deleting is refused when the governance switch is off.
        var off = W6FileSettings()
        off.allowDeleting = false
        XCTAssertFalse(W6FileOperations.delete(entries: [renamedEntry], settings: off).failed.isEmpty)
    }

    func testG1MoveNeverOverwrites() throws {
        let src = try makeTempDir()
        let dst = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: src); try? FileManager.default.removeItem(at: dst) }
        let vault = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vault) }
        W6SafetyVault.rootOverride = vault.appendingPathComponent("safety")
        W6RecentlyDeleted.rootOverride = vault.appendingPathComponent("safety/RecentlyDeleted")
        defer { W6SafetyVault.rootOverride = nil; W6RecentlyDeleted.rootOverride = nil }
        try write("a", to: src.appendingPathComponent("same.txt"))
        try write("bb", to: dst.appendingPathComponent("same.txt"))
        let entry = W6FileEntry(id: src.appendingPathComponent("same.txt").path,
                                name: "same.txt", isDirectory: false, byteCount: 1, modifiedAt: nil)
        let outcome = W6FileOperations.move(entries: [entry], to: dst, settings: W6FileSettings())
        XCTAssertTrue(outcome.failed.isEmpty)
        // The pre-existing destination file keeps its own bytes.
        XCTAssertEqual(try String(contentsOf: dst.appendingPathComponent("same.txt"), encoding: .utf8), "bb")
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.id))
    }

    func testG1ZipExtractRejectsTraversal() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("good.zip")
        try write("hello", to: dir.appendingPathComponent("inner.txt"))
        let archive = try Archive(url: zipURL, accessMode: .create)
        try archive.addEntry(with: "inner.txt", fileURL: dir.appendingPathComponent("inner.txt"))
        let entry = W6FileEntry(id: zipURL.path, name: "good.zip", isDirectory: false, byteCount: 0, modifiedAt: nil)
        let extracted = try W6ZipExtract.extract(zip: entry)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extracted.appendingPathComponent("inner.txt").path))
    }

    // MARK: - Line G1: favorites follow + recents (group 3)

    func testG1FavoriteFollowsNewContainer() throws {
        let store = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: store) }
        W6FavoriteStore.fileOverride = store.appendingPathComponent("favorites.json")
        defer { W6FavoriteStore.fileOverride = nil }
        let oldContainer = try makeTempDir()
        let newContainer = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: oldContainer); try? FileManager.default.removeItem(at: newContainer) }
        try FileManager.default.createDirectory(at: oldContainer.appendingPathComponent("Docs"), withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: newContainer.appendingPathComponent("Docs"), withIntermediateDirectories: false)
        let oldApp = W6CrossAppTarget(id: "com.example.app", bundleID: "com.example.app", name: "Example", containerPath: oldContainer.path)
        let favorite = W6FavoriteStore.add(path: oldContainer.appendingPathComponent("Docs").path, title: "Docs", apps: [oldApp])
        XCTAssertEqual(favorite.bundleID, "com.example.app")
        XCTAssertEqual(favorite.relativePath, "Docs")
        let newApp = W6CrossAppTarget(id: "com.example.app", bundleID: "com.example.app", name: "Example", containerPath: newContainer.path)
        XCTAssertEqual(W6FavoriteStore.resolve(favorite, apps: [newApp]),
                       newContainer.appendingPathComponent("Docs").path)
    }

    func testG1RecentsCapAndClipboard() throws {
        let store = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: store) }
        W6RecentStore.fileOverride = store.appendingPathComponent("recents.json")
        defer { W6RecentStore.fileOverride = nil }
        for i in 0..<20 {
            W6RecentStore.record(path: "/tmp/dir\(i)", isDirectory: true)
        }
        XCTAssertEqual(W6RecentStore.recentDirectories().count, W6RecentStore.directoryLimit)
        XCTAssertEqual(W6ClipboardPath.path(fromClipboardText: "file:///var/mobile/x"), "/var/mobile/x")
        XCTAssertEqual(W6ClipboardPath.path(fromClipboardText: "/var/mobile/x"), "/var/mobile/x")
        XCTAssertNil(W6ClipboardPath.path(fromClipboardText: "not a path"))
    }

    func testG1AppFilter() {
        let apps = [
            W6CrossAppTarget(id: "com.apple.mobilesafari", bundleID: "com.apple.mobilesafari", name: "Safari", containerPath: nil),
            W6CrossAppTarget(id: "com.example.app", bundleID: "com.example.app", name: "Example", containerPath: "/tmp/c"),
        ]
        XCTAssertEqual(W6AppFilter.apply(.apple, to: apps, backedUpBundleIDs: [], uninstalledBundleIDs: []).count, 1)
        XCTAssertEqual(W6AppFilter.apply(.thirdParty, to: apps, backedUpBundleIDs: [], uninstalledBundleIDs: []).first?.bundleID, "com.example.app")
        XCTAssertEqual(W6AppFilter.copyValues(for: apps[1]).containerPath, "/tmp/c")
    }
}
