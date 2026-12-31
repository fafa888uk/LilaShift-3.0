// SPDX-License-Identifier: GPL-3.0-only
// Stage 8 acceptance tests (LilaShift 5.1.2, task book §9):
// the gaps the stage 6 (performance) and stage 7 (feature gaps)
// work left untested, plus the §9 checklist items no earlier
// suite pins down.
//
// Covered here:
//   - Reloc MFi retirement in the user-facing catalog (ids,
//     names, titles, descriptions, destinations — not just the
//     group test's id scan) and the DVT-only location group.
//   - Camlo honest titles (stage 7, §8.11) and their
//     preview-only card state.
//   - SessionPhase.recovering (stage 7, §8.4): the full
//     busy/live table and the per-phase dvt.status.* key
//     contract (the page renders one key per phase).
//   - Pairing diagnostics (fix20 / §2.2): the bind port and
//     the (redacted) published service name are recorded —
//     the two halves of the failure detail's domain/code.
//   - Home cache (stage 6, §7.1): a superseded refresh never
//     publishes a stale report.
//   - Long lists (stage 6, §7.3): the file browser lists and
//     measures 300 files completely and in order.
//   - Dynamic Type and Reduce Motion (§6.2): a page card
//     renders at the largest size and with motion off.
//
// Deliberately NOT asserted here (see the stage 8 record):
//   - The five DashboardV3SnapshotTests images the stage 3-5
//     home/catalog redesign invalidated — re-recorded in
//     stage 9, never worked around here.
//   - HomeBackgroundModel's memory-warning drop: same observer
//     pattern as PreviewImageCache (tested), but driving it
//     needs the global installation id + history directory,
//     which is not safely isolable in a unit test.
//   - SystemSettingsModel.canRestore: the model owns a
//     device-bound store with no injection; the store-level
//     .restore round-trip is covered by SystemSettingsTests.
//   - DVT pairing / live location on a real device: untested
//     until At verifies on hardware; nothing here claims it.
import CoreGraphics
import Foundation
import SwiftUI
import XCTest

@testable import GestaltX

@MainActor
final class Stage8AcceptanceTests: XCTestCase {

    // MARK: - Reloc MFi retirement (§3.1, §9)

    func testCatalogHasNoRelocOrMFiReference() {
        XCTAssertEqual(FeatureCatalog.allItems.count, FeatureCatalog.pageItems.count + PresetCatalog.all.count,
                       "The scan below must cover the whole catalog")
        for item in FeatureCatalog.allItems {
            for field in [item.id, item.chineseName, item.englishTitle, item.chineseDescription] {
                XCTAssertFalse(field.lowercased().contains("reloc"),
                               "\(item.id) still mentions Reloc: \(field)")
                XCTAssertFalse(field.lowercased().contains("mfi"),
                               "\(item.id) still mentions MFi: \(field)")
            }
        }
        XCTAssertEqual(DashboardV3Destination.allCases.count, 10,
                       "Ten destinations: the retired .virtualLocation case is gone")
        for destination in DashboardV3Destination.allCases {
            XCTAssertFalse(destination.rawValue.lowercased().contains("reloc"))
            XCTAssertFalse(destination.rawValue.lowercased().contains("virtual"))
        }
    }

    func testLocationGroupHoldsDVTAndNoReloc() {
        let items = FeatureCategoryGroup.locationDevice.items()
        let dvt = items.first { $0.id == "page.dvtLocation" }
        XCTAssertNotNil(dvt, "Group B must hold the DVT page")
        XCTAssertEqual(dvt?.destination, .dvtLocation)
        XCTAssertFalse(items.contains { $0.id.lowercased().contains("reloc") },
                       "Group B must not hold any Reloc item")
    }

    // MARK: - Camlo honest titles (stage 7, §8.11)

