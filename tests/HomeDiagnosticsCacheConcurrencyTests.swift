// SPDX-License-Identifier: GPL-3.0-only
//
// HomeDiagnosticsCacheConcurrencyTests.swift — concurrency safety
// tests for the shared home-diagnostics cache (Phase H, gap 3).
//
// The cache is @MainActor (it owns @Published state) and does its
// heavy work in a `Task.detached`; the tests prove, with the REAL
// cache and the REAL fixtures (no mock), that:
//   - Concurrent refreshes with identical inputs converge on one
//     deterministic final state (no crash, no stuck `isComputing`).
//   - Concurrent readers sampling the published report while
//     refreshes alternate between two snapshots never observe a
//     torn value: every sample is nil, the first snapshot's whole
//     report, or the second snapshot's whole report.
//   - A refresh triggered from a background task still publishes
//     on the main actor (the values arrive and are readable).
//
// Determinism: no sleeps, no timing assertions. Readers sample a
// bounded number of times with `Task.yield()` between samples;
// refreshes are issued a bounded number of times; the only
// assertions are membership in the set of legitimate whole
// values and the final converged state. A test fails (rather
// than hanging) if a refresh never finishes, via the wall-clock
// deadline in `waitForIdle` — a yield-count budget is not a
// duration: under CI load (947 tests in parallel on a few vCPUs)
// 5000 yields can elapse before the detached compute gets enough
// CPU, which flaked `testRefreshTriggeredFromBackgroundTaskPublishes`
// in Tests #482 (the refresh itself was fine; the budget expired).
import XCTest
#if AURORA55_PERF_EVIDENCE
import UIKit
#endif

@testable import GestaltX

@MainActor
final class HomeDiagnosticsCacheConcurrencyTests: XCTestCase {
    func testSharedEvaluationMatchesStandaloneChecksIncludingChangedDocument() throws {
        let original = try snapshotA()
        let changed = try snapshotB().document
        let workingCopies: [GestaltDocument?] = [nil, original.document, changed]
        for working in workingCopies {
            let inspection = try SafePatch.inspectHome(
                snapshot: original, currentDocument: working, backups: [], changeRecordCount: 7)
            let native = SafePatchProposal.isNativeAppleIntelligence(profile: try XCTUnwrap(inspection.report).profile)
            let proposals: [SafePatchProposal] = [
                .oneTap(nativeAppleIntelligence: native), .aiOnly(nativeAppleIntelligence: native), .esimRegion(),
            ]
            XCTAssertEqual(inspection.simulations.count, proposals.count)
            for proposal in proposals {
                let standalone = SafePatch.simulate(proposal: proposal, snapshot: original, currentDocument: working)
                XCTAssertEqual(inspection.simulations[proposal], standalone)
            }
        }
    }

    func testSharedEvaluationDoesNotInventAMissingSnapshot() throws {
        let inspection = try SafePatch.inspectHome(
            snapshot: nil, currentDocument: nil, backups: [], changeRecordCount: 0)
        XCTAssertNil(inspection.report)
        XCTAssertEqual(inspection.simulations.count, 3)
        XCTAssertTrue(inspection.simulations.values.allSatisfy { !$0.canProceed })
    }

