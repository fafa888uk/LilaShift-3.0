// SPDX-License-Identifier: GPL-3.0-only
// Aurora design-system and feature-registry tests (5.4.0 draft).
//
// These pin the registry's integrity (unique ids, every catalog
// page registered exactly once, quick actions resolvable, honest
// in-development statuses) and the theme tokens' brand values.
// They never assert a performance claim — only structural facts.
import Combine
import Foundation
import SwiftUI
import XCTest
@testable import GestaltX

final class AuroraDesignSystemTests: XCTestCase {
    func testPiPWaitAndCallbackUseSeparateBudgetsAndRequireARealStart() throws {
        var state = GlobalRefreshLifecycle()
        let id = try XCTUnwrap(state.begin())
        XCTAssertNil(state.begin())
        XCTAssertEqual(state.phase, .waiting)
        XCTAssertFalse(state.transition(.running, id: id))
        XCTAssertEqual(GlobalRefreshLifecycle.readyBudget, .seconds(5))
        XCTAssertTrue(state.transition(.requesting, id: id))
        XCTAssertEqual(GlobalRefreshLifecycle.responseBudget, .seconds(6))
        XCTAssertTrue(state.isStarting)
        XCTAssertNil(state.begin())
        XCTAssertTrue(state.transition(.running, id: id))
        XCTAssertFalse(state.isStarting)
        XCTAssertFalse(state.transition(.failed(.timedOut), id: id))
        XCTAssertEqual(state.phase, .running)
    }

    func testPiPContentStaysTinyAndNearTransparent() {
        XCTAssertLessThanOrEqual(GlobalRefreshPiPLayout.contentSize.width, 2)
        XCTAssertLessThanOrEqual(GlobalRefreshPiPLayout.contentSize.height, 2)
        XCTAssertLessThanOrEqual(GlobalRefreshPiPLayout.alpha, 0.01)
    }

    func testPiPStopThenRetryIgnoresTheOldControllerAndTimeout() throws {
        var state = GlobalRefreshLifecycle()
        for phase in [GlobalRefreshLifecycle.Phase.waiting, .requesting, .running] {
            let old = try XCTUnwrap(state.begin())
            if phase != .waiting { XCTAssertTrue(state.transition(.requesting, id: old)) }
            if phase == .running { XCTAssertTrue(state.transition(.running, id: old)) }
            XCTAssertTrue(state.transition(.stopping, id: old))
            XCTAssertNil(state.begin())
            XCTAssertTrue(state.transition(.stopped, id: old))
            let next = try XCTUnwrap(state.begin())
            XCTAssertNotEqual(next, old)
            XCTAssertTrue(state.transition(.requesting, id: next))
            XCTAssertFalse(state.transition(.running, id: old))
            XCTAssertFalse(state.transition(.failed(.timedOut), id: old))
            XCTAssertFalse(state.transition(.stopping, id: old))
            XCTAssertEqual(state.phase, .requesting)
            XCTAssertTrue(state.transition(.failed(.denied), id: next))
        }
    }

    func testPiPBackgroundInterruptionAndBothTimeoutsAllowImmediateRetry() throws {
        var state = GlobalRefreshLifecycle()
        for reason in [GlobalRefreshLifecycle.Failure.interrupted, .unavailable, .timedOut] {
            let id = try XCTUnwrap(state.begin())
            if reason == .timedOut { XCTAssertTrue(state.transition(.requesting, id: id)) }
            XCTAssertTrue(state.transition(.failed(reason), id: id))
            XCTAssertEqual(state.phase, .failed(reason))
            XCTAssertFalse(state.transition(.running, id: id))
            XCTAssertNil(state.operation)
        }
        XCTAssertNotNil(state.begin())
    }

    func testPairingStorageIsIndependentOfConnectivityAndStaleChecks() {
        var health = PairingChannelHealth()
        health.noteSave()
        let first = health.begin()
        let second = health.begin()
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        health.finish(id: second, reading: .readable, interface: true, response: false,
                      probeRequested: true, checkedAt: time)
        health.finish(id: first, reading: .absent, interface: false, response: nil, probeRequested: true)
        XCTAssertEqual(health.saved, true)
        XCTAssertEqual(health.reading, .readable)
        XCTAssertEqual(health.interfacePresent, true)
        XCTAssertEqual(health.serviceAnswered, false)
        XCTAssertEqual(health.lastCheck, time)
        XCTAssertNotNil(health.lastFailure)
        XCTAssertTrue(health.details.contains("service.tcp=no"))
        let retry = health.begin()
        health.finish(id: retry, reading: .unavailable, interface: true, response: true, probeRequested: true)
        XCTAssertEqual(health.saved, true)
        XCTAssertEqual(health.reading, .unavailable)
        XCTAssertEqual(health.serviceAnswered, true)
        XCTAssertNil(health.lastFailure)
    }

