// SPDX-License-Identifier: GPL-3.0-only
// 美化中心 (58000049): six-group catalog integrity, the pure
// availability evaluator (可用 / 需令牌 / 设备不支持 / 系统封堵
// precedence), stable available-first sorting, hardware knowledge
// tables, and the global-refresh three-mode parameters.
import XCTest
@testable import GestaltX

final class BeautifyCenterTests: XCTestCase {

    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        // Reason/label assertions check the Simplified Chinese
        // copy; CI runners default to English, so pin zh-Hans.
        savedLanguage = UserDefaults.standard.string(forKey: LilaLanguage.storageKey)
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: LilaLanguage.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey)
        }
        super.tearDown()
    }

    // MARK: Catalog integrity

    func testGlassNotReportedBlockedBeforeProbeCompletes() {
        var probe = BeautifyProbe()
        let glass = entry("beauty.appGlass")
        XCTAssertFalse(probe.showsVerdict(for: glass))
        probe.modelName = "Test"
        XCTAssertTrue(probe.showsVerdict(for: glass))
    }

    func testFrameRateHintStopsForSystemPressureOrInactiveUI() {
        XCTAssertTrue(RefreshRateHint.permitsHint(active: true, maxFPS: 120, lowPower: false, thermal: .nominal))
        XCTAssertFalse(RefreshRateHint.permitsHint(active: true, maxFPS: 60, lowPower: false, thermal: .nominal))
        XCTAssertFalse(RefreshRateHint.permitsHint(active: false, maxFPS: 120, lowPower: false, thermal: .fair))
        XCTAssertFalse(RefreshRateHint.permitsHint(active: true, maxFPS: 120, lowPower: true, thermal: .fair))
        for level in [ProcessInfo.ThermalState.serious, .critical] {
            XCTAssertFalse(RefreshRateHint.permitsHint(active: true, maxFPS: 120, lowPower: false, thermal: level))
        }
    }

    func testSixGroupsInFixedOrder() {
        XCTAssertEqual(BeautifyCatalog.groups.map(\.id),
                       ["appGlass", "systemAppearance", "statusBarHome",
                        "lockScreen", "soundFont", "wallpaper"])
        XCTAssertEqual(BeautifyCatalog.groups.map(\.titleZH),
                       ["应用玻璃", "系统外观开关", "状态栏与桌面",
                        "锁屏与拨号", "声音与字体", "壁纸与创作"])
    }

    func testEveryEntryIDUniqueAndTargetResolves() {
        let entries = BeautifyCatalog.allEntries
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        for entry in entries {
            let feature = LilaFeatureRegistry.feature(id: entry.targetID)
            XCTAssertNotNil(feature, "\(entry.id) target \(entry.targetID) must resolve")
            XCTAssertNotNil(feature?.auroraDestination,
                            "\(entry.id) target \(entry.targetID) must route")
            XCTAssertFalse(entry.titleZH.isEmpty, entry.id)
            XCTAssertFalse(entry.symbol.isEmpty, entry.id)
        }
    }

    func testTaskListFeaturesAllPresent() {
        // The final-form directory (2027-01-02): thirty rows —
        // every kept feature exactly once, the seven preset
        // anchors, and the single Create-tab row. Features
        // removed from this page (the wallpaper directory,
        // camera switches, the clock freeze, personalization
        // backups) live in their own surfaces, not here.
        let ids = Set(BeautifyCatalog.allEntries.map(\.id))
        let expected: Set<String> = [
            // 应用玻璃
            "beauty.appGlass", "beauty.liquidGlassCustom", "beauty.xInAppGlass",
            // 系统外观开关 (seven preset anchors + three pages)
            "beauty.dynamicIsland", "beauty.aod", "beauty.lockScreenText",
            "beauty.parallax", "beauty.hdrPhotoDisplay", "beauty.liquidGlass",
            "beauty.bootChime", "beauty.globalRefresh",
            "beauty.duoAdaptation", "beauty.funSpringBoard",
            // 状态栏与桌面 (wallet card face last)
            "beauty.facetStatusBar", "beauty.homePreset", "beauty.facetIconTheme",
            "beauty.iconThemeRepo", "beauty.facetBadges", "beauty.controlCenterLayout",
            "beauty.homeOrganizer", "beauty.funHomeLayout",
            "beauty.facetRespring", "beauty.facetWalletCard",
            // 锁屏与拨号
            "beauty.passcodeTheme", "beauty.dialerTheme",
            // 声音与字体
            "beauty.funRingtone", "beauty.appSounds",
            "beauty.funCallTone", "beauty.funFontInstaller",
            // 壁纸与创作 (single Create-tab row)
            "beauty.creationStudio",
        ]
        XCTAssertEqual(ids, expected)
        XCTAssertEqual(BeautifyCatalog.allEntries.count, 30)
    }

    func testBeautifyPageItselfResolves() {
        let feature = LilaFeatureRegistry.feature(id: "page.beautify")
        XCTAssertNotNil(feature)
        XCTAssertEqual(feature?.auroraDestination, .beautify)
        XCTAssertTrue(AuroraHomeCore.commonIDs.contains("page.beautify"),
                      "美化入口 must sit in the first-screen 常用 8")
    }

    // MARK: Availability evaluation

    private func entry(_ id: String) -> BeautifyEntry {
        BeautifyCatalog.allEntries.first { $0.id == id }!
    }

    private func environment(
        build: String? = "24B83", island: Bool? = true,
        alwaysOn: Bool? = true, rate: Int? = 120,
        token: Bool = true, direct: Bool = false
    ) -> BeautifyEnvironment {
        BeautifyEnvironment(osBuild: build, dynamicIsland: island,
                            alwaysOn: alwaysOn, maximumRefreshRate: rate,
                            tokenReady: token, directChannel: direct)
    }

    func testAvailableWhenEverythingReady() {
        let env = environment()
        for entry in BeautifyCatalog.allEntries {
            XCTAssertEqual(BeautifyEvaluator.availability(for: entry, in: env),
                           .available, entry.id)
        }
    }

    func testSystemBlockedFromBeta2Build() {
        // 24C5049d is iOS 27.3 beta 2, the first blocked build;
        // beta 1 (just before it) still works.
        let blocked = environment(build: "24C5049d")
        // A build just before the threshold (the beta 1 side).
        let beta1 = environment(build: "24C5048a")
        for id in ["beauty.appGlass", "beauty.liquidGlass", "beauty.aod"] {
            guard case .systemBlocked = BeautifyEvaluator.availability(
                for: entry(id), in: blocked) else {
                return XCTFail("\(id) must be system-blocked on 24C5049d")
            }
            XCTAssertEqual(BeautifyEvaluator.availability(for: entry(id), in: beta1),
                           .available, "\(id) must work on 27.3 beta 1")
        }
    }

    func testLocalEntriesNeverSystemBlocked() {
        // Wallpaper creation / font install / previews keep working
        // on a blocked build — they never write outside the sandbox.
        let blocked = environment(build: "24C5049d", token: false)
        for id in ["beauty.creationStudio", "beauty.funFontInstaller",
                   "beauty.appSounds"] {
            XCTAssertEqual(BeautifyEvaluator.availability(for: entry(id), in: blocked),
                           .available, id)
        }
    }

    func testUnreadableBuildIsNotAssumedSupported() {
        let unknown = environment(build: nil)
        guard case .systemBlocked = BeautifyEvaluator.availability(
            for: entry("beauty.facetStatusBar"), in: unknown) else {
            return XCTFail("unreadable build must not read as available")
        }
    }

    func testNeedsTokenOnlyForHotd0gWithoutDirectChannel() {
        let noToken = environment(token: false, direct: false)
        guard case .needsToken = BeautifyEvaluator.availability(
            for: entry("beauty.facetStatusBar"), in: noToken) else {
            return XCTFail("hotd0g entry without token must need a token")
        }
        // MobileGestalt and local entries do not need the token.
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.liquidGlass"), in: noToken), .available)
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.creationStudio"), in: noToken), .available)
        // A wildcard / matching-bundle certificate works directly.
        let direct = environment(token: false, direct: true)
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.facetStatusBar"), in: direct), .available)
    }

    func testDeviceUnsupportedOnlyWhenKnownAbsent() {
        let noIsland = environment(island: false)
        guard case .deviceUnsupported = BeautifyEvaluator.availability(
            for: entry("beauty.dynamicIsland"), in: noIsland) else {
            return XCTFail("known no-island device must be unsupported")
        }
        // Unknown hardware is never reported unsupported.
        let unknown = environment(island: nil, alwaysOn: nil, rate: nil)
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.dynamicIsland"), in: unknown), .available)
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.aod"), in: unknown), .available)
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.globalRefresh"), in: unknown), .available)
        // A known 60 Hz panel has no 120 Hz to restore.
        let sixty = environment(rate: 60)
        guard case .deviceUnsupported = BeautifyEvaluator.availability(
            for: entry("beauty.globalRefresh"), in: sixty) else {
            return XCTFail("60 Hz panel must be unsupported for high refresh")
        }
    }

    func testBlockedBeatsUnsupportedAndToken() {
        let env = environment(build: "24C5049d", island: false, token: false)
        guard case .systemBlocked = BeautifyEvaluator.availability(
            for: entry("beauty.dynamicIsland"), in: env) else {
            return XCTFail("system block must win over hardware/token")
        }
    }

    // MARK: Core-write banner (60000010, fix 1)

    func testCoreWriteBannerFollowsMeasuredAccess() {
        // 24C101 is iOS 27.3.1, a sentinel-gated build. The old
        // banner keyed on the build alone and printed "core
        // writes blocked" in red on exactly this build while
        // the GX route was measured working on the same page.
        var env = environment(build: "24C101")
        env.mgAccessAvailable = true
        XCTAssertEqual(BeautifyEvaluator.coreWriteBanner(in: env),
                       .liveRouteWorks)
        env.mgAccessAvailable = false
        XCTAssertEqual(BeautifyEvaluator.coreWriteBanner(in: env),
                       .measuredBlocked)
        env.mgAccessAvailable = nil
        XCTAssertEqual(BeautifyEvaluator.coreWriteBanner(in: env),
                       .unverified)
        // A supported build shows no banner whatever the probe
        // said.
        var supported = environment(build: "24B83")
        supported.mgAccessAvailable = false
        XCTAssertEqual(BeautifyEvaluator.coreWriteBanner(in: supported),
                       .none)
        supported.mgAccessAvailable = nil
        XCTAssertEqual(BeautifyEvaluator.coreWriteBanner(in: supported),
                       .none)
    }

    // MARK: Route measured exemptions (60000010 fix 3, split per route in 60000011)

    func testRouteProbesReleaseTheirOwnEntriesOnGatedBuild() {
        // Each channel is released by its OWN route's measured
        // verdict, the way measured MG access releases
        // MobileGestalt entries. 60000010 released both hotd0g
        // and container-lease entries from one shared Facet
        // verdict whose probe listed the bare Containers node —
        // a directory no feature opens; its failure on 27.3.1
        // stamped working features system-blocked. 60000011
        // measures the Facet grant and the container route
        // separately, and a verdict from one route must not
        // release the other.
        var facetOK = environment(build: "24C101")
        facetOK.facetAccessAvailable = true
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.appGlass"), in: facetOK), .available)
        // The Facet verdict does not speak for the container
        // route: the dialer theme (container-lease) stays
        // gated while its own route is unmeasured, and the
        // reason says so.
        guard case .systemBlocked(let containerReason) = BeautifyEvaluator.availability(
            for: entry("beauty.dialerTheme"), in: facetOK) else {
            return XCTFail("container-lease entry must not be released by the Facet verdict")
        }
        XCTAssertTrue(containerReason.contains("尚未实测"), containerReason)
        // The container verdict releases container-lease
        // entries.
        var containerOK = environment(build: "24C101")
        containerOK.containerAccessAvailable = true
        XCTAssertEqual(BeautifyEvaluator.availability(
            for: entry("beauty.dialerTheme"), in: containerOK), .available)
        // Measured failure keeps the gate, per route.
        var denied = environment(build: "24C101")
        denied.facetAccessAvailable = false
        guard case .systemBlocked = BeautifyEvaluator.availability(
            for: entry("beauty.appGlass"), in: denied) else {
            return XCTFail("measured-failing Facet channel must stay gated")
        }
        var containerDenied = environment(build: "24C101")
        containerDenied.containerAccessAvailable = false
        guard case .systemBlocked = BeautifyEvaluator.availability(
            for: entry("beauty.dialerTheme"), in: containerDenied) else {
            return XCTFail("measured-failing container route must stay gated")
        }
        // Unmeasured keeps the gate too, but the reason must say
        // the channel was not measured instead of borrowing the
        // legacy mechanism's verdict.
        let unmeasured = environment(build: "24C101")
        guard case .systemBlocked(let reason) = BeautifyEvaluator.availability(
            for: entry("beauty.appGlass"), in: unmeasured) else {
            return XCTFail("unmeasured Facet channel must stay gated")
        }
        XCTAssertTrue(reason.contains("尚未实测"), reason)
    }

    func testReasonsAreSimplifiedChinese() {
        // Reasons shown to the user are Simplified Chinese (the
        // default language), never Traditional or English-only.
        let cases: [BeautifyAvailability] = [
            BeautifyEvaluator.availability(
                for: entry("beauty.facetStatusBar"),
                in: environment(token: false)),
            BeautifyEvaluator.availability(
                for: entry("beauty.dynamicIsland"),
                in: environment(island: false)),
            BeautifyEvaluator.availability(
                for: entry("beauty.appGlass"),
                in: environment(build: "24C5049d")),
        ]
        for availability in cases {
            let reason = availability.reason ?? ""
            XCTAssertFalse(reason.isEmpty)
            XCTAssertTrue(reason.unicodeScalars.contains {
                (0x4E00...0x9FFF).contains($0.value)
            }, "reason must contain Chinese: \(reason)")
            for traditional in ["機", "統", "鎖", "螢", "貼", "這", "麼"] {
                XCTAssertFalse(reason.contains(traditional),
                               "reason must be Simplified: \(reason)")
            }
        }
    }

    // MARK: Sorting

    func testAvailableFirstStableWithinGroup() {
        // No token: the two hotd0g pages in the system
        // appearance group sink; the preset anchors,
        // MobileGestalt and local entries stay in catalog
        // order at the front; sunk entries keep catalog order
        // too. (The pure sorter still exists for this; the
        // page itself renders static catalog order.)
        let group = BeautifyCatalog.groups.first { $0.id == "systemAppearance" }!
        let rows = BeautifyEvaluator.sorted(
            group.entries, in: environment(token: false))
        XCTAssertEqual(rows.map(\.entry.id),
                       ["beauty.dynamicIsland", "beauty.aod", "beauty.lockScreenText",
                        "beauty.parallax", "beauty.hdrPhotoDisplay", "beauty.liquidGlass",
                        "beauty.bootChime", "beauty.globalRefresh",
                        "beauty.duoAdaptation", "beauty.funSpringBoard"])
        XCTAssertEqual(rows.map { $0.availability.isAvailable },
                       [true, true, true, true, true, true, true, true, false, false])
    }

    func testSearchMatchesChineseAndEnglish() {
        XCTAssertTrue(BeautifyEvaluator.matches(entry("beauty.appGlass"), query: "微信"))
        XCTAssertTrue(BeautifyEvaluator.matches(entry("beauty.appGlass"), query: "wechat"))
        XCTAssertTrue(BeautifyEvaluator.matches(entry("beauty.appGlass"), query: ""))
        XCTAssertFalse(BeautifyEvaluator.matches(entry("beauty.appGlass"), query: "壁纸"))
    }

    // MARK: Hardware knowledge

    func testHardwareTables() {
        XCTAssertEqual(BeautifyHardwareKnowledge.dynamicIsland(
            identifier: "iPhone17,1"), true)
        XCTAssertEqual(BeautifyHardwareKnowledge.dynamicIsland(
            identifier: "iPhone17,5"), false)
        XCTAssertNil(BeautifyHardwareKnowledge.dynamicIsland(
            identifier: "iPhone99,1"))
        XCTAssertNil(BeautifyHardwareKnowledge.dynamicIsland(identifier: nil))
        XCTAssertEqual(BeautifyHardwareKnowledge.alwaysOn(
            identifier: "iPhone18,3"), true)
        XCTAssertEqual(BeautifyHardwareKnowledge.alwaysOn(
            identifier: "iPhone17,3"), false)
        XCTAssertNil(BeautifyHardwareKnowledge.alwaysOn(identifier: "iPhone99,1"))
    }

    // MARK: Display (Duo inner/outer) classification

    func testDisplayKindClassification() {
        // Ordinary phone / Duo outer: tall aspect, narrow short side.
        XCTAssertEqual(BeautifyDisplayKind.classify(width: 402, height: 874),
                       .phoneLike)
        XCTAssertEqual(BeautifyDisplayKind.classify(width: 874, height: 402),
                       .phoneLike)
        // Duo inner: large, near-square.
        XCTAssertEqual(BeautifyDisplayKind.classify(width: 834, height: 1000),
                       .innerLike)
        XCTAssertEqual(BeautifyDisplayKind.classify(width: 1000, height: 834),
                       .innerLike)
        // In-between and degenerate sizes stay unknown.
        XCTAssertEqual(BeautifyDisplayKind.classify(width: 550, height: 800),
                       .unknown)
        XCTAssertEqual(BeautifyDisplayKind.classify(width: 0, height: 0),
                       .unknown)
    }

    // MARK: Signing / HealthKit classification

    func testSigningClassifierCombinations() {
        let bundle = "com.fafa.lilashift.aurora"
        // Wildcard + HealthKit: direct channel, health available.
        var result = BeautifySigningClassifier.classify(
            bundleID: bundle, applicationIdentifier: "TEAMID.*",
            entitlementsReadable: true, healthKitEntitlement: true,
            unsandboxed: false)
        XCTAssertEqual(result.bundleMatches, true)
        XCTAssertTrue(result.directChannel)
        XCTAssertEqual(result.healthKitEntitlement, true)
        XCTAssertTrue(result.healthKitLabel.contains("可用"))
        // Matching bundle, no HealthKit: direct, health unavailable.
        result = BeautifySigningClassifier.classify(
            bundleID: bundle,
            applicationIdentifier: "TEAMID.com.fafa.lilashift.aurora",
            entitlementsReadable: true, healthKitEntitlement: false,
            unsandboxed: false)
        XCTAssertEqual(result.bundleMatches, true)
        XCTAssertTrue(result.directChannel)
        XCTAssertTrue(result.healthKitLabel.contains("证书无健康权限"))
        // Random bundle, no HealthKit: token needed + no health.
        result = BeautifySigningClassifier.classify(
            bundleID: bundle,
            applicationIdentifier: "TEAMID.com.xhetA.iIajgfD",
            entitlementsReadable: true, healthKitEntitlement: false,
            unsandboxed: false)
        XCTAssertEqual(result.bundleMatches, false)
        XCTAssertFalse(result.directChannel)
        XCTAssertTrue(result.kind.contains("随机包名"))
        XCTAssertTrue(result.healthKitLabel.contains("证书无健康权限"))
        // Random bundle but unsandboxed: direct channel anyway.
        result = BeautifySigningClassifier.classify(
            bundleID: bundle,
            applicationIdentifier: "TEAMID.com.xhetA.iIajgfD",
            entitlementsReadable: true, healthKitEntitlement: false,
            unsandboxed: true)
        XCTAssertTrue(result.directChannel)
        // Unreadable entitlements: everything unknown, never
        // assumed available.
        result = BeautifySigningClassifier.classify(
            bundleID: bundle, applicationIdentifier: nil,
            entitlementsReadable: false, healthKitEntitlement: true,
            unsandboxed: false)
        XCTAssertNil(result.bundleMatches)
        XCTAssertFalse(result.directChannel)
        XCTAssertNil(result.healthKitEntitlement)
        XCTAssertTrue(result.healthKitLabel.contains("无法确认"))
    }

    // MARK: Model / build matrix

    func testModelBuildMatrix() {
        // (identifier, island, alwaysOn) across known models.
        let models: [(String, Bool?, Bool?)] = [
            ("iPhone15,2", true, true),    // 14 Pro
            ("iPhone14,7", false, false),  // 14
            ("iPhone15,4", true, false),   // 15
            ("iPhone17,3", true, false),   // 16
            ("iPhone17,5", false, false),  // 16e
            ("iPhone18,3", true, true),    // 17
            ("iPhone18,4", true, true),    // Air
            ("iPhone18,5", false, false),  // 17e
            ("iPhone99,1", nil, nil),      // unknown future model
        ]
        for (identifier, island, alwaysOn) in models {
            XCTAssertEqual(BeautifyHardwareKnowledge.dynamicIsland(
                identifier: identifier), island, identifier)
            XCTAssertEqual(BeautifyHardwareKnowledge.alwaysOn(
                identifier: identifier), alwaysOn, identifier)
        }
        // Builds: supported trains, beta 1 side, beta 2 threshold,
        // newer train fail-closed, unreadable.
        let builds: [(String?, Bool)] = [
            ("23A362", false),   // iOS 26 train: supported
            ("24B83", false),    // 27.2 train: supported
            ("24C5048a", false), // just before threshold: supported
            ("24C5049d", true),  // 27.3 beta 2: blocked
            ("24C6000a", true),  // past threshold: blocked
            ("25A100", true),    // newer train: blocked fail-closed
            (nil, true),         // unreadable: gated, never assumed
            ("", true),
        ]
        for (build, gated) in builds {
            XCTAssertEqual(VersionSentinel.gatesFunction(forBuild: build),
                           gated, build ?? "nil")
        }
    }

    // MARK: Global refresh modes

    func testGlobalRefreshModeParameters() {
        let a = GlobalRefreshMode.videoCall
        let b = GlobalRefreshMode.playback
        let c = GlobalRefreshMode.minimal
        // A aligns the upstream public parameter facts: normal
        // width, height squeezed to 0.1pt, full alpha, real
        // changing view content at 30 fps.
        XCTAssertEqual(a.contentSize, CGSize(width: 300, height: 0.1))
        XCTAssertEqual(a.alpha, 1)
        XCTAssertEqual(a.frameRate, 30)
        XCTAssertTrue(a.usesVideoCallContent)
        XCTAssertTrue(a.usesChangingViewContent)
        // B is playback-type: real video size, opaque, faster.
        XCTAssertFalse(b.usesVideoCallContent)
        XCTAssertFalse(b.usesChangingViewContent)
        XCTAssertGreaterThan(b.contentSize.height, a.contentSize.height)
        XCTAssertEqual(b.alpha, 1)
        XCTAssertGreaterThan(b.frameRate, a.frameRate)
        // C is strictly smaller and slower than A.
        XCTAssertLessThan(c.contentSize.width, a.contentSize.width)
        XCTAssertLessThan(c.frameRate, a.frameRate)
        XCTAssertTrue(c.usesVideoCallContent)
        XCTAssertEqual(Set(GlobalRefreshMode.allCases.map(\.id)).count, 3)
    }
}