    func testCamloPagesUseHonestTitles() {
        let expected = [
            "page.camloVideo": "视频海报帧导出",
            "page.camloPreview": "试穿预览",
            "page.camloInstalled": "已导入壁纸管理",
        ]
        for (id, title) in expected {
            let item = FeatureCatalog.allItems.first { $0.id == id }
            XCTAssertEqual(item?.englishTitle, title,
                           "\(id) must carry the honest stage-7 title")
        }
        for item in FeatureCatalog.allItems {
            XCTAssertFalse(item.englishTitle.contains("120Hz"),
                           "\(item.id) still claims a 120Hz capability")
            XCTAssertFalse(item.englishTitle.contains("已装锁屏"),
                           "\(item.id) still claims an installed lock screen")
        }
        for item in FeatureCatalog.allItems where item.kind == .page {
            XCTAssertFalse(item.englishTitle.contains("Live"),
                           "\(item.id) still claims a Live lock screen")
        }
    }

    func testCamloHonestPagesArePreviewOnly() {
        for id in ["page.camloVideo", "page.camloPreview", "page.camloInstalled"] {
            guard let item = FeatureCatalog.allItems.first(where: { $0.id == id }) else {
                XCTFail("Missing catalog item \(id)")
                continue
            }
            let detail = FeatureCardDetailBuilder.detail(
                for: item, entry: nil, status: nil, deviceRead: false)
            XCTAssertTrue(detail.previewOnly, "\(id) must be preview-only")
            XCTAssertFalse(detail.modifiesSystem, "\(id) must not claim to modify the system")
            XCTAssertEqual(detail.status, .previewOnly,
                           "\(id) must show the preview-only status, not available")
        }
    }

    // MARK: - SessionPhase.recovering (stage 7, §8.4)

    func testSessionPhaseBusyAndLiveMapping() {
        let expected: [(DVTLocationViewModel.SessionPhase, Bool, Bool)] = [
            (.idle, false, false),
            (.verifying, true, false),
            (.connecting, true, false),
            (.handshaking, true, false),
            (.openingChannel, true, false),
            (.simulating, false, true),
            (.clearing, true, false),
            (.disconnected, false, false),
            (.failed, false, false),
            (.recovering, true, false),
        ]
        XCTAssertEqual(expected.count, 10, "Every phase must be in the table")
        for (phase, isBusy, isLive) in expected {
            XCTAssertEqual(phase.isBusy, isBusy, "\(phase) isBusy")
            XCTAssertEqual(phase.isLive, isLive, "\(phase) isLive")
        }
    }

    func testEveryNonFailedPhaseHasADistinctStatusKey() {
        // The DVT page renders one dvt.status.* key per phase
        // (failed renders the error's own message key instead).
        // If a key is renamed, the page and this contract must
        // change together — a silent rename would show the raw
        // key to the user.
        let mapping: [(DVTLocationViewModel.SessionPhase, String)] = [
            (.idle, DVTStrings.Status.idle),
            (.verifying, DVTStrings.Status.verifying),
            (.connecting, DVTStrings.Status.connecting),
            (.handshaking, DVTStrings.Status.handshaking),
            (.openingChannel, DVTStrings.Status.openingChannel),
            (.simulating, DVTStrings.Status.simulating),
            (.clearing, DVTStrings.Status.clearing),
            (.disconnected, DVTStrings.Status.disconnected),
            (.recovering, DVTStrings.Status.recovering),
        ]
        var keys: [String] = []
        for (phase, key) in mapping {
            XCTAssertTrue(key.hasPrefix("dvt.status."),
                          "\(phase) key must use the dvt.status. prefix: \(key)")
            XCTAssertFalse(key.contains(" "), "keys must not contain spaces: \(key)")
            keys.append(key)
        }
        XCTAssertEqual(Set(keys).count, keys.count, "status keys must be unique per phase")
        XCTAssertNotEqual(DVTStrings.Status.recovering, DVTStrings.Status.verifying,
                          "Recovering must never read as a fresh verifying pass")
    }

