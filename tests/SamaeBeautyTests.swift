// SPDX-License-Identifier: GPL-3.0-only
// Samae beautification increment: passcode keypad write path
// (backup / apply / verify / rollback / restore over a temp
// cache), whole-desktop presets (save / switch / auto-backup /
// delete over a temp SpringBoard tree), online icon-theme
// source parsing and apply planning, and registration of the
// four pages in the catalog, registry, home beauty section
// and beautify center.
import XCTest
@testable import GestaltX

final class SamaeBeautyTests: XCTestCase {

    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory
            .appendingPathComponent("SamaeBeautyTests-\(UUID().uuidString)",
                                    isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    /// A real decodable PNG (solid colour), sized like a key.
    private func png(red: CGFloat, size: CGFloat = 90) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: size, height: size), format: format).image { ctx in
            UIColor(red: red, green: 0.2, blue: 0.6, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
        return image.pngData()!
    }

    private func digits(red: CGFloat) -> [String: Data] {
        Dictionary(uniqueKeysWithValues: (0...9).map {
            (String($0), png(red: red + CGFloat($0) / 100))
        })
    }

    // MARK: Passcode filename shape

    func testPasscodeKeyNameParsing() {
        XCTAssertEqual(
            SamaePasscodeThemeStore.keyName(for: "en-1---white.png"),
            .init(digit: "1", group: "en:white"))
        XCTAssertEqual(
            SamaePasscodeThemeStore.keyName(for: "zh-Hans-2-A B C--black-bold.png"),
            .init(digit: "2", group: "zh-Hans:black-bold"))
        XCTAssertEqual(
            SamaePasscodeThemeStore.keyName(for: "other-0-+--white.png")?.digit, "0")
        // Dialer mask variants and unrelated files are never touched.
        XCTAssertNil(SamaePasscodeThemeStore.keyName(for: "en-1---mask.png"))
        XCTAssertNil(SamaePasscodeThemeStore.keyName(for: "en-1---white.jpg"))
        XCTAssertNil(SamaePasscodeThemeStore.keyName(for: "IconState.plist"))
        XCTAssertNil(SamaePasscodeThemeStore.keyName(for: "en-12---white.png"))
        XCTAssertNil(SamaePasscodeThemeStore.keyName(for: "../en-1---white.png"))
    }

    // MARK: Passcode apply / restore over a temp cache

    private func makePasscodeStore() throws
        -> (store: SamaePasscodeThemeStore, cache: String) {
        let caches = root.appendingPathComponent("Caches", isDirectory: true)
        let cache = caches.appendingPathComponent("TelephonyUI-10",
                                                  isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        for digit in 0...9 {
            let name = digit == 1 ? "en-1---white.png"
                : "en-\(digit)-X--white.png"
            try png(red: 0.1).write(to: cache.appendingPathComponent(name))
        }
        // An unrelated file in the same cache must survive.
        try Data("keep".utf8).write(
            to: cache.appendingPathComponent("notes.txt"))
        let store = SamaePasscodeThemeStore(
            io: LocalSamaeFileIO(),
            cachesRoot: caches.path,
            backupDirectory: root.appendingPathComponent("backup").path)
        return (store, cache.path)
    }

    func testPasscodeInspectApplyRestoreRoundTrip() throws {
        let (store, cache) = try makePasscodeStore()
        let snapshot = try store.inspect()
        XCTAssertTrue(snapshot.canApply, "\(snapshot.issues)")
        XCTAssertEqual(snapshot.targetCount, 10)
        XCTAssertEqual(snapshot.completeSetCount, 1)
        XCTAssertFalse(snapshot.hasBackup)

        let original = try Data(contentsOf: URL(
            fileURLWithPath: cache + "/en-1---white.png"))
        let report = try store.apply(digits: digits(red: 0.8))
        XCTAssertEqual(report.writtenCount, 10)
        XCTAssertTrue(store.hasBackup)
        let themed = try Data(contentsOf: URL(
            fileURLWithPath: cache + "/en-1---white.png"))
        XCTAssertNotEqual(themed, original)
        XCTAssertTrue(SamaePasscodeThemeStore.isValidPNG(themed))
        XCTAssertEqual(
            try String(contentsOfFile: cache + "/notes.txt", encoding: .utf8),
            "keep")

        // Re-applying must not overwrite the saved originals.
        _ = try store.apply(digits: digits(red: 0.5))
        let restored = try store.restore()
        XCTAssertEqual(restored.writtenCount, 10)
        XCTAssertTrue(restored.skippedPaths.isEmpty)
        XCTAssertEqual(
            try Data(contentsOf: URL(fileURLWithPath: cache + "/en-1---white.png")),
            original)
    }

    func testPasscodeDualLayerApplyUsesPerGroupLayer() throws {
        // Cache with both appearance groups for every digit.
        let caches = root.appendingPathComponent("CachesDual", isDirectory: true)
        let cache = caches.appendingPathComponent("TelephonyUI-10", isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        for digit in 0...9 {
            try png(red: 0.1).write(to: cache.appendingPathComponent("en-\(digit)-X--white.png"))
            try png(red: 0.2).write(to: cache.appendingPathComponent("en-\(digit)-X--black.png"))
        }
        let store = SamaePasscodeThemeStore(
            io: LocalSamaeFileIO(), cachesRoot: caches.path,
            backupDirectory: root.appendingPathComponent("backupDual").path)
        let layers = SamaePasscodeThemeStore.DualLayerDigits(
            light: digits(red: 0.4), dark: digits(red: 0.9))
        let report = try store.applyDualLayer(layers)
        XCTAssertEqual(report.writtenCount, 20)
        // White group got the dark layer, black group the light.
        let white1 = try Data(contentsOf: cache.appendingPathComponent("en-1-X--white.png"))
        let black1 = try Data(contentsOf: cache.appendingPathComponent("en-1-X--black.png"))
        XCTAssertNotEqual(white1, black1)
        // Incomplete layer refused, nothing written.
        var partial = layers
        partial.dark.removeValue(forKey: "3")
        XCTAssertThrowsError(try store.applyDualLayer(partial))
    }

    func testPasscodeApplyRefusesIncompleteSetAndMissingCache() throws {
        let (store, _) = try makePasscodeStore()
        var partial = digits(red: 0.8)
        partial.removeValue(forKey: "7")
        XCTAssertThrowsError(try store.apply(digits: partial))
        XCTAssertFalse(store.hasBackup, "refused apply must not write a backup")

        let empty = SamaePasscodeThemeStore(
            io: LocalSamaeFileIO(),
            cachesRoot: root.appendingPathComponent("no-caches").path,
            backupDirectory: root.appendingPathComponent("backup2").path)
        let snapshot = try empty.inspect()
        XCTAssertFalse(snapshot.canApply)
        XCTAssertFalse(snapshot.issues.isEmpty)
        XCTAssertThrowsError(try empty.apply(digits: digits(red: 0.8)))
        XCTAssertThrowsError(try empty.restore())
    }

    func testPasscodeIncompleteCacheSetIsNotApplied() throws {
        let caches = root.appendingPathComponent("Caches", isDirectory: true)
        let cache = caches.appendingPathComponent("TelephonyUI-9",
                                                  isDirectory: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        for digit in 0...8 {  // 9 missing: incomplete set
            try png(red: 0.1).write(
                to: cache.appendingPathComponent("en-\(digit)-X--white.png"))
        }
        let store = SamaePasscodeThemeStore(
            io: LocalSamaeFileIO(), cachesRoot: caches.path,
            backupDirectory: root.appendingPathComponent("backup").path)
        let snapshot = try store.inspect()
        XCTAssertFalse(snapshot.canApply)
        XCTAssertThrowsError(try store.apply(digits: digits(red: 0.8)))
    }

    // MARK: Whole-desktop presets over a temp tree

    private struct PresetTree {
        var store: SamaeHomePresetStore
        var springBoard: URL
        var webClips: URL
        var iconTheme: URL
    }

    private func layoutData(marker: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["iconLists": [[marker]], "buttonBar": [String]()],
            format: .binary, options: 0)
    }

    private func makePresetTree() throws -> PresetTree {
        let springBoard = root.appendingPathComponent("SpringBoard",
                                                      isDirectory: true)
        let webClips = root.appendingPathComponent("WebClips",
                                                   isDirectory: true)
        let iconTheme = springBoard.appendingPathComponent(
            ".facet-icontheme", isDirectory: true)
        for dir in [springBoard, webClips, iconTheme] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try layoutData(marker: "com.example.original").write(
            to: springBoard.appendingPathComponent("IconState.plist"))
        let store = SamaeHomePresetStore(
            io: LocalSamaeFileIO(),
            springBoardDirectory: springBoard.path,
            webClipsDirectory: webClips.path,
            iconThemeDirectory: iconTheme.path,
            presetsDirectory: springBoard
                .appendingPathComponent(".samae-presets").path)
        return PresetTree(store: store, springBoard: springBoard,
                          webClips: webClips, iconTheme: iconTheme)
    }

    /// Put one themed icon + themed layout live, as
    /// IconThemeStore.apply would have left them.
    private func installThemedDesktop(_ tree: PresetTree,
                                      webclipID: String) throws {
        let clip = tree.webClips.appendingPathComponent(
            webclipID + ".webclip", isDirectory: true)
        try fm.createDirectory(at: clip, withIntermediateDirectories: true)
        try png(red: 0.9).write(to: clip.appendingPathComponent("icon.png"))
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["ApplicationBundleIdentifier": "com.example.app",
                               "Title": "Example"],
            format: .binary, options: 0)
        try info.write(to: clip.appendingPathComponent("Info.plist"))
        let record = ThemedIconRecord(
            id: UUID(), bundleID: "com.example.app", webclipID: webclipID,
            title: "Example", hideOriginal: true, createdAt: Date())
        try JSONEncoder().encode([record]).write(
            to: tree.iconTheme.appendingPathComponent("records.json"))
        try layoutData(marker: webclipID).write(
            to: tree.springBoard.appendingPathComponent("IconState.plist"))
    }

    func testPresetSaveSwitchBackAndDelete() throws {
        let tree = try makePresetTree()
        let originalLayout = try Data(contentsOf: tree.springBoard
            .appendingPathComponent("IconState.plist"))
        // Save the plain desktop, then theme it and save again.
        let plain = try tree.store.savePreset(name: "原桌面")
        XCTAssertEqual(plain.iconCount, 0)
        try installThemedDesktop(tree, webclipID: "ABC123")
        let themedLayout = try Data(contentsOf: tree.springBoard
            .appendingPathComponent("IconState.plist"))
        let themed = try tree.store.savePreset(name: "主题桌面")
        XCTAssertEqual(themed.iconCount, 1)
        XCTAssertEqual(try tree.store.listPresets().count, 2)

        // Simulate restore-all: clip deleted, records emptied,
        // layout back to plain. Switching to the themed preset
        // must bring clip + records + layout back together.
        try fm.removeItem(at: tree.webClips
            .appendingPathComponent("ABC123.webclip"))
        try JSONEncoder().encode([ThemedIconRecord]()).write(
            to: tree.iconTheme.appendingPathComponent("records.json"))
        try layoutData(marker: "com.example.original").write(
            to: tree.springBoard.appendingPathComponent("IconState.plist"))

        let report = try tree.store.switchToPreset(themed)
        XCTAssertEqual(report.restoredIconCount, 1)
        XCTAssertTrue(fm.fileExists(atPath: tree.webClips
            .appendingPathComponent("ABC123.webclip/icon.png").path))
        let liveLayout = try Data(contentsOf: tree.springBoard
            .appendingPathComponent("IconState.plist"))
        XCTAssertEqual(liveLayout, themedLayout)
        let liveRecords = try JSONDecoder().decode(
            [ThemedIconRecord].self,
            from: Data(contentsOf: tree.iconTheme
                .appendingPathComponent("records.json")))
        XCTAssertEqual(liveRecords.map(\.webclipID), ["ABC123"])
        // The pre-switch desktop was auto-saved.
        let afterSwitch = try tree.store.listPresets()
        XCTAssertEqual(afterSwitch.count, 3)
        XCTAssertTrue(afterSwitch.contains { $0.automatic })

        // Switching back to plain removes the themed clip.
        _ = try tree.store.switchToPreset(plain)
        XCTAssertFalse(fm.fileExists(atPath: tree.webClips
            .appendingPathComponent("ABC123.webclip").path))
        XCTAssertEqual(
            try Data(contentsOf: tree.springBoard
                .appendingPathComponent("IconState.plist")),
            originalLayout)

        try tree.store.deletePreset(themed)
        XCTAssertFalse(try tree.store.listPresets()
            .contains { $0.id == themed.id })
    }

    func testPresetNameAndWebclipValidation() {
        XCTAssertThrowsError(try SamaeHomePresetStore.cleanName("  "))
        XCTAssertThrowsError(try SamaeHomePresetStore.cleanName("a/b"))
        XCTAssertEqual(try? SamaeHomePresetStore.cleanName(" 浅紫 "), "浅紫")
        XCTAssertTrue(SamaeHomePresetStore.isValidWebclipID("ABC123"))
        XCTAssertFalse(SamaeHomePresetStore.isValidWebclipID("../escape"))
        XCTAssertFalse(SamaeHomePresetStore.isValidWebclipID(""))
    }

    // MARK: Online icon-theme source

    func testRepoURLValidation() throws {
        XCTAssertNoThrow(try SamaeIconThemeRepo.validatedSourceURL(
            SamaeIconThemeRepo.defaultRepoURL))
        XCTAssertThrowsError(try SamaeIconThemeRepo.validatedSourceURL(
            "http://example.com/themes.json"))
        XCTAssertThrowsError(try SamaeIconThemeRepo.validatedSourceURL(
            "https://user:pass@example.com/themes.json"))
        XCTAssertThrowsError(try SamaeIconThemeRepo.validatedSourceURL("not a url"))
        let base = URL(string: "https://example.com/repo/icon-themes.json")!
            .deletingLastPathComponent()
        XCTAssertEqual(
            SamaeIconThemeRepo.absoluteURL("themes/a.zip", base: base)?
                .absoluteString,
            "https://example.com/repo/themes/a.zip")
        XCTAssertNil(SamaeIconThemeRepo.absoluteURL(
            "http://example.com/a.zip", base: base))
    }

    func testRepoDecodeAndAuthorCredit() throws {
        let json = """
        [{"name":"Lavender","description":"soft","url":"lavender.zip",
          "preview":"lavender.png","version":"1.0",
          "contact":{"Twitter":"someone","GitHub":"someone-gh"}},
         {"name":"","url":"skip.zip"}]
        """
        let entries = try SamaeIconThemeRepo.decodeRepo(Data(json.utf8))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.authorCredit, "@someone")
        XCTAssertThrowsError(try SamaeIconThemeRepo.decodeRepo(
            Data("{\"not\":\"a list\"}".utf8)))
    }

    func testIconFileNameBundleID() {
        XCTAssertEqual(
            SamaeIconThemeRepo.bundleID(fromIconFileName: "com.tencent.xin.png"),
            "com.tencent.xin")
        XCTAssertEqual(
            SamaeIconThemeRepo.bundleID(fromIconFileName: "com.tencent.xin@3x.png"),
            "com.tencent.xin")
        XCTAssertEqual(
            SamaeIconThemeRepo.bundleID(fromIconFileName: "com.tencent.xin-large.png"),
            "com.tencent.xin")
        XCTAssertNil(SamaeIconThemeRepo.bundleID(fromIconFileName: "icon.png"))
        XCTAssertNil(SamaeIconThemeRepo.bundleID(fromIconFileName: "com.tencent.xin.jpg"))
        XCTAssertNil(SamaeIconThemeRepo.bundleID(fromIconFileName: "../com.evil.app.png"))
    }

    func testApplyPlanFiltersInstalledAndLiveIcons() {
        let icons = [
            SamaeImportedIcon(bundleID: "com.example.app", title: "A", png: Data()),
            SamaeImportedIcon(bundleID: "com.not.installed", title: "B", png: Data()),
            SamaeImportedIcon(bundleID: "com.apple.mobiletimer", title: "Clock", png: Data()),
            SamaeImportedIcon(bundleID: "com.apple.mobilecal", title: "Calendar", png: Data()),
        ]
        let planned = SamaeIconThemeRepo.plan(
            icons: icons,
            installedBundleIDs: ["com.example.app", "com.apple.mobiletimer",
                                 "com.apple.mobilecal"])
        XCTAssertEqual(planned.targets.map(\.bundleID), ["com.example.app"])
        XCTAssertEqual(planned.skippedNotInstalled, 1)
        XCTAssertEqual(planned.skippedExcluded, 2)
    }

    func testIconSkipSwitchesComposeExclusionSet() {
        XCTAssertEqual(
            SamaeIconThemeRepo.excludedBundleIDs(skipClock: true, skipCalendar: false),
            ["com.apple.mobiletimer"])
        XCTAssertEqual(
            SamaeIconThemeRepo.excludedBundleIDs(skipClock: false, skipCalendar: true),
            ["com.apple.mobilecal"])
        XCTAssertTrue(SamaeIconThemeRepo.excludedBundleIDs(
            skipClock: false, skipCalendar: false).isEmpty)
        // With only the Calendar switch on, the Clock is themed.
        let icons = [
            SamaeImportedIcon(bundleID: "com.apple.mobiletimer", title: "Clock", png: Data()),
            SamaeImportedIcon(bundleID: "com.apple.mobilecal", title: "Calendar", png: Data()),
        ]
        let planned = SamaeIconThemeRepo.plan(
            icons: icons,
            installedBundleIDs: ["com.apple.mobiletimer", "com.apple.mobilecal"],
            excludedBundleIDs: SamaeIconThemeRepo.excludedBundleIDs(
                skipClock: false, skipCalendar: true))
        XCTAssertEqual(planned.targets.map(\.bundleID), ["com.apple.mobiletimer"])
        XCTAssertEqual(planned.skippedExcluded, 1)
    }

    func testPasscodeDualLayerClassification() {
        let plain = png(red: 0.3)
        let bold = png(red: 0.8)
        let layers = SamaePasscodeThemeStore.classifyDualLayer(files: [
            (name: "en-1---black.png", data: plain),
            (name: "en-1---black-bold.png", data: bold),
            (name: "en-1---white.png", data: bold),
            (name: "en-2-A B C--white.png", data: plain),
            (name: "en-2-A B C--mask.png", data: plain),
        ])
        XCTAssertEqual(layers.light["1"], plain)
        XCTAssertEqual(layers.dark["1"], bold)
        XCTAssertEqual(layers.dark["2"], plain)
        XCTAssertNil(layers.light["2"])
    }

    // MARK: Registration

    func testFourPagesRegisteredEverywhere() {
        let expected: [(String, AuroraDestination)] = [
            ("page.passcodeTheme", .official(.passcodeTheme)),
            ("page.dialerTheme", .official(.dialerTheme)),
            ("page.homePreset", .official(.homePreset)),
            ("page.iconThemeRepo", .official(.iconThemeRepo)),
        ]
        // The four pages are filed in the Tools directory's
        // personalization group since the 2027-01-01 layout
        // ruling retired the Home beauty section.
        let beautyIDs = LilaToolGroup.personalization.orderedIDs
        for (id, destination) in expected {
            let feature = LilaFeatureRegistry.feature(id: id)
            XCTAssertNotNil(feature, id)
            XCTAssertEqual(feature?.auroraDestination, destination, id)
            XCTAssertEqual(feature?.category, .home, id)
            XCTAssertTrue(beautyIDs.contains(id),
                          "\(id) must sit in the tools personalization group")
            XCTAssertTrue(
                LilaFeatureRegistry.search(id).contains { $0.id == id }, id)
        }
        let beautifyTargets = Set(BeautifyCatalog.allEntries.map(\.targetID))
        for (id, _) in expected {
            XCTAssertTrue(beautifyTargets.contains(id),
                          "\(id) must appear in the beautify center")
        }
    }

    func testDialerEntryDoesNotBadgeAsNeedingToken() {
        // The dialer writes through the container lease, not the
        // blobswap token channel.
        let entry = BeautifyCatalog.allEntries
            .first { $0.id == "beauty.dialerTheme" }!
        let environment = BeautifyEnvironment(
            osBuild: "24B83", dynamicIsland: true, alwaysOn: true,
            maximumRefreshRate: 120, tokenReady: false, directChannel: false)
        XCTAssertEqual(
            BeautifyEvaluator.availability(for: entry, in: environment),
            .available)
        let passcode = BeautifyCatalog.allEntries
            .first { $0.id == "beauty.passcodeTheme" }!
        guard case .needsToken = BeautifyEvaluator.availability(
            for: passcode, in: environment) else {
            return XCTFail("passcode theme without token must badge 需令牌")
        }
    }
}