    func testPassivePairingReadIsNotAConnectionVerdict() {
        var health = PairingChannelHealth()
        let read = health.begin()
        health.finish(id: read, reading: .unavailable, interface: false, response: nil, probeRequested: false)
        XCTAssertNil(health.saved)
        XCTAssertNil(health.lastCheck)
        XCTAssertNil(health.lastFailure)
        XCTAssertNil(health.serviceAnswered)
        let check = health.begin()
        health.finish(id: check, reading: .absent, interface: false, response: nil, probeRequested: true)
        XCTAssertEqual(health.saved, false)
        XCTAssertNotNil(health.lastFailure)
        XCTAssertNil(health.serviceAnswered)
    }

    func testBottomFeedbackFitsEachContainerAndFollowsKeyboardAndRotation() {
        XCTAssertEqual(LilaLayout.noticeHeight(container: 820, top: 60, bottom: 100), 264)
        XCTAssertEqual(LilaLayout.noticeHeight(container: 820, top: 60, bottom: 320), 176)
        XCTAssertEqual(LilaLayout.noticeHeight(container: 360, top: 0, bottom: 60), 120)
        XCTAssertEqual(LilaLayout.noticeHeight(container: 960, top: 20, bottom: 20), 368)
        XCTAssertEqual(LilaLayout.noticeHeight(container: 200, top: 20, bottom: 150), 30)
        XCTAssertEqual(LilaLayout.noticeHeight(container: 200, top: 20, bottom: 250), 0)
    }

    func testInterruptedLaunchNeverGrantsConsentOrLosesTheDecisionPage() {
        func step(_ page: Int, played: Bool = true, seen: Bool = false,
                  accepted: Bool = false, browse: Bool = false) -> LilaBrandIntro.Step {
            LilaBrandIntro.step(accepted: accepted, browsing: browse, played: played, legacySeen: seen, page: page)
        }
        XCTAssertEqual(step(0, played: false), .splash)
        XCTAssertEqual(step(0, played: false, seen: true), .introduction(0))
        XCTAssertEqual(step(2), .introduction(2))
        XCTAssertEqual(step(3), .decision)
        XCTAssertEqual(step(77), .introduction(0))
        XCTAssertEqual(step(3, browse: true), .readOnly)
        XCTAssertEqual(step(0, played: false, accepted: true), .accepted)
        XCTAssertEqual(step(3, accepted: true, browse: true), .accepted)
    }


    func testLayoutAdaptsToRegularWidthWithoutRegressingCompact() {
        XCTAssertEqual(LilaLayout.contentMaxWidth(.compact), 780)
        XCTAssertEqual(LilaLayout.contentMaxWidth(nil), 780)
        XCTAssertEqual(LilaLayout.contentMaxWidth(.regular), 1100)
        XCTAssertEqual(LilaLayout.gridColumns(.compact, accessibility: false), 2)
        XCTAssertEqual(LilaLayout.gridColumns(.regular, accessibility: false), 4)
        XCTAssertEqual(LilaLayout.gridColumns(.regular, accessibility: true), 1)
        XCTAssertEqual(LilaLayout.rowColumns(.compact, accessibility: false), 1)
        XCTAssertEqual(LilaLayout.rowColumns(.regular, accessibility: false), 2)
        XCTAssertEqual(LilaLayout.rowColumns(.regular, accessibility: true), 1)
    }

