// SPDX-License-Identifier: GPL-3.0-only
// 健康中心 (phase2-health-watch): catalog completeness, per-item
// status precedence, recovery scoring renormalization, trend and
// baseline rules, Watch source attribution, scheme assessment and
// the local export document. All pure — no device, no HealthKit
// authorization prompt in tests.
import XCTest
@testable import GestaltX

final class HealthCenterTests: XCTestCase {
    func testWatchPairingIsUnknownUntilActivationAndSurvivesSwitches() {
        func invalidRead() -> Bool { XCTFail("inactive pairing was read"); return false }
        XCTAssertEqual(WatchLinkStatus.read(supported: false, active: false, paired: invalidRead()), .unavailable)
        XCTAssertNil(WatchLinkStatus.read(supported: true, active: false, paired: invalidRead()).paired)
        XCTAssertEqual(WatchLinkStatus.read(supported: true, active: true, paired: true).paired, true)
        XCTAssertNil(WatchLinkStatus.failed.paired)
        XCTAssertEqual(WatchLinkStatus.read(supported: true, active: true, paired: false).paired, false)
    }

    func testWatchFaceImportRequiresPositivePairingAndLocalizedGuideLinks() throws {
        for state in [WatchLinkStatus.checking, .failed, .unpaired, .unavailable] {
            XCTAssertFalse(state.canImportFace)
        }
        XCTAssertTrue(WatchLinkStatus.paired.canImportFace)
        XCTAssertEqual(LilaFeatureRegistry.feature(id: "page.watchPairing")?.nameEN, "Watch Settings")
        for (language, prefix) in [("zh-Hans", "/zh-cn/"), ("zh-Hant-HK", "/zh-tw/"),
                                   ("zh-Hant-TW", "/zh-tw/"), ("en", "/")] {
            var routes = Set<String>()
            for guide in WatchSettingsGuide.allCases {
                let url = try XCTUnwrap(guide.url(for: language))
                XCTAssertEqual(url.scheme, "https")
                XCTAssertEqual(url.host, "support.apple.com")
                XCTAssertTrue(url.path.hasPrefix(prefix))
                XCTAssertTrue(routes.insert(String(url.path.dropFirst(prefix.count))).inserted)
            }
            XCTAssertEqual(routes, ["guide/watch/apd127ec93ac/watchos", "108368", "102253", "108320"])
        }
    }

