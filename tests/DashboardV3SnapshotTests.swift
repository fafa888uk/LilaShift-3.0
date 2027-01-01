// SPDX-License-Identifier: GPL-3.0-only
//
// DashboardV3SnapshotTests.swift — SnapshotTesting UI regression
// tests for the LilaShift home and its secondary navigation
// destinations (Phase H, gaps 1, 4, 6).
//
// Snapshot the shipping Aurora home and dashboard destinations. Preserve the
// existing device-unread, populated, narrow and Dynamic Type scenarios.
// Previously recorded classic home references remain historical fixtures,
// not approval for the new UI. Only Aurora names intentionally start fresh.
import SnapshotTesting
import SwiftUI
import XCTest

@testable import GestaltX

@MainActor
final class DashboardV3SnapshotTests: XCTestCase {

    // MARK: - Fixtures (same fixture as ViewSnapshotTests)

    /// Identity printed in the committed diagnostics reference.
    private struct DiagnosticsSnapshotIdentity: DeviceIdentitySource {
        let productType: String? = nil
        let osVersion: String? = "27.2.0"
        let osBuild: String? = "24B8117"
    }

    private func populatedManager() throws -> GestaltManager {
        let manager = GestaltManager()
        let document = try CoreModuleFixtures.document(
            extra: [
                "productType": "iPhone18,1",
                "regionCode": "LL",
            ],
            greenTea: false,
            notGreenTea: true,
            wapi: false
        )
        let snapshot = CoreModuleFixtures.snapshot(document: document)
        manager.loadSnapshotForTests(snapshot)
        return manager
    }

    /// The fixed capture time for the Restore snapshot. The
    /// fingerprint card renders "Recorded <time>" from the capture,
    /// so a live clock makes the snapshot differ on every run.
    /// 2026-11-14 17:54:30 UTC is the minute the committed
    /// "v3-restore-populated" reference was recorded in, and the CI
    /// simulator runs in UTC, so the frozen text renders as
    /// "Nov 14, 2026 at 5:54 PM" and the reference stays valid —
    /// no re-record needed. The digest is unaffected: it already
    /// excludes `recordedAt` (see DeviceFingerprint).
    private static let fingerprintRecordedAt = Date(timeIntervalSince1970: 1_794_678_870)

    // MARK: - Snapshot helper

