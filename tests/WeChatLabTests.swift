// SPDX-License-Identifier: GPL-3.0-only
// Tests for WeChat Lab: built-in manifest shape, config
// import/export partitioning, multi-key engine round trip, and
// home/registry wiring. Device writes stay unverified until a
// real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class WeChatLabTests: XCTestCase {
    func testBuiltInManifestIsValidAndGrouped() {
        XCTAssertEqual(WeChatLabCatalog.features.count, 34)
        XCTAssertEqual(WeChatLabCatalog.categories.count, 5)
        XCTAssertEqual(WeChatLabCatalog.validate(WeChatLabCatalog.features), [])
        for category in WeChatLabCatalog.categories {
            XCTAssertFalse(WeChatLabCatalog.features(in: category.id).isEmpty,
                           category.id)
        }
        // Liquid glass is the same switch as the App Glass page.
        let glass = WeChatLabCatalog.feature(id: "clicfg_ios26_redesign_enabled")
        XCTAssertEqual(glass?.keys.first?.key, WeChatExptEngine.liquidGlassKey)
        XCTAssertEqual(glass?.keys.first?.value, "1")
        // A known multi-key feature keeps both keys.
        let moments = WeChatLabCatalog.feature(id: "moments_flutter_user_page")
        XCTAssertEqual(moments?.keys.count, 2)
    }

    func testConfigRoundTripJSONAndBase64() throws {
        let config = WeChatLabConfig(enabledFeatureIDs: [
            "clicfg_main_frame_menu_search_entry", "unknown_switch_xyz",
        ])
        let fromJSON = try WeChatLabConfig.decode(
            String(decoding: try config.encodedJSON(), as: UTF8.self))
        XCTAssertEqual(fromJSON, config)
        let fromBase64 = try WeChatLabConfig.decode(try config.encodedBase64())
        XCTAssertEqual(fromBase64, config)
        let (known, unknown) = config.partitioned()
        XCTAssertEqual(known.map(\.id), ["clicfg_main_frame_menu_search_entry"])
        XCTAssertEqual(unknown, ["unknown_switch_xyz"])
        XCTAssertThrowsError(try WeChatLabConfig.decode("not a config!!"))
    }

    func testMultiKeyFeatureEngineRoundTrip() throws {
        let feature = try XCTUnwrap(
            WeChatLabCatalog.feature(id: "moments_flutter_user_page"))
        var keyData = WeChatExptEngine.encodeContainer(.init(pairs: [], hasHeader: true))
        var itemData = WeChatExptEngine.encodeContainer(.init(pairs: [], hasHeader: true))
        for entry in feature.keys {
            let outcome = try WeChatExptEngine.write(
                key: entry.key, value: entry.value, keyData: keyData, itemData: itemData)
            keyData = outcome.keyData
            itemData = outcome.itemData
        }
        for entry in feature.keys {
            let state = try WeChatExptEngine.state(
                key: entry.key, keyData: keyData, itemData: itemData)
            XCTAssertTrue(state.exists)
            XCTAssertEqual(state.value, entry.value)
        }
        // Restore with no prior state removes both keys.
        for entry in feature.keys {
            let outcome = try WeChatExptEngine.restore(
                key: entry.key, exptId: nil, itemBytes: nil,
                keyData: keyData, itemData: itemData)
            keyData = outcome.keyData
            itemData = outcome.itemData
        }
        for entry in feature.keys {
            let state = try WeChatExptEngine.state(
                key: entry.key, keyData: keyData, itemData: itemData)
            XCTAssertFalse(state.exists)
        }
    }

    func testHomeAndRegistryWiring() {
        // Filed in the Tools directory's apps group since the
        // 2027-01-01 layout ruling; it is not a Home entry.
        XCTAssertTrue(LilaToolGroup.apps.orderedIDs.contains("page.wechatLab"))
        XCTAssertNotNil(AuroraDestination.resolve("page.wechatLab"))
        XCTAssertTrue(FeatureCatalog.pageItems.contains { $0.id == "page.wechatLab" })
        XCTAssertFalse(LilaFeatureRegistry.search("微信实验室").isEmpty)
    }
}