    func testSystemEffectPolicyKeepsNativeGlassForNormalConditions() {
        XCTAssertFalse(LilaEffectsPolicy.lightweight(lowPower: false, thermalState: .nominal))
        XCTAssertFalse(LilaEffectsPolicy.lightweight(lowPower: false, thermalState: .fair))
        XCTAssertFalse(LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: false, lightweight: false))
        XCTAssertTrue(LilaEffectsPolicy.animateControls(reduceMotion: false, lightweight: false))
    }

    func testSystemEffectPolicyHonorsThermalsPowerAndAccessibilityIndependently() {
        XCTAssertTrue(LilaEffectsPolicy.lightweight(lowPower: true, thermalState: .nominal))
        XCTAssertTrue(LilaEffectsPolicy.lightweight(lowPower: false, thermalState: .serious))
        XCTAssertTrue(LilaEffectsPolicy.lightweight(lowPower: false, thermalState: .critical))
        XCTAssertTrue(LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: true, lightweight: false))
        XCTAssertTrue(LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: false, lightweight: true))
        XCTAssertFalse(LilaEffectsPolicy.animateControls(reduceMotion: true, lightweight: false))
        XCTAssertFalse(LilaEffectsPolicy.animateControls(reduceMotion: false, lightweight: true))
    }

    // MARK: Registry integrity

    func testRegistryIDsAreUnique() {
        let ids = LilaFeatureRegistry.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Registry ids must be unique")
    }

    func testEveryCatalogPageIsRegistered() {
        for item in FeatureCatalog.pageItems {
            XCTAssertNotNil(LilaFeatureRegistry.feature(id: item.id),
                            "Catalog page \(item.id) must appear in the Aurora registry")
        }
    }

    func testEveryDashboardDestinationIsRegistered() {
        for destination in DashboardV3Destination.allCases {
            XCTAssertNotNil(LilaFeatureRegistry.feature(id: "dash.\(destination.rawValue)"),
                            "Dashboard destination \(destination.rawValue) must be registered")
        }
    }

    @MainActor
    func testCategorySelectionKeepsIndependentTrailsForOneHundredRounds() {
        var routes = AuroraProductNavigation()
        let item = AuroraCatalogRoute(featureID: "page.backups")
        routes.replaceTrail([item, item], for: .profile)
        for _ in 0..<100 {
            for tab: LilaCategory in [.home, .tools, .network, .studio, .profile] {
                routes.selectCategory(tab)
                XCTAssertEqual(routes.selectedTab, tab)
                XCTAssertEqual(routes.trail(for: .profile), [item])
                XCTAssertTrue(routes.trail(for: .network).isEmpty)
            }
        }
        XCTAssertEqual(routes.networkRootRequest, 0)
        XCTAssertNil(AuroraHomeView.marketingName(for: "unknown-model"))
        XCTAssertEqual(AuroraHomeView.marketingName(for: "iPhone18,4"), "iPhone Air")
    }

    func testHomeStatusRowsUseTheCanonicalDestinations() {
        let resolved = AuroraStatusRoute.allCases.compactMap {
            LilaFeatureRegistry.feature(id: $0.rawValue)?.auroraDestination
        }
        XCTAssertEqual(resolved, [.networkHub, .softwareUpdate, .document(.backups), .dvt])
    }

    func testFourHomeTilesUseCanonicalRoutesAndRespectHiddenItems() {
        let suite = "home-grid-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        LilaUsageStore.setFirstRunLayout(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: LilaUsageStore.gridKey))
        XCTAssertEqual(LilaPreferenceSnapshot().enabled(.grid), defaults.bool(forKey: LilaUsageStore.gridKey))
        defaults.set(false, forKey: LilaUsageStore.gridKey)
        LilaUsageStore.setFirstRunLayout(in: defaults)
        XCTAssertFalse(defaults.bool(forKey: LilaUsageStore.gridKey))
        let cards = LilaUsageStore.shortcuts(LilaUsageStore.recommended)
        // Defaults avoid the categorized core entries on Home.
        XCTAssertEqual(cards.map(\.id),
                       ["dash.unlock", "extra.otaUpdateCenter", "page.deviceDiagnostics", "page.modifiedValues"])
        XCTAssertTrue(Set(cards.map(\.id)).isDisjoint(with: AuroraHomeCore.featureIDs))
        XCTAssertTrue(LilaUsageStore.shortcuts("").isEmpty)
        // Aliases canonicalize, unknown ids drop, and entries fixed
        // in the first-screen 常用 8 (page.backups, dash.aiOnly)
        // never consume a shortcut slot.
        XCTAssertEqual(LilaUsageStore.shortcuts("unknown,extra.nodeSubscription,page.wallpaperStudio,page.backups,dash.aiOnly").map(\.id),
                       ["extra.networkHub", "page.wallpaperStudio"])
        XCTAssertEqual(LilaUsageStore.shortcuts(LilaUsageStore.recommended + ",page.appearance").count, 4)
    }

    func testDefaultQuickActionsResolve() {
        XCTAssertEqual(LilaFeatureRegistry.defaultQuickActionIDs, [
            "dash.aiOnly", "dash.esimRegion", "extra.networkHub",
            "page.appGlass", "page.duoAdaptation", "page.networkProbe",
            "page.funCacheClean", "page.dvtLocation", "page.facetStatusBar",
            "page.wallpaperStudio", "page.autoRestore", "page.siriLLM",
        ])
        for id in LilaFeatureRegistry.defaultQuickActionIDs {
            XCTAssertNotNil(LilaFeatureRegistry.feature(id: id),
                            "Quick action \(id) must resolve in the registry")
        }
    }

    func testHomeCoreCategoriesKeepFixedOrderAndResolve() {
        XCTAssertEqual(AuroraHomeCore.sections.map(\.id),
                       ["common", "unlock", "enhance", "health", "signing",
                        "network", "beauty", "files", "experimental"])
        XCTAssertEqual(AuroraHomeCore.sections.map(\.entryIDs), [
            // First screen 常用 8 (58000049): 国行 AI / eSIM /
            // 签名续签 / 备份恢复 / 网络环境 / 美化 / 全局高刷 /
            // 应用玻璃.
            ["dash.aiOnly", "dash.esimRegion",
             AuroraHomeCore.signingID, "page.backups",
             "page.networkProbe", "page.beautify",
             "page.globalRefresh", "page.appGlass"],
            ["page.duoAdaptation", "page.systemTweaks"],
            ["page.wechatLab", "page.funCallTone", "page.funRingtone"],
            ["page.healthCenter"],
            ["page.pluginInject", "page.appSourceStore",
             "page.signingHealth", "page.ipaAudit"],
            ["extra.networkHub", "page.dvtLocation",
             "page.autoRestore", "page.shortcutsActions",
             "page.siriLLM", "page.funWiFiShare"],
            ["page.liquidGlassCustom", "page.facetStatusBar", "page.facetIconTheme", "page.facetBadges",
             "page.facetWalletCard", "page.passcodeTheme", "page.dialerTheme",
             "page.homePreset", "page.iconThemeRepo",
             "page.wallpaperStudio", "page.wallpaperCatalog", "page.launchArtwork",
             "page.funHomeLayout", "page.funFontInstaller",
             "page.funSpringBoard", "page.systemAdjust", "page.carPlayWallpaper", "page.facetRespring"],
            ["page.funCacheClean", "page.funContainers", "page.fileBrowser",
             "page.funDuplicates", "page.funDataMigration"],
            ["page.batteryPower", "page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze"],
        ])
        // 51 categorized entries plus the 更多工具 trailing row.
        XCTAssertEqual(AuroraHomeCore.orderedIDs.count, 52)
        XCTAssertEqual(Set(AuroraHomeCore.orderedIDs).count, 52)
        XCTAssertEqual(AuroraHomeCore.orderedIDs.last, AuroraHomeCore.moreToolsID)
        for id in AuroraHomeCore.featureIDs {
            let feature = LilaFeatureRegistry.feature(id: id)
            XCTAssertNotNil(feature, "Core entry \(id) must resolve")
            XCTAssertNotNil(feature?.auroraDestination, "Core entry \(id) must route")
            XCTAssertFalse(feature?.summary.isEmpty ?? true,
                           "Core entry \(id) must carry its subtitle")
        }
        // Facet entries route straight to their tool pages.
        let facetRoutes: [(String, AuroraDestination)] = [
            ("page.facetStatusBar", .official(.facetStatusBar)),
            ("page.facetIconTheme", .official(.facetIconTheme)),
            ("page.facetBadges", .official(.facetBadges)),
            ("page.facetWalletCard", .official(.facetWalletCard)),
            ("page.facetRespring", .official(.facetRespring)),
        ]
        for (id, destination) in facetRoutes {
            XCTAssertEqual(LilaFeatureRegistry.feature(id: id)?.auroraDestination,
                           destination, id)
        }
    }

    func testHomeEntriesAreNotDuplicatedOnToolsOrCreate() {
        let homeIDs = AuroraHomeCore.featureIDs
        // Home-owned entries are not repeated on Tools/Create.
        // Intentional cross-tab practical entries keep their tab
        // homes too (same canonical page): VPN 连接 (Network tab
        // root), 壁纸与视频壁纸 (Create), 文件浏览 / IPA 检查
        // (Tools), 配置备份 (Profile/Tools).
        let crossTab: Set<String> = ["extra.networkHub", "page.wallpaperStudio",
                                     "page.fileBrowser", "page.ipaAudit", "page.backups"]
        let homeOnly = homeIDs.subtracting(crossTab)
        XCTAssertTrue(LilaToolDirectory.defaults.allSatisfy { !homeOnly.contains($0.id) })
        XCTAssertTrue(LilaFeatureRegistry.features(in: .studio)
            .allSatisfy { !homeOnly.contains($0.id) })
        XCTAssertTrue(LilaToolDirectory.networkTools("")
            .allSatisfy { !homeOnly.contains($0.id) })
        for id in homeOnly {
            XCTAssertEqual(LilaFeatureRegistry.feature(id: id)?.category, .home, id)
        }
        // Still findable: global search resolves every home entry.
        for id in homeIDs {
            XCTAssertTrue(LilaFeatureRegistry.search(id).contains { $0.id == id }, id)
        }
    }

    func testToolGroupsKeepFixedOrderWithoutEmptyCategories() {
        XCTAssertEqual(LilaToolGroup.allCases,
                       [.system, .apps, .device, .network, .location, .personalization, .more])
        // 网络工具 pages live on the Network tab and 虚拟定位 on
        // Home; the directory must not duplicate them or offer an
        // empty category.
        XCTAssertEqual(LilaToolDirectory.nonEmptyGroups,
                       [.system, .apps, .device, .personalization, .more])
        XCTAssertTrue(LilaToolDirectory.visible(order: "", hidden: "", group: .network).isEmpty)
        XCTAssertTrue(LilaToolDirectory.visible(order: "", hidden: "", group: .location).isEmpty)
        let grouped = LilaToolDirectory.nonEmptyGroups.flatMap {
            LilaToolDirectory.visible(order: "", hidden: "", group: $0)
        }
        XCTAssertEqual(grouped.map(\.id), LilaToolDirectory.defaults.map(\.id),
                       "Every directory tool appears exactly once, in group order")
    }

    func testIntegratedFeaturesAreHonestAboutStatus() {
        for id in ["extra.networkHub", "extra.nodeSubscription", "extra.otaUpdateCenter"] {
            XCTAssertEqual(LilaFeatureRegistry.feature(id: id)?.status, .available,
                           "\(id) landed in 5.4.0 and must be registered as available")
        }
    }

    func testCategoriesCoverTheFiveTabs() {
        for category in LilaCategory.allCases where category != .home {
            XCTAssertFalse(LilaFeatureRegistry.features(in: category).isEmpty,
                           "Category \(category.rawValue) must not be empty")
        }
    }

    // MARK: Destinations and document session

    func testEveryRegistrationResolvesToExactlyOneVisibleDestination() {
        XCTAssertEqual(LilaFeatureRegistry.all.count, 98)
        XCTAssertEqual(LilaFeatureRegistry.visible.count, 94)
        XCTAssertEqual(LilaFeatureRegistry.aliases.count, 4)
        let visible = LilaFeatureRegistry.visible.compactMap(\.auroraDestination).map(\.identifier)
        XCTAssertEqual(visible.count, LilaFeatureRegistry.visible.count)
        XCTAssertEqual(Set(visible).count, visible.count)
        for feature in LilaFeatureRegistry.all {
            XCTAssertNotNil(feature.auroraDestination, feature.id)
            XCTAssertEqual(feature.auroraDestination,
                           LilaFeatureRegistry.feature(id: feature.id)?.auroraDestination, feature.id)
        }
    }

    func testNamedToolsOpenTheirLeafInsteadOfTheFormerOverview() {
        let expected: [(String, AuroraDestination)] = [
            ("page.networkCheck", .official(.networkCheck)),
            ("page.liveCharts", .official(.liveCharts)),
            ("page.camloParallax", .creative(.camloParallax)),
            ("page.safePatch", .document(.safePatch)),
            ("page.deviceFingerprint", .document(.deviceFingerprint)),
            ("page.acceptance", .document(.acceptance)),
            ("page.ipaAudit", .ipaAudit),
            ("page.fileBrowser", .document(.fileBrowser)),
            ("page.launchArtwork", .document(.launchArtwork)),
            ("dash.advanced", .dashboard(.advanced)),
            ("extra.otaUpdateCenter", .softwareUpdate),
            ("extra.networkHub", .networkHub),
            ("page.appearance", .settings),
            ("page.backups", .document(.backups)),
            ("classic.fields", .fields),
            ("page.restoreIntelligence", .document(.restoreIntelligence)),
            ("page.reportLens", .diagnostic(.reportLens)),
            ("page.faultTranslator", .diagnostic(.faultTranslator)),
            ("page.egressProbe", .diagnostic(.egressProbe)),
        ]
        for (id, destination) in expected {
            XCTAssertEqual(LilaFeatureRegistry.feature(id: id)?.auroraDestination, destination, id)
        }
    }

    func testAliasesFindOnlyCanonicalEntryAndMigrateUsageInOrder() {
        XCTAssertEqual(LilaFeatureRegistry.search("extra.nodeSubscription").map(\.id), ["extra.networkHub"])
        XCTAssertEqual(LilaFeatureRegistry.search("extra.studio").map(\.id), ["page.wallpaperStudio"])
        XCTAssertEqual(LilaFeatureRegistry.features(ids: [
            "classic.backups", "page.safePatch", "page.backups", "unknown",
        ]).map(\.id), ["page.backups", "page.safePatch"])
        XCTAssertEqual(LilaUsageStore.recordingUse(of: "classic.backups",
                                                    in: "page.backups,extra.studio,classic.backups"),
                       "page.backups,page.wallpaperStudio")
        XCTAssertEqual(LilaUsageStore.togglingFavorite("page.backups", in: "classic.backups,page.backups"), "")
        XCTAssertFalse(LilaFeatureRegistry.features(in: .network).contains { $0.id == "extra.nodeSubscription" })
    }

    @MainActor
    func testEnteringAnotherDocumentDestinationDoesNotReloadStagedSession() async throws {
        let document = try CoreModuleFixtures.document(
            extra: ["productType": "iPhone18,1", "regionCode": "LL"],
            greenTea: false, notGreenTea: true, wapi: false)
        let snapshot = CoreModuleFixtures.snapshot(document: document)
        let manager = GestaltManager()
        manager.loadSnapshotForTests(snapshot)
        manager.choices["pencil"] = .enable

        await manager.connectForAuroraIfNeeded()

        XCTAssertTrue(manager.hasDocument)
        XCTAssertEqual(manager.snapshot?.data, snapshot.data)
        XCTAssertEqual(manager.choices["pencil"], .enable)
        XCTAssertNil(manager.lastReadAt)
    }

    @MainActor
    func testBothSessionConsumersKeepTheSameStagedDocumentAndDiagnostics() async throws {
        let session = AppDocumentSession()
        let classic = session.document
        let diagnostics = session.diagnostics
        let snapshot = CoreModuleFixtures.snapshot(document: try CoreModuleFixtures.document())
        classic.loadSnapshotForTests(snapshot)
        classic.choices["pencil"] = .enable
        await session.readAutomaticallyIfNeeded()
        XCTAssertTrue(classic === session.document)
        XCTAssertTrue(diagnostics === session.diagnostics)
        XCTAssertEqual(session.document.snapshot?.data, snapshot.data)
        XCTAssertEqual(session.document.choices["pencil"], .enable)
        XCTAssertNil(session.document.lastReadAt)
    }

    @MainActor
    func testSharedSessionEnvironmentKeepsTheActualPublishedDocumentAcrossModes() throws {
        let session = AppDocumentSession()
        var classic = EnvironmentValues()
        var aurora = EnvironmentValues()
        XCTAssertNil(classic.appDocumentSession)
        classic.appDocumentSession = session
        aurora.appDocumentSession = session
        let classicDocument = try XCTUnwrap(classic.appDocumentSession?.document)
        let auroraDocument = try XCTUnwrap(aurora.appDocumentSession?.document)
        XCTAssertTrue(classicDocument === auroraDocument)
        XCTAssertTrue(classic.appDocumentSession?.diagnostics === aurora.appDocumentSession?.diagnostics)
        classicDocument.loadSnapshotForTests(CoreModuleFixtures.snapshot(document: try CoreModuleFixtures.document()))
        var publications = 0
        let observation = auroraDocument.objectWillChange.sink { publications += 1 }
        classicDocument.choices["pencil"] = .enable
        withExtendedLifetime(observation) {
            XCTAssertEqual(publications, 1)
            XCTAssertEqual(auroraDocument.choices["pencil"], .enable)
            XCTAssertNil(auroraDocument.lastReadAt)
        }
    }

    @MainActor
    func testDocumentSessionProvidesStableObservableObjectPublisher() {
        let session = AppDocumentSession()
        let publisher: ObservableObjectPublisher = session.objectWillChange
        XCTAssertTrue(publisher === session.objectWillChange)
    }

    @MainActor
    func testInterruptedAutomaticReadCanRecoverOnce() async {
        let preparation = AppDocumentSessionPreparation()
        let first = Task { @MainActor in
            await preparation.runAutomaticRead {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await first.value
        var attempts = 0
        await preparation.runAutomaticRead { attempts += 1 }
        await preparation.runAutomaticRead { attempts += 1 }
        XCTAssertEqual(attempts, 1)
    }

    @MainActor
    func testWarmupRetriesFailedReadOnlyInventoryButOnlyStartsOneAutomaticDocumentRead() async {
        let preparation = AppDocumentSessionPreparation()
        var inventoryAttempts = 0
        await preparation.prepareBackupIndex { inventoryAttempts += 1; return false }
        await preparation.prepareBackupIndex { inventoryAttempts += 1; return true }
        await preparation.prepareBackupIndex { inventoryAttempts += 1; return true }
        XCTAssertEqual(inventoryAttempts, 2)
        var documentAttempts = 0
        await preparation.runAutomaticRead { documentAttempts += 1 }
        await preparation.runAutomaticRead { documentAttempts += 1 }
        XCTAssertEqual(documentAttempts, 1, "Explicit user retries are outside the automatic gate")
    }

    // MARK: Search

    func testPrimaryToolsKeepAllRoutesAndCompactShortcuts() {
        let tools = LilaFeatureRegistry.features(in: .tools)
        let main = tools.filter(LilaToolDirectory.usesCard)
        XCTAssertEqual(main.count, 25) // home-owned entries no longer duplicated here
        XCTAssertEqual(Set(tools.map(\.id)).subtracting(main.map(\.id)), LilaToolDirectory.shortLinks)
        XCTAssertEqual(LilaToolDirectory.defaults.filter { $0.category == .profile }.count, 5)
        XCTAssertEqual(LilaToolDirectory.defaults.count, Set(LilaToolDirectory.defaults.map(\.id)).count)
        XCTAssertTrue(tools.allSatisfy { $0.auroraDestination != nil })
    }

    func testToolDirectoryRetainsCustomOrderAndFillsInMissingItems() {
        let order = "classic.backups,unknown,page.backups,page.ipaAudit,extra.studio,page.ipaAudit"
        let ids = LilaToolDirectory.ordered(order).map(\.id)
        XCTAssertEqual(Array(ids.prefix(2)), ["page.backups", "page.ipaAudit"])
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertEqual(Set(ids), Set(LilaToolDirectory.defaults.map(\.id)))
        XCTAssertTrue(Set(LilaFeatureRegistry.features(in: .tools).map(\.id)).isSubset(of: Set(ids)))
        XCTAssertFalse(ids.contains("page.wallpaperStudio"))
        XCTAssertEqual(LilaToolDirectory.ordered(""), LilaToolDirectory.defaults)
    }

    func testHiddenToolsRemainSearchableAndDoNotBreakGroupSelection() {
        let hidden = "classic.backups,page.backups,missing"
        XCTAssertEqual(LilaToolDirectory.hiddenIDs(hidden), ["page.backups"])
        let system = LilaToolDirectory.visible(order: "", hidden: hidden, group: .system)
        XCTAssertFalse(system.isEmpty)
        XCTAssertFalse(system.contains { $0.id == "page.backups" })
        XCTAssertTrue(system.allSatisfy { LilaToolGroup.group(for: $0) == .system })
        XCTAssertTrue(LilaFeatureRegistry.search("备份").contains { $0.id == "page.backups" })
        XCTAssertTrue(LilaFeatureRegistry.features(ids: ["classic.backups"]).contains { $0.id == "page.backups" })
    }

    func testNestedNetworkDirectoryHasNoRecursiveHubOrCrossTabLinks() {
        let pageIDs = Set(LilaToolDirectory.networkTools("").map(\.id))
        XCTAssertTrue(pageIDs.contains("page.networkCheck"))
        XCTAssertEqual(pageIDs, Set(LilaFeatureRegistry.features(in: .network)
            .filter { $0.auroraDestination != .networkHub }.map(\.id)))
        XCTAssertTrue(LilaToolDirectory.networkTools("extra.nodeSubscription").isEmpty)
        XCTAssertTrue(LilaToolDirectory.networkTools("classic.about").isEmpty)
        XCTAssertEqual(LilaToolDirectory.networkTools(" page.networkCheck ").map(\.id), ["page.networkCheck"])
    }

    func testUserPurposeSearchNormalizesFullWidthAndMultipleTerms() {
        XCTAssertEqual(LilaFeatureRegistry.search(" ＤＮＳ   订阅 ").map(\.id), ["extra.networkHub"])
        XCTAssertTrue(LilaFeatureRegistry.search("本机 CPU").contains { $0.id == "page.deviceDiagnostics" })
        // Create keeps only creation entries; the Facet tools and
        // 应用启动图 live on Home, 工具排序 with the preferences.
        let studioIDs = ["page.brightnessWrite"]
        XCTAssertEqual(LilaFeatureRegistry.features(in: .studio).filter {
            studioIDs.contains($0.id)
        }.count, studioIDs.count)
        XCTAssertTrue(LilaToolDirectory.defaults.allSatisfy { !studioIDs.contains($0.id) })
        let sorting = LilaFeatureRegistry.feature(id: "page.personalization")
        XCTAssertEqual(sorting?.category, .profile)
        XCTAssertNotEqual(sorting?.displayName, "系统个性化")
        XCTAssertNotEqual(sorting?.displayName, "System Personalization")
        XCTAssertTrue(LilaFeatureRegistry.search("工具排序")
            .contains { $0.id == "page.personalization" })
        XCTAssertTrue(LilaFeatureRegistry.search("系统个性化")
            .contains { $0.id == "page.personalization" },
                      "The old name stays searchable after the rename")
        for group in LilaToolDirectory.nonEmptyGroups {
            XCTAssertFalse(LilaToolDirectory.visible(order: "", hidden: "", group: group).isEmpty)
        }
    }

    func testIndexedSearchPreservesCanonicalAliasesAndCategory() {
        XCTAssertEqual(LilaFeatureRegistry.search(" EXTRA.NODESUBSCRIPTION ", category: .network).map(\.id),
                       ["extra.networkHub"])
        XCTAssertTrue(LilaFeatureRegistry.search(" EXTRA.NODESUBSCRIPTION ", category: .tools).isEmpty)
        XCTAssertEqual(LilaFeatureRegistry.search(" ", category: .profile),
                       LilaFeatureRegistry.features(in: .profile))
    }

    func testSearchMatchesChineseEnglishAndInitials() {
        XCTAssertTrue(LilaFeatureRegistry.search("IPA").contains { $0.id == "page.ipaAudit" })
        XCTAssertTrue(LilaFeatureRegistry.search("wlzx").contains { $0.id == "extra.networkHub" })
        // The renamed VPN entry keeps every legacy way in: the old
        // 网络中心 name and initials, plus 订阅/节点/VPN.
        for query in ["VPN", "vpn", "网络中心", "网络", "订阅", "节点", "WLZX"] {
            XCTAssertTrue(LilaFeatureRegistry.search(query).contains { $0.id == "extra.networkHub" },
                          "search \(query) must find VPN 连接")
        }
        XCTAssertEqual(LilaFeatureRegistry.search("").map(\.id), LilaFeatureRegistry.visible.map(\.id))
        XCTAssertTrue(LilaFeatureRegistry.search("definitely-not-a-feature-zzz").isEmpty)
    }

    // MARK: Usage store

    func testRecentUseIsDeduplicatedCappedAndMostRecentFirst() {
        var raw = ""
        for index in 0..<10 {
            raw = LilaUsageStore.recordingUse(of: "f\(index)", in: raw)
        }
        let decoded = LilaUsageStore.decode(raw)
        XCTAssertEqual(decoded.count, LilaUsageStore.maxRecentCount)
        XCTAssertEqual(decoded.first, "f9")
        let again = LilaUsageStore.recordingUse(of: "f5", in: raw)
        XCTAssertEqual(LilaUsageStore.decode(again).first, "f5")
        XCTAssertEqual(Set(LilaUsageStore.decode(again)).count, LilaUsageStore.decode(again).count)
    }

    func testFavoriteToggleRoundTrips() {
        let added = LilaUsageStore.togglingFavorite("page.ipaAudit", in: "")
        XCTAssertEqual(LilaUsageStore.decode(added), ["page.ipaAudit"])
        let removed = LilaUsageStore.togglingFavorite("page.ipaAudit", in: added)
        XCTAssertTrue(LilaUsageStore.decode(removed).isEmpty)
    }

    // MARK: Theme

    func testThemeModesRoundTripAndUnknownFallsBack() {
        for mode in LilaThemeMode.allCases {
            XCTAssertEqual(LilaThemeMode.stored(mode.rawValue), mode)
        }
        XCTAssertEqual(LilaThemeMode.stored("unknown-future-value"), .system)
        XCTAssertEqual(LilaThemeMode.defaultMode, .system)
        for savedMode in LilaThemeMode.allCases {
            let appearance = LilaTheme(mode: savedMode)
            XCTAssertEqual(appearance.background(for: .light), LilaColors.lightBackground)
            XCTAssertEqual(appearance.background(for: .dark), LilaColors.lightBackground)
        }
    }

    func testThemeSchemes() {
        XCTAssertNil(LilaThemeMode.system.preferredScheme)
        XCTAssertEqual(LilaThemeMode.light.preferredScheme, .light)
        XCTAssertEqual(LilaThemeMode.lavender.preferredScheme, .light)
        XCTAssertEqual(LilaThemeMode.dark.preferredScheme, .dark)
        XCTAssertEqual(LilaThemeMode.oled.preferredScheme, .dark)
        XCTAssertEqual(LilaThemeMode.aurora.preferredScheme, .dark)
    }

    func testNativeTokenMetrics() {
        XCTAssertEqual(NativeDesign.radiusTile, 24)
        XCTAssertEqual(NativeDesign.radiusPanel, 26)
        XCTAssertEqual(NativeDesign.radiusHero, 28)
        XCTAssertEqual(NativeDesign.rowHeight, 54)
        XCTAssertEqual(NativeDesign.rowHeightTwoLine, 66)
        XCTAssertEqual(NativeDesign.tabBarHeight, 62)
        XCTAssertEqual(LilaSpacing.cardRadius, NativeDesign.radiusPanel)
        XCTAssertEqual(LilaSpacing.tileRadius, NativeDesign.radiusTile)
        XCTAssertEqual(GlassTokens.cardRadius, NativeDesign.radiusPanel)
    }

    func testBrandHexParsing() {
        let brand = LilaColors.parseHex("#A78BFA")
        XCTAssertNotNil(brand)
        XCTAssertEqual(brand?.red ?? 0, 0xA7 / 255.0, accuracy: 0.001)
        XCTAssertEqual(brand?.green ?? 0, 0x8B / 255.0, accuracy: 0.001)
        XCTAssertEqual(brand?.blue ?? 0, 0xFA / 255.0, accuracy: 0.001)
        XCTAssertNil(LilaColors.parseHex("A78BFA"))
        XCTAssertNil(LilaColors.parseHex("#12345"))
        XCTAssertNil(LilaColors.parseHex("#GGGGGG"))
        XCTAssertNil(Color(lilaHex: "not-a-color"))
        XCTAssertNotNil(Color(lilaHex: "#6366F1"))
    }

    func testCustomAccentOnlyAppliesInCustomMode() {
        let custom = LilaTheme(mode: .custom, customAccentHex: "#6366F1")
        XCTAssertEqual(custom.accent, Color(lilaHex: "#6366F1"))
        let plain = LilaTheme(mode: .dark, customAccentHex: "#6366F1")
        XCTAssertEqual(plain.accent, LilaColors.brand)
    }

    func testStatusVocabularyCoversTaskBookStates() {
        // The nine shared states from the task book §10 plus the
        // honest not-checked / in-development states, and the
        // 5.5.0 acceptance addition: .updateAvailable, the OTA
        // "a newer version is published" badge used by the home
        // Smart Status card.
        XCTAssertEqual(Set(LilaFeatureStatus.allCases), [
            .available, .enabled, .notEnabled, .incompatible,
            .needsVerification, .needsPairing, .failed, .notChecked,
            .updateAvailable, .inDevelopment,
        ])
    }
}