    func testStoppedOrDisconnectedSessionDoesNotDisplayEarlierLocationConfirmation() {
        typealias Phase = DVTLocationViewModel.SessionPhase
        XCTAssertEqual(Phase.simulating.visibleConfirmation(.confirmed), .confirmed)
        XCTAssertEqual(Phase.simulating.visibleConfirmation(.pending), .pending)
        for phase in [Phase.idle, .clearing, .disconnected, .failed, .recovering] {
            XCTAssertNil(phase.visibleConfirmation(.confirmed), "\(phase) must not show stale confirmation")
        }
    }

    // MARK: - Pairing diagnostics: name and port (§2.2)

    private var pairingStore: DVTPairingStore!

    override func setUp() {
        super.setUp()
        // Isolated Keychain namespace; never touches production
        // (and distinct from DVTPortCoreTests' prefix).
        pairingStore = DVTPairingStore(servicePrefix: "com.huami.gestultx.dvt.test-stage8")
        try? pairingStore.deleteAll()
        // The pairing diagnostics are a shared ring buffer;
        // each test starts from an empty log.
        DVTPairingDiagnostics.shared.clear()
    }

    override func tearDown() {
        try? pairingStore.deleteAll()
        pairingStore = nil
        super.tearDown()
    }

    /// Polls `condition` until it is true or `timeout` elapses.
    private func waitUntil(
        timeout: TimeInterval,
        condition: @escaping () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while await !condition() {
            if Date() >= deadline { return false }
            await Task.yield()
        }
        return true
    }

    func testPairingDiagnosticsRecordServiceNameAndPort() async throws {
        // §2.2: a publish must record the service name and the
        // port, not just the failure domain/code (the failure
        // detail is already pinned by
        // testPairingPublishFailureRecordsOnlyDomainAndCodeAndClosesListener).
        let runner = DVTPairingHostRunnerFake()
        let listener = DVTPairingListenerFake()
        let advertiser = DVTPairingAdvertiserFake()
        let host = DVTPairableHost(
            pairingStore: pairingStore,
            codeDelivery: DVTCodeDeliveryFake(),
            runner: runner,
            listenerFactory: { listener },
            advertiserFactory: { advertiser },
            keepAlive: DVTPairingKeepAliveFake(),
            diagnostics: DVTPairingDiagnostics.shared,
            configuration: DVTPairingAttemptConfiguration(
                countdown: 2, backstopGrace: 1,
                handshakeSilenceThreshold: 1, publishTimeout: 10))
        let attempt = Task { try await host.startPairing { _ in } }
        let waiting = await waitUntil(timeout: 5) { listener.acceptNextCount >= 1 }
        XCTAssertTrue(waiting, "host must reach the accept wait")
        listener.simulateConnection()
        let device = try await attempt.value
        XCTAssertEqual(device.udid, "udid-test")

        let entries = DVTPairingDiagnostics.shared.entries
        let bind = entries.last { $0.kind == .bindSucceeded }
        XCTAssertEqual(bind?.detail, "port 49999",
                       "The bind port must be recorded")
        let published = entries.last { $0.kind == .servicePublished }
        // "test-service" is 12 chars, so the redaction keeps
        // first 4 + … + last 4 ("test…vice"): the name is
        // recorded, the full identifier is never logged.
        XCTAssertEqual(published?.detail, "test…vice",
                       "The published service name must be recorded (redacted)")
        let preset = runner.setCodes.first ?? ""
        XCTAssertFalse(preset.isEmpty)
        let export = DVTPairingDiagnostics.shared.exportText()
        XCTAssertFalse(export.contains(preset), "no diagnostic entry may contain the code")
        XCTAssertFalse(export.contains("test-service"),
                       "the full service identifier must never be logged")
    }

    // MARK: - Home cache: superseded refresh (stage 6, §7.1)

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

    /// Waits until no refresh is in flight. Wall-clock deadline,
    /// not a yield count: how many yields a background refresh
    /// needs is unbounded under CI load (see
    /// HomeDiagnosticsCacheConcurrencyTests).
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