    func testHomeEvaluationClockAndMemoryMetrics() throws {
        let snapshot = try snapshotA()
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]) {
            let result = try? SafePatch.inspectHome(
                snapshot: snapshot, currentDocument: snapshot.document, backups: [], changeRecordCount: 0)
            XCTAssertEqual(result?.simulations.count, 3)
        }
    }

    // MARK: - Fixtures (same fixtures as HomeDiagnosticsCacheTests)

    private func snapshotA() throws -> DocumentSnapshot {
        let document = try CoreModuleFixtures.document(
            extra: [
                GestaltKeys.productType: "iPhone18,1",
                GestaltKeys.regionCode: "LL",
            ],
            greenTea: false,
            notGreenTea: true,
            wapi: false
        )
        return CoreModuleFixtures.snapshot(document: document)
    }

    private func snapshotB() throws -> DocumentSnapshot {
        CoreModuleFixtures.snapshot(document: try CoreModuleFixtures.document())
    }

    // MARK: - Helpers

    /// Waits until no refresh is in flight. Wall-clock deadline,
    /// not a yield count: how many yields a background refresh needs
    /// is unbounded under CI load, so a yield budget is
    /// timing-fragile (Tests #482 flaked on it). The deadline only
    /// fails a refresh that genuinely never finishes, never a slow one.
    private func waitForIdle(_ cache: HomeDiagnosticsCache) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while cache.isComputing {
            if ContinuousClock.now >= deadline {
                XCTFail("HomeDiagnosticsCache did not finish refreshing within the time budget")
                return
            }
            await Task.yield()
        }
    }

    private func refreshAndWait(
        _ cache: HomeDiagnosticsCache,
        snapshot: DocumentSnapshot?,
        working: GestaltDocument?,
        backups: [BackupRecord]
    ) async {
        cache.refresh(snapshot: snapshot, working: working, backups: backups)
        await waitForIdle(cache)
    }

    // MARK: - Concurrent refreshes converge

    func testConcurrentRefreshesWithSameInputsConverge() async throws {
        let cache = HomeDiagnosticsCache()
        let snapshot = try snapshotA()

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await cache.refresh(
                        snapshot: snapshot, working: snapshot.document, backups: [])
                }
            }
        }
        await waitForIdle(cache)
        XCTAssertFalse(cache.isComputing)
        XCTAssertNotNil(cache.deviceReport)
        XCTAssertEqual(cache.deviceReport?.profile.regionCode.value, "LL")
        XCTAssertTrue(cache.backupVerifications.isEmpty)
        XCTAssertTrue(cache.stagedFeatureIDs.isEmpty)
    }

    // MARK: - Concurrent reads never observe a torn report

    func testConcurrentReadsNeverObserveATornReport() async throws {
        let cache = HomeDiagnosticsCache()
        let first = try snapshotA()
        let second = try snapshotB()

        // Establish the two whole values the cache may publish.
        await refreshAndWait(cache, snapshot: first, working: first.document, backups: [])
        let reportA = try XCTUnwrap(cache.deviceReport)
        await refreshAndWait(cache, snapshot: second, working: second.document, backups: [])
        let reportB = try XCTUnwrap(cache.deviceReport)
        XCTAssertNotEqual(reportA, reportB)

        await withTaskGroup(of: [LilaDeviceReport?].self) { group in
            for _ in 0..<8 {
                group.addTask {
                    var seen: [LilaDeviceReport?] = []
                    for _ in 0..<20 {
                        seen.append(await cache.deviceReport)
                        await Task.yield()
                    }
                    return seen
                }
            }
            // Alternate refreshes between the two snapshots while
            // the readers sample. The group body runs on the main
            // actor; each yield lets the refresh tasks apply.
            for _ in 0..<4 {
                cache.refresh(snapshot: first, working: first.document, backups: [])
                await Task.yield()
                cache.refresh(snapshot: second, working: second.document, backups: [])
                await Task.yield()
            }
            for await seen in group {
                for report in seen {
                    XCTAssertTrue(
                        report == nil || report == reportA || report == reportB,
                        "Reader observed a report that is neither snapshot's whole report")
                }
            }
        }
        await waitForIdle(cache)
        XCTAssertFalse(cache.isComputing)
        XCTAssertNotNil(cache.deviceReport)
    }

    // MARK: - Refresh from a background task publishes on the main actor

    func testRefreshTriggeredFromBackgroundTaskPublishes() async throws {
        let cache = HomeDiagnosticsCache()
        let snapshot = try snapshotA()

        await Task.detached {
            await cache.refresh(
                snapshot: snapshot, working: snapshot.document, backups: [])
        }.value
        await waitForIdle(cache)
        XCTAssertFalse(cache.isComputing)
        XCTAssertNotNil(cache.deviceReport)
        XCTAssertEqual(cache.deviceReport?.profile.regionCode.value, "LL")
    }
}