    /// Asserts an image snapshot of a home surface with the fixed
    /// P5 layout (light traits, display scale 2, `record: .missing`)
    /// and `drawHierarchyInKeyWindow: true` (required for Liquid
    /// Glass — see ViewSnapshotTests). `width` defaults to the
    /// 390pt phone width; pass 320 for the small-screen test.
    /// `contentSize` adds a Dynamic Type trait when set.
    ///
    /// Settling (Tests #196/#208/#210 flake): the harness renders
    /// the view synchronously in the same block as its first
    /// appearance — it never disables animations and never lets
    /// the runloop turn before drawing (swift-snapshot-testing
    /// 1.19.7, `snapshotView`). The captures are 16-bit Display P3
    /// images of live iOS 26 Liquid Glass, and the same code +
    /// baselines failed a different 1–3 snapshots on each run
    /// (Accessibility, Dark, Tools, Unlock rotating), always with
    /// sub-8-bit differences confined to glass surfaces — the
    /// committed PNGs themselves differ by at most Delta-E 1.5 and
    /// would pass the 0.98 threshold. So the captures were taken
    /// before the render pipeline had settled, not because the
    /// content changed. The two settles below are test-only and
    /// image-neutral (the settled state is the reference state —
    /// these tests pass on most runs): `.wait` lets the runloop
    /// turn so the previous test's teardown commits and the shared
    /// key window / compositor quiesces before the fresh controller
    /// is drawn; the transaction kills any implicit animation
    /// mid-flight during the synchronous draw. Thresholds
    /// are unchanged (precision 1, perceptualPrecision 0.98), no
    /// test is skipped, no baseline is re-recorded.
    ///
    /// Note: an earlier revision also set
    /// `.environment(\.accessibilityReduceMotion, true)`, but that
    /// key path is read-only and `View.environment` requires a
    /// writable key path, so it does not compile (Tests #215) and
    /// was removed. Nothing is lost: the app's two Reduce Motion
    /// readers (press scale, statusText) do not animate in a
    /// snapshot, so the two remaining settles still address the
    /// settle mechanism.
    ///
    /// CPU diffing (Tests #220): settling fixed Accessibility and
    /// Dark, but Tools/Unlock kept failing identically on #210 and
    /// #220 with byte-identical captures — the settle had zero
    /// effect on them. Root cause is the library's perceptual
    /// comparison, which thresholds the CILabDeltaE image with a
    /// Metal kernel (MPSImageThresholdBinary) whenever Metal is
    /// available. On GitHub's virtualized runners the Metal device
    /// is host-dependent: the same pixels measure at most Delta-E
    /// 1.52 yet the harness reports max Delta-E 13.1. So the
    /// comparison itself flips between hosts, not the rendering.
    /// This helper therefore uses `.cpuPerceptualImage`
    /// (tests/CPUImageDiffing.swift), which computes CIE76 Delta-E
    /// in pure Swift on the CPU — no Core Image filter, no Metal
    /// kernel, no GPU. Thresholds are unchanged (precision 1,
    /// perceptualPrecision 0.98, i.e. Delta-E <= 2.0 for every
    /// pixel); only the computation path changes, from
    /// host-dependent Metal to deterministic CPU.
    private func assertV3Snapshot<V: View>(
        _ view: V, named name: String,
        width: CGFloat = 390,
        contentSize: UIContentSizeCategory? = nil,
        appearance: UIUserInterfaceStyle = .light,
        file: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line
    ) {
        var traits: [UITraitCollection] = [
            UITraitCollection(userInterfaceStyle: appearance),
            UITraitCollection(displayScale: 2),
        ]
        if let contentSize {
            traits.append(UITraitCollection(preferredContentSizeCategory: contentSize))
        }
        assertSnapshot(
            of: view
                .transaction { $0.animation = nil },
            as: .wait(
                for: 0.5,
                on: .cpuPerceptualImage(
                    drawHierarchyInKeyWindow: true,
                    precision: 1,
                    perceptualPrecision: 0.98,
                    layout: .fixed(width: width, height: 844),
                    traits: UITraitCollection(traitsFrom: traits)
                )
            ),
            named: name,
            record: .missing,
            file: file,
            testName: testName,
            line: line
        )
    }

    /// The same home as the app. Fix its external readings, not its layout.
    private func home(populated: Bool) -> some View {
        let state = AuroraHomeSnapshotInputs(
            versionLabel: "5.5.0 (55000007)",
            model: "iPhone 17", system: "iOS 27.2", architecture: "arm64",
            hardwareID: "iPhone18,3", battery: populated ? "78%" : AL("Not Checked"),
            // The live card shows available bytes only; its label already
            // identifies the value. Never fabricate a total disk capacity.
            storage: populated ? "186 GB" : AL("Not Checked"),
            network: populated ? "Wi-Fi" : AL("Not Checked"),
            networkStatus: populated ? .available : .notChecked,
            pairing: populated ? L("dvt.pairing.success") : AL("Not Checked"),
            favoriteIDs: populated ? ["classic.fields"] : [],
            recentIDs: populated ? ["classic.backups"] : []
        )
        // Mirror the one production environment object the home
        // reads: AuroraRootView injects a FeatureSupportCenter,
        // and the home's row-style cards — the layout Dynamic
        // Type accessibility sizes select — read it through
        // FeatureSupportBadgeView. Without it the accessibility
        // snapshot crashed with "No ObservableObject of type
        // FeatureSupportCenter found" (CI run 6b37f215) while the
        // compact-card sizes, which never render a badge, passed.
        // The centre is built on its own fixture manager so the
        // rest of this harness's environment stays exactly as the
        // other home snapshots have always rendered with.
        let center = FeatureSupportCenter(document: GestaltManager(),
                                          diagnostics: HomeDiagnosticsCache())
        return NavigationStack { AuroraHomeView(snapshotInputs: state, selectCategory: { _ in }) }
            .environmentObject(center)
    }