final class AppGlassBatchTests: XCTestCase {
    func testUnfinishedReadCannotStartDuplicateOrOverlapRestore() {
        let gate = AppGlassReadSlots()
        XCTAssertTrue(gate.claim("one"))
        XCTAssertFalse(gate.claim("one"))
        XCTAssertFalse(gate.beginExclusive())
        XCTAssertTrue(gate.claim("two"))
        XCTAssertTrue(gate.claim("three"))
        XCTAssertFalse(gate.claim("four"))
        ["one", "two", "three"].forEach { gate.finish($0) }
        XCTAssertTrue(gate.beginExclusive())
        XCTAssertFalse(gate.claim("one"))
        XCTAssertFalse(gate.beginExclusive())
        gate.endExclusive()
        XCTAssertTrue(gate.claim("one"))
        XCTAssertTrue(AppGlassBatch.restoreAll(allowedIDs: []).isEmpty)
        XCTAssertFalse(AppGlassBatchEntry(targetID: "one", status: nil, errorMessage: nil).succeeded)
    }

    func testSixthReadTimeoutDoesNotDiscardNextResult() async throws {
        let gate = AppGlassReadSlots()
        let targets = Array(AppGlassBatch.targets.prefix(7))
        let slow = try XCTUnwrap(targets.dropFirst(5).first)
        let latch = DispatchSemaphore(value: 0)
        defer { latch.signal() }
        var results = [AppGlassBatchEntry]()
        for target in targets {
            let reading = await AppGlassBatch.readEntry(target, seconds: target.id == slow.id ? 0.1 : 2,
                                                        limiter: gate) { app in
                if app.id == slow.id { _ = latch.wait(timeout: .now() + 5) }
                return AppGlassStatus(accounts: [])
            }
            results.append(reading)
        }
        XCTAssertEqual(results.filter(\.failed).map(\.targetID), [slow.id])
        XCTAssertEqual(results.filter(\.succeeded).count, 6)
        XCTAssertTrue(try XCTUnwrap(results.last).succeeded)
        XCTAssertNil(results[5].status)
    }

    func testWedgedReadSlotsExpireSoLaterChecksRecover() async {
        let gate = AppGlassReadSlots(lease: 0.2)
        XCTAssertNotNil(gate.claimToken("stuck"))
        XCTAssertNotNil(gate.claimToken("two"))
        XCTAssertNotNil(gate.claimToken("three"))
        XCTAssertNil(gate.claimToken("four"))
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotNil(gate.claimToken("four"))
    }

    func testLateFinishCannotReleaseReclaimedSlot() async {
        let gate = AppGlassReadSlots(lease: 0.05)
        let first = gate.claimToken("app")
        XCTAssertNotNil(first)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let second = gate.claimToken("app")
        XCTAssertNotNil(second)
        gate.finish("app", token: first ?? UUID())
        XCTAssertNil(gate.claimToken("app"))
        gate.finish("app", token: second ?? UUID())
        XCTAssertNotNil(gate.claimToken("app"))
    }

    func testBatchTargetsExcludeUnavailableDouyin() {
        // Since 60000033 Douyin is .unavailable (its tab-bar glass
        // is assigned per account by Douyin's servers; local writes
        // were proven ineffective on multiple devices), so batch
        // check/restore must skip it.
        let ids = AppGlassBatch.targets.map(\.id)
        XCTAssertEqual(AppGlassCatalog.douyin.support, .unavailable)
        XCTAssertFalse(ids.contains(AppGlassCatalog.douyin.id))
        XCTAssertEqual(ids, ["wechat", "tiktok", "qq", "taobao",
                             "jd", "xhs", "bilibili", "bilibiliIntl", "weibo",
                             "x", "wecom", "dianping", "facebook", "instagram",
                             "messenger", "youtube"])
    }

    func testSummaryLinesReportPerApp() {
        let entries = [
            AppGlassBatchEntry(
                targetID: "wechat",
                status: AppGlassStatus(accounts: [
                    AppGlassAccountStatus(id: "a", isOn: true, value: "1",
                                          locked: false, hasBackup: true),
                ]),
                errorMessage: nil),
            AppGlassBatchEntry(targetID: "qq", status: nil,
                               errorMessage: nil, skipped: true),
        ]
        let lines = AppGlassBatch.summaryLines(entries) { $0 }
        // One line per app plus the totals line (60000026):
        // a skip is reported as a skip, never dressed as an
        // error, and the totals keep a partial batch from
        // reading as all-success.
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].hasPrefix("wechat: "))
        XCTAssertEqual(lines[1], "qq: No backup; skipped.")
        XCTAssertEqual(lines[2], "Total: 2 · ok 1 · skipped 1 · failed 0")
    }
}