#if AURORA55_PERF_EVIDENCE
/// Opt-in local measurements; these do not claim to measure launch, GPU or FPS.
final class Aurora55CorePerformanceTests: XCTestCase {
    private func options() -> XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        return options
    }

    func testLocalStartupSettingsReadAndHomeAssembly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FeatureCatalogSettingsStore(directory: directory, deviceID: "fixture")
        try store.save(.defaults)
        let destinations = DashboardV3Destination.resolvedOrder("")
        let expected = HomeSectionID.sections(for: destinations)
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()], options: options()) {
            let loaded = store.load()
            XCTAssertNil(loaded.error)
            let sections = HomeSectionID.sections(for: DashboardV3Destination.resolvedOrder(""))
            XCTAssertEqual(sections, expected)
            let request = FeatureCatalogProjectionRequest(query: "", category: nil, riskLevel: nil, group: nil,
                settings: loaded.settings, sort: .byCategory, favoritesFirst: false, favoriteIDs: [])
            XCTAssertEqual((try? FeatureCatalogProjection.build(request))?.items.count, FeatureCatalog.allItems.count)
        }
    }

    @MainActor
    func testHomeDiagnosticsAssemblyAndCachedReads() async throws {
        let document = try CoreModuleFixtures.document()
        let snapshot = CoreModuleFixtures.snapshot(document: document)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = HomeDiagnosticsCache(historyContext: { (nil, directory) })
        cache.refresh(snapshot: snapshot, working: document, backups: [])
        let deadline = ContinuousClock.now + .seconds(10)
        while cache.isComputing, ContinuousClock.now < deadline { await Task.yield() }
        let expected = try XCTUnwrap(cache.deviceReport)
        XCTAssertFalse(cache.isComputing)
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()], options: options()) {
            for _ in 0..<1_000 {
                XCTAssertEqual(cache.deviceReport, expected)
                XCTAssertEqual(cache.simulations.count, 3)
            }
        }
    }

    func testCatalogAndAuroraSearchCorpus() {
        let edgeCases = ["", "  ", "壁纸", "WallPaper", "  PAGE.WALLPAPERSTUDIO  ", "Siri", "e\u{0301}",
                         "网络·中心🔍", String(repeating: "a", count: 512), "fixture-no-match-☃",
                         "w", "wa", "wall", "wallp", "wallpaper"]
        let catalog = FeatureCatalog.allItems
        let catalogRequests = (catalog.map(\.id) + edgeCases).map {
            FeatureCatalogProjectionRequest(query: $0, category: nil, riskLevel: nil, group: nil,
                settings: .defaults, sort: .byName, favoritesFirst: false, favoriteIDs: [])
        }
        let auroraQueries = LilaFeatureRegistry.all.map(\.id) + LilaFeatureRegistry.aliases.keys.sorted() + edgeCases
        let expected = catalogRequests.map { FeatureCatalog.search($0.query).count }
        let expectedAurora = auroraQueries.map { LilaFeatureRegistry.search($0).count }
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()], options: options()) {
            let counts = catalogRequests.map { (try? FeatureCatalogProjection.build($0))?.items.count ?? -1 }
            XCTAssertEqual(counts, expected)
            XCTAssertEqual(auroraQueries.map { LilaFeatureRegistry.search($0).count }, expectedAurora)
        }
    }

    func testMGKeysSearchIndexBuildAndWarmQuery() {
        XCTAssertFalse(MGKeysTable.matching("DynamicIsland").isEmpty)
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()], options: options()) {
            let index = MGKeysTable.buildSearchIndex()
            XCTAssertEqual(index.count, MGKeysTable.searchableCount)
            XCTAssertFalse(MGKeysTable.matching("DynamicIsland").isEmpty)
            XCTAssertTrue(MGKeysTable.matching("fixture-no-match-☃").isEmpty)
        }
    }

    func testStructuredLogProjectionAndFilterReuse() throws {
        let kinds: [OperationEventKind] = [.readSucceeded, .guardLayoutUnresolved, .readFailed]
        let marker = "00008150-000C0C5A14D2401C"
        let events = (0..<10_000).map { i -> OperationEvent in
            let id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                 UInt8(i >> 8), UInt8(truncatingIfNeeded: i)))
            return OperationEvent(id: id, date: Date(timeIntervalSince1970: 1_800_000_000 + Double(i)),
                kind: kinds[i % kinds.count], detail: "fixture duplicate UniqueDeviceID=\(marker)")
        }
        let lines = (0..<10_000).map { $0 % 2 == 0 ? "malformed [[[ ☃" : "fixture duplicate" }
        let snapshot = OperationLogSnapshot(events: events, freeTextLines: lines)
        let request = StructuredLogRequest(snapshot: snapshot, filter: .unfiltered)
        var errorFilter = StructuredLogFilter(keyword: "duplicate")
        errorFilter.levels = [.error]
        let filtered = StructuredLogRequest(snapshot: snapshot, filter: errorFilter)
        let verified = try StructuredLogProjection.build(request, previous: nil)
        XCTAssertEqual(verified.total, 20_000)
        XCTAssertFalse(verified.visible.contains { $0.detail.contains(marker) })
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()], options: options()) {
            let full = try? StructuredLogProjection.build(request, previous: nil)
            let errors = try? StructuredLogProjection.build(filtered, previous: full)
            XCTAssertEqual(full?.visible.count, 20_000)
            XCTAssertEqual(errors?.visible.count, 3_333)
        }
    }

    @MainActor
    func testPreviewDownsampleCacheReadAndInvalidation() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let input = UIGraphicsImageRenderer(size: CGSize(width: 2048, height: 3072), format: format).pngData { ctx in
            ctx.cgContext.setFillColor(UIColor.blue.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 2048, height: 3072))
        }
        let data = try XCTUnwrap(DisplayThumbnail.bytes(input))
        let image = try XCTUnwrap(UIImage(data: data))
        let cache = PreviewImageCache(maxCount: 40)
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()], options: options()) {
            XCTAssertNotNil(DisplayThumbnail.bytes(input))
            for key in 0..<80 { cache.store(image, for: key) }
            XCTAssertEqual(cache.count, 40)
            for key in 0..<80 { XCTAssertEqual(cache.image(for: key) != nil, key >= 40) }
            cache.removeAll()
            XCTAssertEqual(cache.decodedBytes, 0)
        }
    }
}
#endif