    /// One secondary destination, rendered through the real
    /// navigation builder, in a NavigationStack with the manager.
    private func destination(_ section: DashboardV3Destination, _ manager: GestaltManager) -> some View {
        NavigationStack { AuroraDashboardPage(destination: section) }
            .environmentObject(manager)
    }

    // MARK: - Gap 1: the home

    func testV3HomeBrandDarkSnapshot() {
        assertV3Snapshot(home(populated: true).environment(\.colorScheme, .dark),
                         named: "aurora-home-brand-dark", appearance: .dark)
    }

    func testV3BrandConnectionAndSigningComponentsSnapshot() {
        let view = VStack(spacing: 26) {
            LilaVPNOrbit(connected: false, pending: true, symbol: "power")
            LilaSignatureBanner(title: "LilaShift", value: "Not verified", detail: "Installed app")
            LilaSignatureBanner(title: "Apple Watch", value: "Not paired", detail: "", symbol: "applewatch")
        }.padding(.horizontal, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LilaBrandCanvas()).environment(\.colorScheme, .dark)
        assertV3Snapshot(view, named: "aurora-brand-components", appearance: .dark)
    }

    func testV3HomeUnreadSnapshot() {
        assertV3Snapshot(home(populated: false), named: "aurora-home-unread")
    }

    func testV3HomePopulatedSnapshot() throws {
        assertV3Snapshot(home(populated: true), named: "aurora-home-populated")
    }

    // MARK: - Gap 1: the secondary navigation destinations

    func testV3UnlockDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.unlock, try populatedManager()),
            named: "v3-unlock-populated")
    }

    // Stage 14: the three new one-tap family pages, each with only
    // its own card. No committed reference exists yet — `record:
    // .missing` records the first run on CI. The unlock and tools
    // references below are re-recorded for the same reason (their
    // content changed); see the Stage 14 implementation record.
    func testV3AIOnlyDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.aiOnly, try populatedManager()),
            named: "v3-aionly-populated")
    }

    func testV3SiriAIModeDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.siriAIMode, try populatedManager()),
            named: "v3-siriaimode-populated")
    }

    func testV3ESIMRegionDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.esimRegion, try populatedManager()),
            named: "v3-esimregion-populated")
    }

    func testV3DiagnosticsDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.diagnostics, try populatedManager())
                .environment(\.lilaDeviceIdentity, DiagnosticsSnapshotIdentity()),
            named: "v3-diagnostics-populated")
    }

    func testV3RestoreDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.restore, try populatedManager())
                .environment(\.fingerprintRecordedAt, Self.fingerprintRecordedAt),
            named: "aurora-restore-populated")
    }

    func testV3PresetsDestinationSnapshot() throws {
        let settings = PersonalizationSettings.defaults
        let defaultRequest = FeatureCatalogProjectionRequest(
            query: "", category: nil, riskLevel: nil, group: nil,
            settings: .defaults, sort: settings.catalogSort,
            favoritesFirst: settings.favoritesFirst, favoriteIDs: [])
        let projection = try FeatureCatalogProjection.build(defaultRequest)
        XCTAssertFalse(projection.items.isEmpty)
        assertV3Snapshot(
            destination(.presets, try populatedManager())
                .environment(\.featureCatalogSnapshotProjection, projection),
            named: "aurora-presets-populated")
    }

    func testV3ToolsDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.advanced, try populatedManager()),
            named: "aurora-tools-populated")
    }

    // MARK: - Gap 6: small screen (320pt wide)

    func testV3HomePopulatedNarrowSnapshot() throws {
        assertV3Snapshot(
            home(populated: true),
            named: "aurora-home-populated-narrow-320",
            width: 320)
    }

    // MARK: - Gap 4: accessibility Dynamic Type
    //
    // Keep the real system Dynamic Type trait and inspect the production
    // layout rather than reproducing its columns in the test host.

    func testV3HomePopulatedAccessibilitySnapshot() throws {
        assertV3Snapshot(
            home(populated: true),
            named: "aurora-home-populated-accessibility",
            contentSize: .accessibilityExtraLarge)
    }

    func testV3HomeWideSnapshot() {
        assertV3Snapshot(home(populated: true), named: "aurora-home-wide-1024", width: 1024)
    }

}