    func testWatchFaceSelectionRejectsLinksDirectoriesAndWrongTypes() {
        let file = URL(fileURLWithPath: "/fixture/My.WATCHFACE")
        XCTAssertTrue(WatchFaceInput.accepted(file, regular: true, symlink: false, bytes: 12))
        XCTAssertFalse(WatchFaceInput.accepted(file, regular: false, symlink: false, bytes: 12))
        XCTAssertFalse(WatchFaceInput.accepted(file, regular: true, symlink: true, bytes: 12))
        XCTAssertFalse(WatchFaceInput.accepted(file.appendingPathExtension("zip"), regular: true, symlink: false, bytes: 12))
        for bytes in [-1, 0, 64 * 1024 * 1024 + 1] {
            XCTAssertFalse(WatchFaceInput.accepted(file, regular: true, symlink: false, bytes: bytes))
        }
    }


    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.string(forKey: LilaLanguage.storageKey)
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: LilaLanguage.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey)
        }
        super.tearDown()
    }

    func testCatalogCoversTaskListAndGroups() {
        let kinds = Set(HealthMetricKind.allCases.map(\.rawValue))
        XCTAssertEqual(kinds, [
            "steps", "distance", "activeEnergy", "exerciseMinutes", "standMinutes",
            "heartRate", "restingHeartRate", "hrv", "oxygenSaturation",
            "respiratoryRate", "sleep", "weight", "bloodPressure",
            "bloodGlucose", "workout",
        ])
        for group in HealthMetricGroup.allCases {
            XCTAssertFalse(HealthMetricKind.allCases.filter { $0.group == group }.isEmpty,
                           group.rawValue)
        }
        for kind in HealthMetricKind.allCases {
            XCTAssertFalse(kind.title.isEmpty, kind.rawValue)
            XCTAssertFalse(kind.symbol.isEmpty, kind.rawValue)
        }
    }

    func testHealthCenterResolvesOnHomeAndSearch() {
        let feature = LilaFeatureRegistry.feature(id: "page.healthCenter")
        XCTAssertNotNil(feature)
        XCTAssertEqual(feature?.auroraDestination, .official(.healthCenter))
        XCTAssertEqual(feature?.category, .home)
        // Filed in the Tools directory's device group since the
        // 2027-01-01 layout ruling; it is not a Home entry.
        XCTAssertTrue(LilaToolGroup.device.orderedIDs.contains("page.healthCenter"))
        XCTAssertTrue(LilaFeatureRegistry.search("健康")
            .contains { $0.id == "page.healthCenter" })
        XCTAssertTrue(LilaFeatureRegistry.search("HRV")
            .contains { $0.id == "page.healthCenter" })
    }

    func testStatusPrecedence() {
        // Device support wins over everything.
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: false, entitlement: true,
            requestStatus: .unnecessary, hasData: true), .unavailable)
        // Missing entitlement wins over authorization/data and is
        // never reported as available.
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: true, entitlement: false,
            requestStatus: .shouldRequest, hasData: true), .noEntitlement)
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: true, entitlement: true,
            requestStatus: .shouldRequest, hasData: nil), .needsAuthorization)
        // Unreadable entitlement blocks exactly like missing
        // (58000049 crash: probing HealthKit without the
        // entitlement raises an uncatchable NSException).
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: true, entitlement: nil,
            requestStatus: .unnecessary, hasData: true), .entitlementUnknown)
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: true, entitlement: nil,
            requestStatus: nil, hasData: nil), .entitlementUnknown)
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: true, entitlement: true,
            requestStatus: .unnecessary, hasData: false), .noDataOrDenied)
        XCTAssertEqual(HealthStatusEvaluator.status(
            healthDataAvailable: true, entitlement: true,
            requestStatus: nil, hasData: nil), .unchecked)
        XCTAssertFalse(HealthItemStatus.noDataOrDenied.label.isEmpty)
        XCTAssertFalse(HealthItemStatus.noEntitlement.label.isEmpty)
        XCTAssertFalse(HealthItemStatus.entitlementUnknown.label.isEmpty)
    }

    /// 58000049 真机闪退回归：无/无法确认健康权限时绝不调用
    /// HKHealthStore，页面打开不自动 load。
    func testAccessGateBlocksStoreWithoutConfirmedEntitlement() {
        XCTAssertFalse(HealthAccessGate.canUseStore(
            healthDataAvailable: true, entitlement: false))
        XCTAssertFalse(HealthAccessGate.canUseStore(
            healthDataAvailable: true, entitlement: nil))
        XCTAssertFalse(HealthAccessGate.canUseStore(
            healthDataAvailable: false, entitlement: true))
        XCTAssertTrue(HealthAccessGate.canUseStore(
            healthDataAvailable: true, entitlement: true))

        // Auto-load on page open: only confirmed entitlement +
        // finished authorization.
        XCTAssertFalse(HealthAccessGate.shouldAutoLoad(
            healthDataAvailable: true, entitlement: false,
            requestStatus: .unnecessary))
        XCTAssertFalse(HealthAccessGate.shouldAutoLoad(
            healthDataAvailable: true, entitlement: nil,
            requestStatus: .unnecessary))
        XCTAssertFalse(HealthAccessGate.shouldAutoLoad(
            healthDataAvailable: true, entitlement: true,
            requestStatus: .shouldRequest))
        XCTAssertFalse(HealthAccessGate.shouldAutoLoad(
            healthDataAvailable: true, entitlement: true,
            requestStatus: nil))
        XCTAssertTrue(HealthAccessGate.shouldAutoLoad(
            healthDataAvailable: true, entitlement: true,
            requestStatus: .unnecessary))

        // Background delivery needs its own confirmed entitlement.
        XCTAssertFalse(HealthAccessGate.canUseBackgroundDelivery(
            healthDataAvailable: true, entitlement: true,
            backgroundDelivery: nil))
        XCTAssertFalse(HealthAccessGate.canUseBackgroundDelivery(
            healthDataAvailable: true, entitlement: true,
            backgroundDelivery: false))
        XCTAssertFalse(HealthAccessGate.canUseBackgroundDelivery(
            healthDataAvailable: true, entitlement: nil,
            backgroundDelivery: true))
        XCTAssertTrue(HealthAccessGate.canUseBackgroundDelivery(
            healthDataAvailable: true, entitlement: true,
            backgroundDelivery: true))
    }

    func testGateTextsNameTheRealCause() {
        let exception = HealthAccessGate.exceptionText(
            name: "NSInvalidArgumentException",
            reason: "Missing com.apple.developer.healthkit entitlement")
        XCTAssertTrue(exception.contains("NSInvalidArgumentException"))
        XCTAssertTrue(exception.contains("healthkit entitlement"))
        XCTAssertFalse(HealthAccessGate.blockedText(entitlement: false).isEmpty)
        XCTAssertFalse(HealthAccessGate.blockedText(entitlement: nil).isEmpty)
        XCTAssertNotEqual(HealthAccessGate.blockedText(entitlement: false),
                          HealthAccessGate.blockedText(entitlement: nil))
    }

    func testRecoveryScoreRenormalizesAndRefusesEmpty() {
        XCTAssertNil(HealthRecoveryScorer.score(
            sleepHours: nil, hrvRatioToBaseline: nil, restingHeartRateDelta: nil))
        XCTAssertNil(HealthRecoveryScorer.score(
            sleepHours: 0, hrvRatioToBaseline: nil, restingHeartRateDelta: nil))
        // Sleep alone at 8 h is full marks for its component, not
        // dragged down by the missing components.
        let sleepOnly = HealthRecoveryScorer.score(
            sleepHours: 8, hrvRatioToBaseline: nil, restingHeartRateDelta: nil)
        XCTAssertEqual(sleepOnly?.score, 100)
        XCTAssertTrue(["恢复良好", "Well recovered"].contains(sleepOnly?.level ?? ""))
        let poor = HealthRecoveryScorer.score(
            sleepHours: 4, hrvRatioToBaseline: 0.7, restingHeartRateDelta: 10)
        XCTAssertNotNil(poor)
        XCTAssertLessThan(poor?.score ?? 100, 40)
        XCTAssertEqual(poor?.reasons.count, 3)
    }

    func testBaselineNeedsThreePriorDays() {
        XCTAssertNil(HealthRecoveryScorer.ratioToBaseline([50, 50, 60]))
        XCTAssertNil(HealthRecoveryScorer.deltaToBaseline([60, 60, 65]))
        XCTAssertEqual(HealthRecoveryScorer.ratioToBaseline([50, 50, 50, 60]) ?? 0,
                       1.2, accuracy: 0.001)
        XCTAssertEqual(HealthRecoveryScorer.deltaToBaseline([60, 62, 61, 66]) ?? 0,
                       5, accuracy: 0.001)
        // Zero (missing) days are excluded, not averaged in.
        XCTAssertEqual(HealthRecoveryScorer.ratioToBaseline([50, 0, 50, 50, 50]) ?? 0,
                       1.0, accuracy: 0.001)
    }

    func testTrendDirection() {
        XCTAssertEqual(HealthTrend.direction([100, 100]), .insufficient)
        XCTAssertEqual(HealthTrend.direction([100, 100, 120]), .up)
        XCTAssertEqual(HealthTrend.direction([100, 100, 80]), .down)
        XCTAssertEqual(HealthTrend.direction([100, 100, 101]), .flat)
    }

    func testWatchSourceAttribution() {
        XCTAssertTrue(HealthSourceAttribution.isWatchSource(
            sourceName: "Apple Watch", deviceModel: nil, bundleIdentifier: nil))
        XCTAssertTrue(HealthSourceAttribution.isWatchSource(
            sourceName: "健康", deviceModel: "Watch7,5", bundleIdentifier: nil))
        XCTAssertFalse(HealthSourceAttribution.isWatchSource(
            sourceName: "iPhone", deviceModel: "iPhone17,1",
            bundleIdentifier: "com.apple.health"))
        XCTAssertFalse(HealthSourceAttribution.isWatchSource(
            sourceName: nil, deviceModel: nil, bundleIdentifier: nil))
    }

    func testWatchSchemesHonestAboutSigningLimits() {
        let schemes = HealthWatchSchemes.all
        XCTAssertEqual(Set(schemes.map(\.id)).count, schemes.count)
        let byID = Dictionary(uniqueKeysWithValues: schemes.map { ($0.id, $0) })
        XCTAssertEqual(byID["watch.healthkitData"]?.feasibility, .available)
        XCTAssertEqual(byID["watch.app"]?.feasibility, .signingLimited)
        XCTAssertEqual(byID["watch.complication"]?.feasibility, .signingLimited)
        XCTAssertEqual(byID["ios.widget"]?.feasibility, .signingLimited)
        for scheme in schemes {
            XCTAssertFalse(scheme.detail.isEmpty, scheme.id)
        }
    }

    func testSleepStagesAndDisplayText() {
        var sleep = HealthSleepStages()
        sleep.coreMinutes = 240; sleep.deepMinutes = 90
        sleep.remMinutes = 90; sleep.awakeMinutes = 20; sleep.inBedMinutes = 460
        XCTAssertEqual(sleep.asleepMinutes, 420)
        XCTAssertEqual(sleep.asleepHours, 7, accuracy: 0.001)
        XCTAssertTrue(sleep.hasData)
        XCTAssertFalse(HealthSleepStages().hasData)

        let bp = HealthMetricValue(kind: .bloodPressure, value: 120,
                                   secondaryValue: 80)
        XCTAssertEqual(bp.displayText, "120/80 mmHg")
        XCTAssertTrue(["无数据", "No data"].contains(HealthMetricValue(kind: .steps, value: nil).displayText))
    }

    func testExportJSONCSVAndAutoBackupGate() throws {
        let snapshot = HealthSnapshot(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            metrics: [HealthMetricValue(kind: .steps, value: 8000,
                                        sourceName: "Apple Watch",
                                        isWatchSource: true)],
            sleep: HealthSleepStages(), workouts: [],
            dailySteps: [1, 2, 3], dailyHRV: [], dailyRestingHeartRate: [])
        let data = try HealthExport.jsonData(snapshot)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(HealthSnapshot.self, from: data)
        // ISO8601 round-trip keeps the payload; date precision is
        // second-level by design.
        XCTAssertEqual(decoded.metrics, snapshot.metrics)
        let csv = HealthExport.csvText(snapshot)
        XCTAssertTrue(csv.hasPrefix("kind,value,"))
        XCTAssertTrue(csv.contains("steps,8000"))
        XCTAssertTrue(csv.contains("true"))
        // Auto-backup is opt-in only.
        XCTAssertFalse(HealthExport.shouldAutoBackup(enabled: false, hasSnapshot: true))
        XCTAssertFalse(HealthExport.shouldAutoBackup(enabled: true, hasSnapshot: false))
        XCTAssertTrue(HealthExport.shouldAutoBackup(enabled: true, hasSnapshot: true))
    }

    func testDisclaimerAndBackgroundDeclaration() {
        XCTAssertTrue(HealthCopy.disclaimer.contains("不是医疗诊断") || HealthCopy.disclaimer.contains("not a medical diagnosis"))
        XCTAssertTrue(HealthCopy.disclaimer.contains("不上传") || HealthCopy.disclaimer.contains("not uploaded"))
        XCTAssertTrue(HealthCopy.backgroundSyncDeclaration.contains("background-delivery"))
        XCTAssertFalse(HealthCopy.backgroundSyncDeclaration.isEmpty)
    }
}