final class BatteryAdapterAndHistoryTests: XCTestCase {
    func testParserAdapterAndProfiles() {
        let adapter: [String: Any] = [
            "Name": "USB-C Power Adapter", "Manufacturer": "Apple",
            "Watts": 30, "Voltage": 15000, "Current": 2000,
            "UsbHvcHvcIndex": 2,
            "UsbHvcMenu": [
                ["Index": 1, "MaxVoltage": 5000, "MaxCurrent": 3000],
                ["Index": 2, "MaxVoltage": 15000, "MaxCurrent": 2000],
                ["Index": 3, "MaxVoltage": 65535, "MaxCurrent": 65535],
            ],
        ]
        let source: [String: Any] = [
            "Current Capacity": 80, "Is Charging": true,
            "Power Source State": "AC Power", "Time to Full Charge": 42,
        ]
        let reading = BatteryPowerParser.parse(adapter: adapter, powerSource: source)
        XCTAssertEqual(reading.percent, 80)
        XCTAssertTrue(reading.isCharging)
        XCTAssertTrue(reading.externalConnected)
        XCTAssertEqual(reading.timeRemainingMinutes, 42)
        XCTAssertEqual(reading.adapterRatedWatts, 30)
        XCTAssertEqual(reading.adapterCeilingWatts, 30)
        XCTAssertEqual(reading.profiles.count, 2) // 0xFFFF placeholder dropped
        XCTAssertEqual(reading.negotiatedProfile?.index, 2)
        XCTAssertEqual(reading.negotiatedProfile?.watts, 30)
    }

    func testParserMissingDataStaysNil() {
        let reading = BatteryPowerParser.parse(adapter: nil, powerSource: nil)
        XCTAssertNil(reading.percent)
        XCTAssertNil(reading.adapterRatedWatts)
        XCTAssertTrue(reading.profiles.isEmpty)
        XCTAssertFalse(reading.externalConnected)
    }

    func testHistoryEnergyAndPlausibility() {
        var history = BatteryPowerHistory()
        var reading = BatteryPowerReading()
        reading.cellPowerWatts = 10
        history.append(reading, at: Date(timeIntervalSince1970: 0))
        history.append(reading, at: Date(timeIntervalSince1970: 3600))
        // Gap >= 600s is skipped by the trapezoid, so use a
        // dense pair for the energy assertion instead.
        var dense = BatteryPowerHistory()
        dense.append(reading, at: Date(timeIntervalSince1970: 0))
        dense.append(reading, at: Date(timeIntervalSince1970: 360))
        XCTAssertEqual(dense.energyWattHours ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(dense.averageWatts, 10)
        reading.cellPowerWatts = 500
        dense.append(reading, at: Date(timeIntervalSince1970: 420))
        XCTAssertEqual(dense.samples.count, 2) // implausible dropped
        XCTAssertEqual(history.samples.count, 2)
    }

    func testBatteryPowerWiring() {
        // Battery power left the Home sections with the
        // 2027-01-01 layout ruling; it is filed in the Tools
        // directory's device group.
        XCTAssertTrue(LilaToolGroup.device.orderedIDs.contains("page.batteryPower"))
        XCTAssertNotNil(AuroraDestination.resolve("page.batteryPower"))
    }
}

final class CustomCallToneTests: XCTestCase {
    func testPeaksBucketing() {
        XCTAssertEqual(CustomCallTone.peaks(samples: []), [])
        let peaks = CustomCallTone.peaks(
            samples: [0, 0.5, -1, 0.25, 0, 0, 2, 0], buckets: 4)
        XCTAssertEqual(peaks.count, 4)
        XCTAssertEqual(peaks[0], 0.5)
        XCTAssertEqual(peaks[1], 1)
        XCTAssertEqual(peaks[3], 1) // clamped
    }
}

final class WallpaperCatalogTests: XCTestCase {
    func testScanFixtureTree() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("posterboard-\(UUID().uuidString)")
        let descriptor = root.appendingPathComponent(
            "Library/Application Support/PRBPosterExtensionDataStore/1/Extensions/"
            + "com.apple.WallpaperKit.CollectionsPoster/descriptors/ABC-123")
        try fm.createDirectory(at: descriptor, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data("48291".utf8).write(to: descriptor.appendingPathComponent(
            "com.apple.posterkit.provider.descriptor.identifier"))
        try Data(repeating: 1, count: 100).write(
            to: descriptor.appendingPathComponent("Wallpaper.plist"))
        let entries = try InstalledWallpaperInventory.scan(root: root)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.descriptorID, "48291")
        XCTAssertEqual(entries.first?.fileCount, 2)
        XCTAssertEqual(entries.first?.byteCount, 105)
    }

