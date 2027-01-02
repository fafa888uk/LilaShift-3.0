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
    @MainActor
    func testCategoryNotesAreLazyLocalizedAndInvalidatedWithSignals() {
        let cache = FeatureCatalogRequestCache()
        var evaluations = 0
        func lookup(_ id: String, _ text: String?, locale: String = "zh-Hans") -> String? {
            cache.note(id, language: locale) { evaluations += 1; return text }
        }
        for _ in 0..<120 {
            XCTAssertEqual(lookup("vpn", "待检查"), "待检查")
            XCTAssertNil(lookup("wifi", nil))
        }
        XCTAssertEqual(evaluations, 2)
        cache.invalidateNotes()
        XCTAssertEqual(lookup("vpn", "已验证"), "已验证")
        XCTAssertEqual(lookup("vpn", "Verified", locale: "en"), "Verified")
        XCTAssertEqual(evaluations, 4)
    }

    func testDashboardUsesActualWidthAndContentSize() {
        for width: CGFloat in [320, 360, 375, 390, 402, 420, 430, 440, 600, 744, 768, 834, 1024, 1366] {
            let band = HomeDashboardLayout.Band(width: width)
            let normal = HomeDashboardLayout(band: band, type: .large)
            XCTAssertEqual(normal.split, width >= 752)
            XCTAssertEqual(normal.stackLinks, width < 365)
            XCTAssertFalse(normal.stackMetrics)
            XCTAssertEqual(normal.columns, 3)
            let scaled = HomeDashboardLayout(band: band, type: .xLarge)
            XCTAssertFalse(scaled.split)
            XCTAssertTrue(scaled.stackLinks)
            XCTAssertEqual(scaled.columns, 2)
            let accessibility = HomeDashboardLayout(band: band, type: .accessibility3)
            XCTAssertFalse(accessibility.split)
            XCTAssertTrue(accessibility.stackLinks && accessibility.stackMetrics)
            XCTAssertEqual(accessibility.columns, 1)
        }
    }

    func testHomeTimeLabelsDistinguishExpiredShortAndUnknownDates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func remaining(_ seconds: TimeInterval) -> String {
            HomeDashboardLayout.timeLeft(until: now.addingTimeInterval(seconds), now: now)
        }
        XCTAssertNotEqual(remaining(0), remaining(1))
        XCTAssertEqual(remaining(0), remaining(-1))
        XCTAssertTrue(remaining(30).contains("1"))
        XCTAssertTrue(remaining(61).contains("2"))
        XCTAssertTrue(remaining(7_200).contains("2"))
        XCTAssertTrue(remaining(172_800).contains("2"))
        XCTAssertNotEqual(remaining(.infinity), remaining(0))
    }

    func testLanguageLookupIsCachedUntilInvalidationEvenDuringRead() {
        let cache = SharedLocalization.SystemLanguageCache()
        var reads = 0
        for _ in 0..<1000 {
            let result = cache.value { reads += 1; return ["en-US"] }
            XCTAssertEqual(result.code, "en")
        }
        XCTAssertEqual(reads, 1)
        cache.invalidate()
        _ = cache.value { reads += 1; cache.invalidate(); return ["fr-FR"] }
        XCTAssertEqual(cache.value { reads += 1; return ["ja-JP"] }.code, "ja")
        XCTAssertEqual(reads, 3)
    }

    func testCancellableDirectorySearchPreservesOrdering() async {
        let request = LilaSearchRequest("  VPN  ", order: "")
        XCTAssertEqual(request.query, "vpn")
        let expected = LilaToolDirectory.search(request.query, order: "").map(\.id)
        let found = await request.matches { query, order in LilaToolDirectory.search(query, order: order) }
        XCTAssertEqual(found?.map(\.id), expected)
        let cancelled = Task { await request.matches { _, _ in [] } }
        cancelled.cancel()
        let value = await cancelled.value
        XCTAssertNil(value)
    }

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

    func testLoopbackResponseWinsOverLateInterfaceAndReplacementInvalidatesOldProbe() {
        var health = PairingChannelHealth()
        let check = health.begin()
        health.finish(id: check, reading: .readable, interface: false, response: true, probeRequested: true)
        XCTAssertEqual(health.serviceAnswered, true)
        XCTAssertNil(health.lastFailure)
        let old = health.begin()
        health.noteSave()
        health.finish(id: old, reading: .absent, interface: true, response: true, probeRequested: true)
        XCTAssertNil(health.serviceAnswered)
        XCTAssertNil(health.lastCheck)
        XCTAssertEqual(health.saved, true)
        XCTAssertEqual(health.reading, .unknown)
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

    @MainActor
    func testLocalSummaryStartsAllIndependentReadsBeforeWaitingForAnyResult() async {
        // A barrier, not a latency threshold: serialising any pair keeps
        // the third read from starting until this test releases the gate.
        let disk = expectation(description: "disk reader started")
        let pair = expectation(description: "pairing reader started")
        let grants = expectation(description: "signing reader started")
        let gate = AsyncStream<Void>.makeStream()
        let held = Task { for await _ in gate.stream { break } }
        let refresh = Task {
            await HomeSummaryRefresh.run(
                storage: { disk.fulfill(); await held.value },
                pairing: { pair.fulfill(); await held.value },
                signing: { grants.fulfill(); await held.value })
        }
        await fulfillment(of: [disk, pair, grants], timeout: 5)
        gate.continuation.finish()
        let outcome = await refresh.value
        XCTAssertNotNil(outcome.elapsed)
        XCTAssertEqual(HomeSummaryRefresh.label(for: .microseconds(990)), "<1 ms")
        XCTAssertEqual(HomeSummaryRefresh.label(for: .milliseconds(1)), "1 ms")
        XCTAssertEqual(HomeSummaryRefresh.label(for: .milliseconds(1_125)), "1125 ms")
    }

    @MainActor
    func testCancelledSummaryNeverProducesAFreshTimingReceipt() async {
        let started = expectation(description: "reading local summary")
        let gate = AsyncStream<Void>.makeStream()
        let refresh = Task {
            await HomeSummaryRefresh.run(storage: {
                started.fulfill()
                for await _ in gate.stream { break }
            }, pairing: {}, signing: {})
        }
        await fulfillment(of: [started], timeout: 5)
        let swallowedBefore = HomeSummaryRefreshLedger.shared
            .count(of: .runCancelledBeforeReceipt)
        refresh.cancel()
        gate.continuation.finish()
        let result = await refresh.value
        // The exit is named, not just nil: the cancellation was
        // swallowed at the end of the run, and the ledger
        // counted it — the two facts the flake investigation
        // could not separate when the run reported `nil`.
        XCTAssertEqual(result, .cancelledBeforeReceipt)
        XCTAssertNil(result.elapsed)
        XCTAssertEqual(HomeSummaryRefreshLedger.shared
            .count(of: .runCancelledBeforeReceipt), swallowedBefore + 1)
    }

    func testManualCapacityRefreshWinsAndFailedReadRetriesEarlier() throws {
        let start = ContinuousClock.now
        var reading = HomeCapacityReading()
        XCTAssertNil(reading.sampledAt)
        let automatic = try XCTUnwrap(reading.begin(force: false, now: start))
        let manual = try XCTUnwrap(reading.begin(force: true, now: start))
        reading.finish("12 GB", ticket: manual, now: start)
        reading.finish("1 GB", ticket: automatic, now: start)
        XCTAssertEqual(reading.value, "12 GB")
        XCTAssertNil(reading.begin(force: false, now: start.advanced(by: .seconds(59))))
        XCTAssertNotNil(reading.begin(force: false, now: start.advanced(by: .seconds(60))))
        let retry = try XCTUnwrap(reading.begin(force: true, now: start))
        reading.finish(nil, ticket: retry, now: start)
        XCTAssertNil(reading.value)
        XCTAssertNil(reading.begin(force: false, now: start.advanced(by: .seconds(4))))
        XCTAssertNotNil(reading.begin(force: false, now: start.advanced(by: .seconds(5))))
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
        XCTAssertEqual(cards.map(\.id),
                       ["dash.unlock", "page.modifiedValues", "page.healthCenter", "page.appSourceStore"])
        // Since 16faed9 the defaults deliberately include two
        // home-section entries (health center, app source store):
        // Layout pins a quick action out of its home section, so
        // nothing renders twice — the no-repeat invariant is what
        // must hold here (the layout-level pinning itself is
        // asserted in the Layout test below).
        XCTAssertEqual(Set(cards.map(\.id)).count, cards.count)
        XCTAssertTrue(LilaUsageStore.shortcuts("").isEmpty)
        // Aliases canonicalize, unknown ids drop, and entries
        // fixed on Home (fixedDisplayedIDs — dash.aiOnly is in
        // the common section, extra.nodeSubscription resolves to
        // the network hub's status row) never consume a shortcut
        // slot. Local backups are NOT fixed on Home since the
        // 2027-01-01 layout ruling, so page.backups may take a
        // shortcut slot again.
        XCTAssertEqual(LilaUsageStore.shortcuts("unknown,extra.nodeSubscription,page.wallpaperStudio,page.backups,dash.aiOnly").map(\.id),
                       ["page.wallpaperStudio", "page.backups"])
        XCTAssertEqual(LilaUsageStore.shortcuts(LilaUsageStore.recommended + ",page.appearance").count, 4)
    }

    func testDefaultQuickActionsResolve() {
        XCTAssertEqual(LilaFeatureRegistry.defaultQuickActionIDs, [
            "dash.aiOnly", "dash.esimRegion", "extra.networkHub",
            "page.appGlass", "page.duoAdaptation", "page.networkProbe",
            "page.funCacheClean", "page.dvtLocation", "page.facetStatusBar",
            "page.wallpaperStudio", "page.autoRestore",
        ])
        for id in LilaFeatureRegistry.defaultQuickActionIDs {
            XCTAssertNotNil(LilaFeatureRegistry.feature(id: id),
                            "Quick action \(id) must resolve in the registry")
        }
    }

    func testHomeCoreCategoriesKeepFixedOrderAndResolve() {
        // Layout ruling (2027-01-01): Home carries exactly one
        // curated section — the five headline features in the
        // owner's order (AI unlock, eSIM, virtual location,
        // signing, beautify) plus model spoofing — and everything
        // else lives in the Tools directory. The ten scenario
        // sections of 58000062 are retired.
        XCTAssertEqual(AuroraHomeCore.sections.map(\.id), ["common"])
        let sections = AuroraHomeCore.sections
        XCTAssertEqual(sections.first?.entryIDs,
                       ["dash.aiOnly", "page.esimWizard", "page.dvtLocation",
                        AuroraHomeCore.signingID, "page.beautify", "extra.modelSpoof"])
        XCTAssertEqual(sections.first?.entryIDs.first, "dash.aiOnly")
        XCTAssertTrue(sections.first?.entryIDs.contains(AuroraHomeCore.signingID) == true)
        XCTAssertTrue(sections.allSatisfy { !$0.entryIDs.isEmpty })
        XCTAssertEqual(AuroraHomeCore.orderedIDs, sections.flatMap(\.entryIDs))
        XCTAssertEqual(Set(AuroraHomeCore.orderedIDs).count, AuroraHomeCore.orderedIDs.count)
        XCTAssertEqual(Set(AuroraHomeCore.orderedIDs), AuroraHomeCore.featureIDs)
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

    func testHomeEntriesResolveOnceInTheFullDirectory() {
        let directory = LilaToolDirectory.defaults.map(\.id)
        XCTAssertEqual(Set(directory), Set(LilaFeatureRegistry.visible.map(\.id)))
        XCTAssertEqual(Set(directory).count, directory.count)
        XCTAssertTrue(AuroraHomeCore.featureIDs.isSubset(of: Set(directory)))
        XCTAssertTrue(AuroraHomeCore.featureIDs.contains(AuroraHomeCore.signingID))
        for id in AuroraHomeCore.featureIDs {
            XCTAssertTrue(LilaFeatureRegistry.search(id).contains { $0.id == id }, id)
        }
    }

    func testEssentialsOrderMigratesAliasesAndKeepsWatchWithoutDuplicateServices() {
        // The essentials are the one Home section's entries
        // (2027-01-01 layout ruling). Saved orders naming retired
        // essentials — watch pairing, local backups, the network
        // hub — no longer migrate into the grid: those features
        // live in the Tools directory now, and orderedEssentials
        // drops anything outside the current essential set rather
        // than resurrecting a second surface for them.
        let defaults = AuroraHomeCore.orderedEssentials("")
        XCTAssertEqual(defaults,
                       ["dash.aiOnly", "page.esimWizard", "page.dvtLocation",
                        AuroraHomeCore.signingID, "page.beautify", "extra.modelSpoof"])
        let custom = AuroraHomeCore.orderedEssentials("page.watchPairing,classic.backups,extra.networkHub,page.watchPairing,unknown,page.backups")
        XCTAssertEqual(custom, defaults)
        XCTAssertEqual(Set(custom), Set(defaults))
        XCTAssertEqual(custom.count, Set(defaults).count)
        XCTAssertFalse(defaults.contains("extra.networkHub"))
        XCTAssertFalse(custom.contains("page.watchPairing"))
        XCTAssertFalse(custom.contains("page.backups"))
        // A saved order made only of current essentials keeps the
        // user's order and drops duplicates.
        let reordered = AuroraHomeCore.orderedEssentials("page.beautify,home.signing,page.beautify")
        XCTAssertEqual(Array(reordered.prefix(2)), ["page.beautify", "home.signing"])
        XCTAssertEqual(Set(reordered), Set(defaults))
        // The retired essentials still resolve in the directory
        // and through search — leaving Home is not removal.
        for query in ["手表", "手錶", "watchOS"] {
            XCTAssertTrue(LilaFeatureRegistry.search(query).contains { $0.id == "page.watchPairing" })
        }
        XCTAssertFalse(LilaFeatureRegistry.search("移除温控").contains { $0.id == "page.systemTweaks" })
    }

    func testPinnedHomeEntriesDoNotRepeatOrLeaveEmptyHeadings() {
        // Since the 2027-01-01 layout ruling Home has exactly one
        // section, so there are no remaining sections at all: the
        // no-repeat / no-empty-heading invariant is structural.
        // The network check and egress probe the old network
        // section carried live in the Tools directory's network
        // group now (see testCatalogOrderAndHiddenAliasesRespectCategories).
        let pinned: Set<String> = ["page.appSourceStore", "extra.networkHub", "page.dvtLocation"]
        let rest = AuroraHomeCore.remainingSections(pinned: pinned)
        XCTAssertTrue(rest.isEmpty)
        XCTAssertFalse(rest.contains { $0.entryIDs.isEmpty })
        XCTAssertTrue(AuroraHomeCore.remainingSections(pinned: []).isEmpty)
        XCTAssertEqual(AuroraHomeCore.sections.dropFirst().flatMap(\.entryIDs), [])
        XCTAssertEqual(AuroraHomeCore.featureIDs, AuroraHomeCore.commonIDs)
        XCTAssertEqual(Set(AuroraHomeCore.orderedIDs), AuroraHomeCore.featureIDs)
    }

    func testToolGroupsKeepFixedOrderWithoutEmptyCategories() {
        XCTAssertEqual(LilaToolGroup.allCases,
                       [.system, .backup, .signing, .network, .device, .display, .automation, .apps,
                        .personalization, .creative, .files, .maintenance, .diagnostics, .experimental, .more])
        let listing = LilaToolDirectory.Listing(order: "", hidden: "")
        XCTAssertEqual(listing.groups, LilaToolGroup.allCases)
        let curated = LilaToolGroup.allCases.flatMap(\.orderedIDs)
        XCTAssertEqual(curated.count, Set(curated).count)
        XCTAssertEqual(Set(curated), Set(LilaFeatureRegistry.visible.map(\.id)))
        for group in listing.groups {
            let rows = LilaToolDirectory.visible(order: "", hidden: "", group: group)
            XCTAssertEqual(rows.map(\.id), group.orderedIDs)
            XCTAssertTrue(rows.allSatisfy { $0.auroraDestination != nil })
        }
        XCTAssertEqual(curated, LilaToolDirectory.defaults.map(\.id))
    }

    func testHomeLayoutResolvesAliasesAndSharesExactlyOneSlotPerFeature() {
        let favorites = ["page.backups", "classic.backups", "extra.networkHub", "dash.dvtLocation",
                         "page.dvtLocation", "missing", "classic.about"]
        for enabled in [true, false] {
            let layout = AuroraHomeCore.Layout(
                gridEnabled: enabled,
                shortcuts: " dash.aiOnly, classic.backups, extra.nodeSubscription,extra.networkHub,extra.studio ",
                favoriteIDs: favorites,
                recentIDs: ["extra.studio", "classic.about", "page.ipaAudit", "missing", "page.appearance",
                            "page.appearance", "extra.nodeSubscription"])
            // Aliases canonicalize before slotting: classic.backups
            // is page.backups, extra.studio is page.wallpaperStudio,
            // extra.nodeSubscription is the network hub. The hub and
            // the common section are fixed on Home (fixedDisplayedIDs),
            // so neither a shortcut, a saved favorite nor a recent
            // visit may give them a second entry. Local backups are
            // not fixed on Home: with the shortcut grid on, the
            // backups shortcut takes the slot and the favorite drops;
            // with it off, the favorite stands and the wallpaper
            // studio visit lands in recents instead.
            XCTAssertEqual(layout.quick.map(\.id),
                           enabled ? ["page.backups", "page.wallpaperStudio"] : [])
            XCTAssertEqual(layout.favorites.map(\.id),
                           enabled ? ["classic.about"] : ["page.backups", "classic.about"])
            XCTAssertEqual(layout.recent.map(\.id),
                           enabled ? ["page.ipaAudit", "page.appearance"]
                                   : ["page.wallpaperStudio", "page.ipaAudit", "page.appearance"])
            // Home has no sections below the common one anymore.
            XCTAssertTrue(layout.remaining.isEmpty)
            XCTAssertFalse(layout.remaining.contains { $0.entryIDs.isEmpty })
            let pinned = (layout.quick + layout.favorites + layout.recent).map(\.id)
            let shown = Array(AuroraHomeCore.commonIDs) + pinned + layout.remaining.flatMap(\.entryIDs)
            XCTAssertEqual(Set(shown).count, shown.count)
            XCTAssertEqual(Set(shown), AuroraHomeCore.featureIDs.union(
                ["page.backups", "page.wallpaperStudio", "classic.about",
                 "page.ipaAudit", "page.appearance"]))
        }
    }

    func testEachHomeSectionKeepsItsRelativeOrderInOneDirectoryGroup() {
        // The 58000062 scenario regrouping (923584e) deliberately
        // decoupled Home sections from the directory groups: a
        // section now mixes groups (device = system + network +
        // device) and sorts high-frequency entries first, so the
        // old positional zip — section N mirroring group N in the
        // group's own order — no longer holds by design. What the
        // regrouping must preserve is the membership invariant:
        // every home entry belongs to exactly one directory group,
        // so the directory and Home can never show it twice or
        // lose it between them.
        let curated = LilaToolGroup.allCases.flatMap(\.orderedIDs)
        for section in AuroraHomeCore.sections.dropFirst() {
            for id in section.entryIDs {
                XCTAssertEqual(curated.filter { $0 == id }.count, 1,
                               "\(id) must sit in exactly one directory group")
            }
        }
        for legacy in LilaFeatureRegistry.all {
            guard let target = LilaFeatureRegistry.feature(id: legacy.id) else {
                return XCTFail("Missing target: \(legacy.id)")
            }
            XCTAssertEqual(LilaToolGroup.group(for: legacy), LilaToolGroup.group(for: target), legacy.id)
        }
    }

    func testTaskGroupsKeepHardwareAndMaintenanceSeparateAndPreserveOldOrder() throws {
        let homes: [(String, LilaToolGroup)] = [
            ("dash.aiOnly", .system), ("dash.esimRegion", .system), ("page.watchPairing", .device),
            ("page.globalRefresh", .display), ("page.customResolution", .display),
            ("page.profilesTool", .maintenance), ("page.keyCatalog", .maintenance),
            ("page.appSounds", .apps), ("page.xInAppGlass", .apps), ("home.signing", .signing)
        ]
        for (id, expected) in homes {
            let feature = try XCTUnwrap(LilaFeatureRegistry.feature(id: id), id)
            XCTAssertEqual(LilaToolGroup.group(for: feature), expected, id)
        }
        let userIDs = ["page.systemTweaks", "page.watchPairing", "page.globalRefresh", "page.appSounds"]
        let directory = LilaToolDirectory.Listing(order: userIDs.joined(separator: ","), hidden: "")
        XCTAssertEqual(directory.flat.prefix(userIDs.count).map(\.id), userIDs)
        XCTAssertTrue(directory.allowsCustom)
        XCTAssertEqual(directory.afterReordering(.all), .custom)
        XCTAssertEqual(directory.members[.signing]?.first?.id, AuroraHomeCore.signingID)
    }

    func testDirectoryDropsExhaustedGroupsAndRecoversTheActiveFilter() {
        for group in LilaToolGroup.allCases {
            let hidden = LilaUsageStore.encode(group.orderedIDs)
            let listing = LilaToolDirectory.Listing(order: "stale", hidden: hidden)
            XCTAssertEqual(listing.groups, LilaToolGroup.allCases.filter { $0 != group })
            XCTAssertNil(listing.members[group])
            XCTAssertEqual(listing.resolved(.group(group)), .all)
            XCTAssertEqual(listing.resolved(.custom), .all)
            XCTAssertEqual(listing.groups.flatMap { listing.members[$0] ?? [] }, listing.flat)
            XCTAssertEqual(listing.flat.count + group.orderedIDs.count, LilaToolDirectory.ids.count)
        }
        let allHidden = LilaUsageStore.encode(LilaToolDirectory.defaults.map(\.id))
        let empty = LilaToolDirectory.Listing(order: "page.backups", hidden: allHidden)
        XCTAssertTrue(empty.groups.isEmpty && empty.flat.isEmpty)
        XCTAssertEqual(empty.resolved(.custom), .all)
        XCTAssertEqual(LilaToolDirectory.search("classic.backups", order: "").map(\.id), ["page.backups"])
    }

    func testCustomOrderDistinguishesCategoryMovesFromFlatMovesAndReset() {
        let order = " page.ipaAudit,extra.studio, page.signingHealth, page.wallpaperStudio,stale"
        let moved = LilaToolDirectory.Listing(order: order, hidden: " classic.backups ,page.backups")
        XCTAssertEqual(moved.flat.prefix(3).map(\.id), ["page.ipaAudit", "page.wallpaperStudio", "page.signingHealth"])
        XCTAssertEqual(moved.members[.signing]?.prefix(2).map(\.id), ["page.ipaAudit", "page.signingHealth"])
        XCTAssertEqual(moved.flat.count, LilaToolDirectory.ids.count - 1)
        XCTAssertEqual(moved.afterReordering(.all), .custom)
        XCTAssertEqual(moved.resolved(.all), .all)
        XCTAssertEqual(moved.resolved(.group(.signing)), .group(.signing))
        let within = LilaToolDirectory.Listing(order: "dash.esimRegion,dash.aiOnly", hidden: "")
        XCTAssertEqual(within.afterReordering(.all), .all)
        XCTAssertEqual(within.afterReordering(.group(.system)), .group(.system))
        let reset = LilaToolDirectory.Listing(order: "", hidden: "")
        XCTAssertEqual(reset.afterReordering(.custom), .all)
        XCTAssertEqual(reset.flat, LilaToolDirectory.defaults)
    }

    func testCreationShelfPreservesRoutesAndBringsVideoToTheFirstRow() throws {
        let registered = LilaFeatureRegistry.features(in: .studio)
        let ordered = LilaStudioShelf.ordered(Array(registered.reversed()) + registered)
        let featured = LilaStudioShelf.featuredIDs
        XCTAssertEqual(Set(featured).count, featured.count)
        XCTAssertEqual(ordered.prefix(featured.count).map(\.id), featured)
        XCTAssertEqual(ordered.prefix(2).map(\.id), ["page.wallpaperStudio", "page.camloVideo"])
        XCTAssertEqual(ordered.count, registered.count)
        let groups = Dictionary(grouping: ordered) { LilaStudioShelf.Group.group($0.id) }
        let grouped = LilaStudioShelf.Group.allCases.flatMap { groups[$0] ?? [] }
        XCTAssertEqual(grouped.map(\.id).sorted(), registered.map(\.id).sorted())
        XCTAssertEqual(groups[.compose]?.prefix(2).map(\.id), ["page.wallpaperStudio", "page.camloVideo"])
        XCTAssertFalse(featured.contains("page.brightnessWrite"))
        XCTAssertEqual(LilaStudioShelf.ordered(registered.filter { $0.id == "page.brightnessWrite" }).map(\.id),
                       ["page.brightnessWrite"])
        for feature in ordered {
            XCTAssertNotNil(feature.auroraDestination)
            XCTAssertFalse(LilaStudioShelf.title(for: feature).isEmpty)
        }
        XCTAssertEqual(try XCTUnwrap(LilaFeatureRegistry.feature(id: "page.camloVideo")).auroraDestination, .creative(.camloVideo))
        for needle in ["视频壁纸", "视频海报帧导出", "video wallpaper", "video poster frame export"] {
            let results = LilaFeatureRegistry.search(needle, category: .studio)
            XCTAssertEqual(results.filter { $0.id == "page.camloVideo" }.count, 1, needle)
        }
    }

    func testCatalogSearchMatchesCurrentAndLegacyTitlesAndKeepsOrderForTies() {
        let order = "page.camloVideo,extra.studio,page.wallpaperCatalog,page.facetBackups"
        for (id, current, old) in [
            ("page.appGlass", "应用液态玻璃", "微信液态玻璃"),
            ("page.networkProbe", "网络环境检测", "网络诊断"),
            ("page.wallpaperStudio", "壁纸与视频壁纸", "壁纸工坊"),
            ("page.batteryPower", "充电速率", "电池功率诊断"),
            ("page.personalization", "整理工具", "工具排序")
        ] {
            for query in [current, old] {
                let matches = LilaToolDirectory.search(query, order: order).filter { $0.id == id }
                XCTAssertEqual(matches.count, 1, query)
            }
        }
        for item in LilaFeatureRegistry.all {
            let results = LilaToolDirectory.search(item.id.uppercased(), order: order)
            XCTAssertEqual(results.first?.id, LilaFeatureRegistry.canonicalID(item.id), item.id)
            XCTAssertEqual(Set(results.map(\.id)).count, results.count)
        }
        let related = LilaToolDirectory.search("page.camlo", order: order)
        XCTAssertEqual(related.first?.id, "page.camloVideo")
        XCTAssertEqual(LilaToolDirectory.search("Backups", order: order).first?.id, "page.backups")
    }

    func testCatalogOrderAndHiddenAliasesRespectCategories() {
        let order = "page.dvtLocation,page.ipaAudit,extra.nodeSubscription,extra.networkHub,page.networkProbe"
        let rows = LilaToolDirectory.visible(order: order, hidden: "dash.dvtLocation", group: .network)
        // page.barkPush joined the network group after this test
        // was written; unlisted in the saved order, it keeps its
        // curated place at the end of the group.
        XCTAssertEqual(rows.map(\.id), ["extra.networkHub", "page.networkProbe", "page.networkCheck", "page.egressProbe", "page.barkPush"])
        XCTAssertFalse(rows.contains { $0.id == "page.ipaAudit" })
        XCTAssertEqual(LilaFeatureRegistry.feature(id: "dash.dvtLocation")?.id, "page.dvtLocation")
        XCTAssertEqual(LilaToolDirectory.ordered("invalid"), LilaToolDirectory.defaults)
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

    /// Evidence for release review: inventory, not a claim that the hardware path ran.
    /// Only compile-time catalog labels and IDs are emitted. No device or user state.
    func testCanonicalEntryInventoryIncludesEveryCurrentPageAndPreset() throws {
        let defaults = UserDefaults.standard
        let original = defaults.string(forKey: LilaLanguage.storageKey)
        defer {
            if let original { defaults.set(original, forKey: LilaLanguage.storageKey) }
            else { defaults.removeObject(forKey: LilaLanguage.storageKey) }
        }
        let baseline = LilaFeatureRegistry.visible
        let routes = Set(baseline.map { $0.id + ":" + $0.routeID })
        for language in ["en", "zh-Hant-TW", "zh-Hans"] {
            defaults.set(language, forKey: LilaLanguage.storageKey)
            let localized = LilaFeatureRegistry.visible
            XCTAssertEqual(localized.count, baseline.count, language)
            XCTAssertEqual(Set(localized.map { $0.id + ":" + $0.routeID }), routes, language)
            XCTAssertTrue(localized.allSatisfy { !$0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, language)
        }
        XCTAssertEqual(LilaLanguage.selected, "zh-Hans")
        let visible = LilaFeatureRegistry.visible
        let pages = FeatureCatalog.pageItems
        let presets = FeatureCatalog.presetItems
        let pageIDs = Set(pages.map(\.id))
        XCTAssertFalse(pageIDs.isEmpty)
        XCTAssertEqual(pageIDs.count, pages.count)
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count)
        XCTAssertTrue(pageIDs.isSubset(of: Set(LilaFeatureRegistry.all.map(\.id))))
        for f in visible {
            let destination = try XCTUnwrap(f.auroraDestination, f.id)
            XCTAssertFalse(f.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, f.id)
            XCTAssertEqual(LilaFeatureRegistry.canonicalID(f.id), f.id)
            let group = LilaToolGroup.group(for: f).rawValue
            let kind = pageIDs.contains(f.id) ? "page" : "route"
            let entry = [kind, f.id, f.displayName, group, destination.identifier, f.status.rawValue]
            print("LILA_DIRECTORY_V1 " + (try JSONEncoder().encode(entry)).base64EncodedString())
        }
        for item in presets {
            let entry = ["preset", item.id, item.chineseName, item.category.rawValue, item.destination.rawValue, "preset"]
            print("LILA_DIRECTORY_V1 " + (try JSONEncoder().encode(entry)).base64EncodedString())
        }
        print("LILA_DIRECTORY_TOTAL \(visible.count) \(presets.count) \(LilaFeatureRegistry.aliases.count)")
    }

    func testResourceTrendsUseOneToolAndMigrateFavoritesWithoutLosingSearch() {
        let old = "page.liveCharts", current = "page.resourceMonitor"
        XCTAssertEqual(LilaFeatureRegistry.features(ids: [old, current]).map(\.id), [current])
        XCTAssertEqual(LilaFeatureRegistry.canonicalID(old), current)
        XCTAssertFalse(LilaFeatureRegistry.visible.contains { $0.id == old })
        for term in ["实时监控图表", "Live Charts", "资源监控", old] {
            XCTAssertEqual(LilaFeatureRegistry.search(term).filter { $0.id == current }.count, 1, term)
        }
    }

    func testEveryRegistrationResolvesToExactlyOneVisibleDestination() {
        let ids = LilaFeatureRegistry.all.map(\.id)
        let aliases = LilaFeatureRegistry.aliases
        let canonical = Set(ids).subtracting(aliases.keys)
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertTrue(Set(aliases.keys).isSubset(of: Set(ids)))
        XCTAssertTrue(Set(aliases.values).isSubset(of: canonical))
        XCTAssertEqual(Set(LilaFeatureRegistry.visible.map(\.id)), canonical)
        XCTAssertFalse(ids.contains("page.watchGestalt"))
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
            ("page.liveCharts", .official(.resourceMonitor)),
            ("page.resourceMonitor", .official(.resourceMonitor)),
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
        XCTAssertEqual(main.count + LilaToolDirectory.shortLinks.count, tools.count)
        XCTAssertEqual(Set(main.map(\.id)).count, main.count)
        XCTAssertEqual(Set(tools.map(\.id)).subtracting(main.map(\.id)), LilaToolDirectory.shortLinks)
        XCTAssertEqual(Set(LilaToolDirectory.defaults.filter { $0.category == .profile }.map(\.id)),
                       Set(LilaFeatureRegistry.features(in: .profile).map(\.id)))
        XCTAssertEqual(LilaToolDirectory.defaults.count, Set(LilaToolDirectory.defaults.map(\.id)).count)
        XCTAssertTrue(tools.allSatisfy { $0.auroraDestination != nil })
    }

    func testEveryVisibleFeatureHasACuratedToolGroup() {
        // Uncurated entries fell into 设置与更多 at the end
        // (CarPlay 壁纸 on device); every visible feature must
        // have a curated group position.
        let curated = Set(LilaToolGroup.allCases.flatMap(\.orderedIDs))
        XCTAssertEqual(Set(LilaFeatureRegistry.visible.map(\.id)).subtracting(curated), [])
        XCTAssertEqual(LilaToolGroup.group(for: LilaFeatureRegistry.feature(id: "page.carPlayWallpaper")!), .creative)
    }

    func testToolDirectoryRetainsCustomOrderAndFillsInMissingItems() {
        let order = "classic.backups,unknown,page.backups,page.ipaAudit,extra.studio,page.ipaAudit"
        let ids = LilaToolDirectory.ordered(order).map(\.id)
        XCTAssertEqual(Array(ids.prefix(2)), ["page.backups", "page.ipaAudit"])
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertEqual(Set(ids), Set(LilaToolDirectory.defaults.map(\.id)))
        XCTAssertTrue(Set(LilaFeatureRegistry.features(in: .tools).map(\.id)).isSubset(of: Set(ids)))
        XCTAssertEqual(ids[2], "page.wallpaperStudio") // extra.studio alias
        XCTAssertEqual(LilaToolDirectory.ordered(""), LilaToolDirectory.defaults)
    }

    func testHiddenToolsRemainSearchableAndDoNotBreakGroupSelection() {
        let hidden = "classic.backups,page.backups,missing"
        XCTAssertEqual(LilaToolDirectory.hiddenIDs(hidden), ["page.backups"])
        let backups = LilaToolDirectory.visible(order: "", hidden: hidden, group: .backup)
        XCTAssertFalse(backups.isEmpty)
        XCTAssertFalse(backups.contains { $0.id == "page.backups" })
        XCTAssertTrue(backups.allSatisfy { LilaToolGroup.group(for: $0) == .backup })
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
        XCTAssertTrue(Set(studioIDs).isSubset(of: LilaToolDirectory.ids))
        let sorting = LilaFeatureRegistry.feature(id: "page.personalization")
        XCTAssertEqual(sorting?.category, .profile)
        XCTAssertNotEqual(sorting?.displayName, "系统个性化")
        XCTAssertNotEqual(sorting?.displayName, "System Personalization")
        XCTAssertTrue(LilaFeatureRegistry.search("工具排序")
            .contains { $0.id == "page.personalization" })
        XCTAssertTrue(LilaFeatureRegistry.search("系统个性化")
            .contains { $0.id == "page.personalization" },
                      "The old name stays searchable after the rename")
        for group in LilaToolGroup.allCases {
            XCTAssertFalse(LilaToolDirectory.visible(order: "", hidden: "", group: group).isEmpty)
        }
    }

    func testEachPresetCanBeFoundAndReopenedFromTheDirectory() throws {
        let presets = FeatureCatalog.presetItems
        XCTAssertFalse(presets.isEmpty)
        for preset in presets {
            for query in [preset.id, preset.chineseName, preset.englishTitle] {
                let hits = LilaToolDirectory.search(query, order: "").filter { $0.id == "dash.presets" }
                XCTAssertEqual(hits.count, 1, query)
                let match = try XCTUnwrap(hits.first?.presetMatch, query)
                XCTAssertTrue(FeatureCatalog.search(match.query, in: presets).contains { $0.id == preset.id }, query)
            }
        }
        XCTAssertNotNil(LilaFeatureRegistry.search(" ＷＡＰＩ ").first { $0.presetMatch != nil })
        XCTAssertNil(LilaFeatureRegistry.search("WAPI PWM").first { $0.presetMatch != nil })
        XCTAssertNil(LilaFeatureRegistry.feature(id: "dash.presets")?.presetMatch)
        XCTAssertFalse(LilaFeatureRegistry.search("WAPI", category: .network).contains { $0.id == "dash.presets" })
    }

    func testPresetSearchContextStaysOnItsCatalogTrail() {
        var navigation = AuroraProductNavigation()
        let catalog = AuroraCatalogRoute(featureID: "dash.presets", presetQuery: "wapi")
        let unrelated = AuroraCatalogRoute(featureID: "page.backups", presetQuery: "wapi")
        navigation.replaceTrail([catalog, unrelated], for: .home)
        XCTAssertEqual(navigation.trail(for: .home), [catalog, AuroraCatalogRoute(featureID: "page.backups")])
        navigation.replaceTrail([catalog, unrelated, AuroraCatalogRoute(featureID: "dash.presets")], for: .home)
        XCTAssertEqual(navigation.trail(for: .home), [catalog])
        XCTAssertTrue(navigation.trail(for: .tools).isEmpty)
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
        let limit = LilaUsageStore.maxRecentCount
        let ids = LilaToolDirectory.defaults.prefix(limit + 2).map(\.id)
        guard limit > 2, ids.count > limit else {
            return XCTFail("The fixture must exceed the recents limit")
        }
        XCTAssertEqual(Set(ids).count, ids.count)
        var raw = ""
        for id in ids {
            raw = LilaUsageStore.recordingUse(of: id, in: raw)
        }
        let expected = Array(ids.reversed().prefix(limit))
        let decoded = LilaUsageStore.decode(raw)
        XCTAssertEqual(decoded.count, limit)
        XCTAssertEqual(decoded, expected)
        let revisit = expected[limit / 2]
        let again = LilaUsageStore.recordingUse(of: revisit, in: raw)
        XCTAssertEqual(LilaUsageStore.decode(again), [revisit] + expected.filter { $0 != revisit })
        let stale = "gone,extra.studio, page.wallpaperStudio, " + raw
        let fixed = LilaUsageStore.recordingUse(of: "classic.backups", in: stale)
        // Either pinned entry may already occur anywhere in the new directory.
        // Moving it must free the old slot *before* the cap is applied.
        let pinned = ["page.backups", "page.wallpaperStudio"]
        let remaining = expected.filter { !pinned.contains($0) }
        let actual = LilaUsageStore.decode(fixed)
        XCTAssertEqual(actual, Array((pinned + remaining).prefix(limit)))
        XCTAssertEqual(Set(actual).count, actual.count)
        XCTAssertEqual(LilaUsageStore.recordingUse(of: "missing", in: raw), raw)
        XCTAssertEqual(Set(LilaUsageStore.decode(again)).count, LilaUsageStore.decode(again).count)
    }

    func testRecentAliasesFreeSlotsBeforeTruncationRegardlessOfCatalogOrder() {
        let pinned = ["page.backups", "page.wallpaperStudio"]
        let limit = LilaUsageStore.maxRecentCount
        let others = Array(LilaToolDirectory.defaults.map(\.id).filter { !pinned.contains($0) }.prefix(limit))
        XCTAssertEqual(others.count, limit)
        for index in 0...others.count {
            var prior = others
            prior.insert(contentsOf: ["page.backups", "classic.backups", "extra.studio"], at: index)
            let legacy = (["unknown", "extra.studio", " page.wallpaperStudio "] + prior).joined(separator: ",")
            let updated = LilaUsageStore.recordingUse(of: "classic.backups", in: legacy)
            XCTAssertEqual(LilaUsageStore.decode(updated), Array((pinned + others).prefix(limit)), "index \(index)")
            XCTAssertEqual(LilaUsageStore.recordingUse(of: "page.backups", in: updated), updated)
        }
    }

    func testFavoriteToggleRoundTrips() {
        XCTAssertEqual(LilaUsageStore.togglingFavorite("missing", in: "page.backups"), "page.backups")
        XCTAssertEqual(LilaUsageStore.togglingFavorite("classic.backups", in: " stale, page.backups,extra.studio "),
                       "page.wallpaperStudio")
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