    func testSupersededRefreshNeverPublishesStaleReport() async throws {
        let cache = HomeDiagnosticsCache()
        let first = try snapshotA()
        let second = try snapshotB()

        // Establish the whole value the second refresh must land on.
        cache.refresh(snapshot: second, working: second.document, backups: [])
        await waitForIdle(cache)
        let reportB = try XCTUnwrap(cache.deviceReport)

        // A refresh for A, immediately superseded by one for B:
        // the cancelled pass must never publish, so the final
        // report is B's, not a stale A.
        cache.refresh(snapshot: first, working: first.document, backups: [])
        cache.refresh(snapshot: second, working: second.document, backups: [])
        await waitForIdle(cache)
        XCTAssertFalse(cache.isComputing)
        XCTAssertEqual(cache.deviceReport, reportB,
                       "A superseded refresh must never publish its stale report")
    }

    // MARK: - Long lists (stage 6, §7.3)

    func testFileBrowserListsThreeHundredFilesInOrder() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let expected = (0..<300).map { String(format: "file-%03d.txt", $0) }
        for name in expected {
            try Data("x".utf8).write(to: dir.appendingPathComponent(name))
        }
        let entries = W6FileBrowser.list(root: dir)
        XCTAssertEqual(entries.count, 300, "A 300-file folder must list completely")
        XCTAssertEqual(entries.map(\.name), expected, "Entries must come back in sorted order")
        XCTAssertTrue(entries.allSatisfy { !$0.isDirectory && $0.byteCount == 1 })
        let measured = W6FileBrowser.measureDirectory(dir)
        XCTAssertTrue(measured.reachable)
        XCTAssertFalse(measured.truncated, "300 files must not hit the measurement cap")
        XCTAssertEqual(measured.fileCount, 300)
        XCTAssertEqual(measured.byteCount, 300)
    }

    // MARK: - Dynamic Type and Reduce Motion (§6.2, render only)

    private func camloVideoDetail() throws -> FeatureCardDetail {
        let item = try XCTUnwrap(
            FeatureCatalog.allItems.first { $0.id == "page.camloVideo" })
        return FeatureCardDetailBuilder.detail(
            for: item, entry: nil, status: nil, deviceRead: false)
    }

    func testPageCardRendersAtLargestDynamicType() throws {
        // The preset-card path is covered by Stage345UITests;
        // this is the page-card path (no preset entry).
        // A no-crash render check only: pixel regression stays
        // with the snapshot suite (stage 9).
        let detail = try camloVideoDetail()
        try FeatureCardRenderAssertions.assertVisible(FeatureCardView(detail: detail)
            .environment(\.dynamicTypeSize, .accessibility5))
    }

    func testCardRendersWithReduceMotionEnabled() throws {
        // Render with animations disabled; the system Reduce Motion
        // preference itself remains a real-device check.
        let detail = try camloVideoDetail()
        try FeatureCardRenderAssertions.assertVisible(FeatureCardView(detail: detail), disablesAnimations: true)
    }
}

/// Check rendered SwiftUI pixels, not UIHostingController's private subviews.
@MainActor
enum FeatureCardRenderAssertions {
    static func assertVisible<Content: View>(
        _ content: Content, disablesAnimations: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let renderer = ImageRenderer(
            content: content.frame(width: 390, alignment: .leading)
                .transaction { transaction in
                    if disablesAnimations {
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                })
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage, "Expected SwiftUI to render the card", file: file, line: line)
        XCTAssertEqual(image.width, 390, file: file, line: line)
        XCTAssertGreaterThan(image.height, 0, file: file, line: line)

        let side = 96
        var raster = [UInt8](repeating: 0, count: side * side * 4)
        let visible = raster.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)))
            let first = bytes.loadUnaligned(as: UInt32.self)
            var hasVisiblePixel = false
            var hasVariation = false
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                hasVisiblePixel = hasVisiblePixel || bytes[offset + 3] != 0
                hasVariation = hasVariation || bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self) != first
            }
            return hasVisiblePixel && hasVariation
        }
        XCTAssertTrue(visible, "Expected visible, nonuniform card content", file: file, line: line)
    }
}