    func testScanCollectsGalleryAssetsFromNewestVersion() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("posterboard-gallery-\(UUID().uuidString)")
        let descriptor = root.appendingPathComponent(
            "Library/Application Support/PRBPosterExtensionDataStore/1/Extensions/"
            + "com.apple.WallpaperKit.CollectionsPoster/descriptors/XYZ-9")
        let v1 = descriptor.appendingPathComponent("versions/1")
        let v3 = descriptor.appendingPathComponent("versions/3")
        try fm.createDirectory(at: v1, withIntermediateDirectories: true)
        try fm.createDirectory(at: v3, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data(repeating: 1, count: 10).write(
            to: v1.appendingPathComponent("Original.heic"))
        try Data(repeating: 2, count: 20).write(
            to: v3.appendingPathComponent("Original.heic"))
        try Data(repeating: 3, count: 30).write(
            to: v3.appendingPathComponent("portrait-layer_background.HEIC"))
        try Data(repeating: 4, count: 40).write(
            to: descriptor.appendingPathComponent("abc-lock.atx"))
        try Data(repeating: 5, count: 50).write(
            to: descriptor.appendingPathComponent("abc-home.atx"))
        let entries = try InstalledWallpaperInventory.scan(root: root)
        XCTAssertEqual(entries.count, 1)
        let assets = entries[0].assets
        XCTAssertEqual(assets.map(\.kind),
                       [.homeSnapshot, .lockSnapshot, .original, .portraitBackground])
        let original = assets.first { $0.kind == .original }
        XCTAssertEqual(original?.relativePath, "versions/3/Original.heic")
        XCTAssertEqual(original?.byteCount, 20)
        XCTAssertEqual(assets.count, 4)
        // Asset bytes read back through the inventory.
        let data = try InstalledWallpaperInventory.assetData(
            entry: entries[0], asset: original!)
        XCTAssertEqual(data.count, 20)
    }

    func testCatalogDecodeFiltersNonHTTPS() throws {
        let json = Data("""
        [{"name":"A","url":"https://example.com/a.tendies","author":"x"},
         {"name":"B","url":"http://example.com/b.tendies"},
         {"name":"","url":"https://example.com/c.tendies"}]
        """.utf8)
        let entries = try WallpaperCatalogSource.decodeCatalog(json)
        XCTAssertEqual(entries.map(\.name), ["A"])
        XCTAssertThrowsError(
            try WallpaperCatalogSource.validatedSourceURL("http://example.com/x.json"))
        XCTAssertThrowsError(
            try WallpaperCatalogSource.validatedSourceURL("https://u:p@example.com/x.json"))
        XCTAssertNoThrow(
            try WallpaperCatalogSource.validatedSourceURL("https://example.com/x.json"))
    }

    func testWallpaperCatalogWiring() {
        // Filed in the Tools directory's creative group since
        // the 2027-01-01 layout ruling; it is not a Home entry.
        XCTAssertTrue(LilaToolGroup.creative.orderedIDs.contains("page.wallpaperCatalog"))
        XCTAssertNotNil(AuroraDestination.resolve("page.wallpaperCatalog"))
    }
}

final class ChargingRateTests: XCTestCase {
    func testRealWattsPreferred() {
        var reading = BatteryPowerReading()
        reading.cellPowerWatts = 18.5
        XCTAssertEqual(ChargingRate.source(reading: reading, history: BatteryPowerHistory()),
                       .realWatts(18.5))
    }
    func testEstimateLabelledWhenNoSensor() {
        var history = BatteryPowerHistory()
        var a = BatteryPowerReading(); a.cellPowerWatts = 1; a.percent = 50
        var b = BatteryPowerReading(); b.cellPowerWatts = 1; b.percent = 52
        let start = Date()
        history.append(a, at: start)
        history.append(b, at: start.addingTimeInterval(600))
        var reading = BatteryPowerReading(); reading.percent = 52
        XCTAssertEqual(ChargingRate.source(reading: reading, history: history),
                       .estimatePercentPerHour(12))
    }
    func testUnavailableWithoutSensorOrSamples() {
        XCTAssertEqual(ChargingRate.source(reading: BatteryPowerReading(),
                                           history: BatteryPowerHistory()),
                       .unavailable)
    }
}
