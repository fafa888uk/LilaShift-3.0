// SPDX-License-Identifier: GPL-3.0-only
//
// DashboardV3SnapshotTests.swift — SnapshotTesting UI regression
// tests for the LilaShift home and its secondary navigation
// destinations (Phase H, gaps 1, 4, 6).
//
// What is snapshotted (12 image snapshots, all `record: .missing`
// for first-run recording on CI — see ViewSnapshotTests for how
// references are created and committed):
//   - DashboardV3Home (the 8-section home, summaries only):
//     unread manager / populated fixture manager, light, 390x844.
//   - One snapshot per secondary destination, rendered through
//     the real Aurora dashboard destination builder:
//     unlock,
//     AI-only, Siri AI Mode, eSIM & region, diagnostics, restore,
//     presets, tools. Populated manager, light, 390x844. The
//     destination views are ScrollViews, so a fixed-size snapshot
//     captures the top of the page only; that is still a regression
//     guard for the page's header and first cards.
//   - Small screen (gap 6): the populated home at 320pt wide —
//     the home's summary tiles must wrap, not truncate, the status
//     text at that width.
//   - Accessibility Dynamic Type (gap 4): the populated home with
//     an accessibility content-size trait. The home grid collapses
//     to one column at accessibility sizes (see `DashboardV3Home`);
//     the recorded reference shows the one-column layout, so a
//     regression back to two columns changes pixels and fails.
//
// These do NOT conflict with the 8 pending re-records in
// ViewSnapshotTests (Phase C shadow removal, Phase F status badge,
// Phase E sort/hide section): those are different views with
// different snapshot names, in a different test class (separate
// reference directory). Nothing here re-records or weakens them.
//
// Determinism: same fixture discipline as ViewSnapshotTests — the
// fixed CoreModuleFixtures snapshot (iPhone18,1 Air, region LL,
// eSIM on), an unread manager for the empty states, no live device
// read, no clock, fixed size and traits, `drawHierarchyInKeyWindow:
// true` (Liquid Glass needs it — see ViewSnapshotTests).
// The Restore destination is the one exception to "no clock": its
// fingerprint card renders a "Recorded" time from the live capture,
// so that test freezes it with `fingerprintRecordedAt` (below) —
// without the freeze the reference differs on every run
// (Tests #196: reference "Nov 14, 2026 at 5:54 PM", re-run ~6:17 PM).
// The home reads its section order from
// `LilaShift.v3.dashboardOrder` in UserDefaults; the test host
// has no value stored, so the default order applies.
import SnapshotTesting
import SwiftUI
import XCTest

@testable import GestaltX

@MainActor
final class DashboardV3SnapshotTests: XCTestCase {

    // MARK: - Fixtures (same fixture as ViewSnapshotTests)

    private func unreadManager() -> GestaltManager {
        GestaltManager()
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
        file: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line
    ) {
        var traits: [UITraitCollection] = [
            UITraitCollection(userInterfaceStyle: .light),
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

    /// The home in a NavigationStack, with a placeholder
    /// destination: the home only shows NavigationLinks, so the
    /// destination content is never rendered here.
    private func home(_ manager: GestaltManager) -> some View {
        NavigationStack {
            DashboardV3Home { _ in Text("Destination") }
        }
        .environmentObject(manager)
    }

    /// One secondary destination, rendered through the real
    /// navigation builder, in a NavigationStack with the manager.
    private func destination(_ section: DashboardV3Destination, _ manager: GestaltManager) -> some View {
        NavigationStack { AuroraDashboardPage(destination: section) }
            .environmentObject(manager)
    }

    // MARK: - Gap 1: the home

    func testV3HomeUnreadSnapshot() {
        assertV3Snapshot(home(unreadManager()), named: "v3-home-unread")
    }

    func testV3HomePopulatedSnapshot() throws {
        assertV3Snapshot(home(try populatedManager()), named: "v3-home-populated")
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
            destination(.diagnostics, try populatedManager()),
            named: "v3-diagnostics-populated")
    }

    func testV3RestoreDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.restore, try populatedManager())
                .environment(\.fingerprintRecordedAt, Self.fingerprintRecordedAt),
            named: "v3-restore-populated")
    }

    func testV3PresetsDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.presets, try populatedManager()),
            named: "v3-presets-populated")
    }

    func testV3ToolsDestinationSnapshot() throws {
        assertV3Snapshot(
            destination(.advanced, try populatedManager()),
            named: "v3-tools-populated")
    }

    // MARK: - Gap 6: small screen (320pt wide)

    func testV3HomePopulatedNarrowSnapshot() throws {
        assertV3Snapshot(
            home(try populatedManager()),
            named: "v3-home-populated-narrow-320",
            width: 320)
    }

    // MARK: - Gap 4: accessibility Dynamic Type
    //
    // .accessibilityExtraLarge is DynamicTypeSize.accessibility3:
    // the home grid must collapse to one column at this size.
    // The structural rule itself lives in the private `columns`
    // of DashboardV3Home, so this snapshot is the guard: a
    // regression to two columns changes the recorded pixels.

    func testV3HomePopulatedAccessibilitySnapshot() throws {
        assertV3Snapshot(
            home(try populatedManager()),
            named: "v3-home-populated-accessibility",
            contentSize: .accessibilityExtraLarge)
    }
}


// Historical visual compatibility fixture only. The app no longer ships
// or routes to this home. Keep its existing regression images and traits.
/// The home, restructured (Phase D) into summary sections that show
/// summaries only — the full cards live on the destination pages —
/// and redesigned (LilaShift 5.1.2 stage 3, task book §4.1) into
/// eight display sections, most important first:
///
/// 1. My Device — the read / re-read card (inline, unchanged).
/// 2. Device Status — region, eSIM, Apple Intelligence and health
///    score at a glance; "Unknown" when the device has not been
///    read, never a fabricated state.
/// 3. Common Features — the user's favorites from the unified
///    catalog (at most three), or the four preset groups when there
///    are no favorites yet. Each tile opens its destination page.
/// 4. Smart Enhancements — the one-tap unlock and AI summary
///    tiles, in the user's destination order.
/// 5. Diagnostics Summary — the security-diagnosis summary only
///    (health score and simulation); the full diagnostic cards are
///    never rendered on the home.
/// 6. Recent Activity — the last used catalog items (at most four),
///    most recent first; an honest empty state when there is none.
/// 7. Pending Items — staged changes, pending restarts, modified
///    values, a missing backup, a health score that needs
///    attention; an honest empty state when there is none.
/// 8. All Features — entry tiles for backups, the catalog, tools,
///    official tools and DVT, in the user's destination order, so
///    every destination stays reachable from the home.
///
/// The section order is fixed (§4.1); the destination-backed
/// blocks inside sections 4, 5 and 8 follow the user's
/// destination order (`HomeSectionID.resolvedSections`): reordering
/// destinations in the Sort sheet reorders those blocks and tiles.
/// Summaries show "Unknown" / "Not read yet" when the device has
/// not been read — never a fabricated state. Layout uses
/// `GlassTokens` throughout (one source of truth for radii,
/// spacing, padding, icon sizes and text styles); the app follows
/// the system appearance, and Dynamic Type collapses the grids to
/// one column at accessibility sizes so text wraps instead of
/// overlapping or clipping.
struct DashboardV3Home<DestinationView: View>: View {
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics: HomeDiagnosticsCache?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("LilaShift.v3.dashboardOrder") private var savedOrder = ""
    /// The in-app home background (Stage 8): the wallpaper the user
    /// chose in the Wallpaper Library, or nil for the default
    /// lavender gradient. In-app only — never the system wallpaper.
    @StateObject private var homeBackground = HomeBackgroundModel()
    @State private var showingReorder = false
    @State private var favoriteIDs: [String] = []
    @State private var catalogSettings = FeatureCatalogSettings.defaults
    /// The cached recent-use tiles (at most four, most recent
    /// first). The pipeline behind them (a linear scan of the
    /// 58-item catalog per recent id) used to run on every body
    /// evaluation; it now runs only when the catalog settings are
    /// reloaded or a use is recorded (stage 6, TASKBOOK §7.3).
    /// Unknown ids (a removed feature) are skipped, so a stored
    /// list never resurrects one.
    @State private var recentItems: [FeatureCatalogItem] = []

    /// Recomputes the cached recent-use tiles from the current
    /// catalog settings. Called only when those settings are
    /// reloaded or a use is recorded — not on every body
    /// evaluation.
    private func reloadRecentItems() {
        recentItems = Array(catalogSettings.recentIDs.compactMap { id in
            FeatureCatalog.allItems.first { $0.id == id }
        }.prefix(4))
    }

    /// The cached common-features tiles: the user's favorites,
    /// ordered by the single catalog rule (favorites first, then
    /// custom order, then recent use, then category order), at most
    /// three — or the four preset groups when there are no favorites
    /// yet. The pipeline behind them (58-item filter + sort) is
    /// deterministic in `favoriteIDs` and `catalogSettings`, so it
    /// is computed only when those inputs are reloaded — not on
    /// every body evaluation, which used to rerun it on any
    /// `@Published` change. Seeded with the no-favorites tiles so
    /// the first frame already shows them.
    @State private var commonItems: [FeatureCatalogItem] = FeatureCatalog.presetItems.filter { item in
        PresetCatalog.entry(for: item.id)?.kind == .group
    }
    let destination: (DashboardV3Destination) -> DestinationView

    /// The eleven sections in display order.
    private var orderedSections: [HomeSectionID] {
        HomeSectionID.resolvedSections(savedOrder)
    }

    /// The destination-backed sections (3–9), in display order.
    private var destinationSections: [HomeSectionID] {
        orderedSections.filter { $0.destination != nil }
    }

    /// Recomputes the cached common-features tiles from the current
    /// favorites and catalog settings. Called only when those inputs
    /// are reloaded (see `reloadFavorites` / `reloadCatalogSettings`).
    /// The computation is the same one the old computed property
    /// ran on every body evaluation; only the timing changed.
    private func reloadCommonItems() {
        guard !favoriteIDs.isEmpty else {
            commonItems = FeatureCatalog.presetItems.filter { item in
                PresetCatalog.entry(for: item.id)?.kind == .group
            }
            return
        }
        let ordered = FeatureCatalog.apply(
            FeatureCatalog.allItems, query: "", category: nil, riskLevel: nil,
            settings: catalogSettings, catalogSort: .byCategory,
            favoritesFirst: true, favoriteIDs: Set(favoriteIDs))
        commonItems = Array(ordered.filter { $0.kind == .preset }.prefix(3))
    }

    var body: some View {
        GeometryReader { geometry in
            let count = DashboardV3HomeLayout.tileColumnCount(
                viewportWidth: geometry.size.width, accessibility: dynamicTypeSize.isAccessibilitySize)
            let columns = Array(repeating: GridItem(.flexible(), spacing: GlassTokens.gridSpacing), count: count)
            ScrollView {
                LazyVStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.sectionSpacing) {
                    deviceOverviewSection
                    deviceStatusSection
                    commonFeaturesSection(columns: columns)
                    smartEnhancementSection
                    diagnosticsSummarySection
                    recentActivitySection(columns: columns)
                    pendingItemsSection
                    allFeaturesSection
                    Text(L("Device-specific results are available after reading the device."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(GlassTokens.pageMargin)
            }
        }
        .background(HomeBackgroundView(image: homeBackground.image))
        // Stage 14: the title reads the real bundle version instead
        // of a hardcoded string — the home used to say "LilaShift
        // 3.0" while the package was already 4.1.0 (real-device
        // report, 2026-11-19).
        .navigationTitle("LilaShift \(GestaltBrand.version)")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingReorder = true
                } label: {
                    Label(L("Sort"), systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .onAppear { reloadFavorites(); reloadCatalogSettings() }
        .task { await homeBackground.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .personalizationSettingsDidChange)) { _ in
            Task { await homeBackground.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .featureCatalogSettingsDidChange)) { _ in
            reloadCatalogSettings()
        }
        .sheet(isPresented: $showingReorder) {
            NavigationStack {
                List {
                    ForEach(DashboardV3Destination.resolvedOrder(savedOrder)) { section in
                        Label(section.title, systemImage: section.symbol)
                    }
                    .onMove { offsets, destination in
                        var sections = DashboardV3Destination.resolvedOrder(savedOrder)
                        sections.move(fromOffsets: offsets, toOffset: destination)
                        savedOrder = sections.map(\.rawValue).joined(separator: ",")
                    }
                }
                .environment(\.editMode, .constant(EditMode.active))
                .navigationTitle(L("Sort"))
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(L("Reset")) { savedOrder = "" }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(L("Done")) { showingReorder = false }
                    }
                }
            }
        }
    }

    // MARK: - Section 1: device overview

    private var deviceOverviewSection: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
                Label(L("Device Overview"), systemImage: "iphone")
                    .font(GlassTokens.cardTitleFont)
                HStack(alignment: .firstTextBaseline) {
                    Text(model.hasDocument ? model.displayedName : UIDevice.current.model)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(model.hasDocument ? L("Device connected") : L("Device not read yet"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if model.changeCount > 0 {
                    Label(String(format: L("%d changes"), model.changeCount),
                          systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                Button {
                    Task { await model.connect() }
                } label: {
                    Label(model.isBusy ? L("Reading…") : (model.hasDocument ? L("Read Again") : L("Read Device")),
                          systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassPrimaryButtonStyle())
                .disabled(model.isBusy || model.changeCount > 0)
            }
            .padding(GlassTokens.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Section 2: device status

    /// Device status at a glance: region, eSIM, Apple Intelligence
    /// and health score. "Unknown" / "Not read yet" when the device
    /// has not been read — never a fabricated state. The read
    /// button lives in section 1; this section only summarizes.
    private var deviceStatusSection: some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            displaySectionHeader(.deviceStatus)
            GlassCard(cornerRadius: GlassTokens.cardRadius) {
                VStack(alignment: GlassTokens.cardAlignment, spacing: 10) {
                    if model.hasDocument {
                        statusRow(label: L("Region Code"),
                                  value: model.previewRegionCode ?? L("Not read yet"))
                        statusRow(label: L("eSIM"), value: esimStatusText)
                        statusRow(label: L("Apple Intelligence"), value: aiStatusText)
                        statusRow(label: L("Health Score"), value: healthScoreText)
                    } else {
                        Text(L("Device not read yet"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(GlassTokens.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var aiStatusText: String {
        model.isNativeAppleIntelligence
            ? L("Native")
            : "\(model.chinaUnlockAIEnabledCount)/\(ChinaUnlock.aiCapabilities.count)"
    }

    private var healthScoreText: String {
        guard let health = diagnostics?.healthScore else { return L("Unknown") }
        guard let score = health.overallScore else { return health.overallLevel.title }
        return "\(score) · \(health.overallLevel.title)"
    }

    private func statusRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - Section 3: common features

    private func commonFeaturesSection(columns: [GridItem]) -> some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            homeSectionHeader(.commonFeatures)
            LazyVGrid(columns: columns, spacing: GlassTokens.gridSpacing) {
                ForEach(commonItems) { item in
                    NavigationLink {
                        destination(item.destination)
                    } label: {
                        GlassCard(cornerRadius: GlassTokens.tileRadius) {
                            GlassCategoryTile(
                                title: item.chineseName,
                                detail: item.englishTitle,
                                symbol: item.symbol,
                                tint: .gestaltAccent
                            )
                            .frame(maxWidth: .infinity, minHeight: GlassTokens.tileMinHeight, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if favoriteIDs.isEmpty {
                Text(L("No favorites yet. The four preset groups are shown instead."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Section 4: smart enhancements

    /// The one-tap unlock and AI summary blocks, in the user's
    /// destination order. Each block keeps its own header and
    /// summary tile (the existing `homeSectionBlock`); the section
    /// header groups them under Smart Enhancements.
    private var smartEnhancementSection: some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            displaySectionHeader(.smartEnhancement)
            ForEach(destinationSections.filter { $0 == .chinaUnlock || $0 == .appleIntelligenceEsim }) { section in
                homeSectionBlock(section)
            }
        }
    }

    // MARK: - Section 5: diagnostics summary

    /// The security-diagnosis summary tile only: health score and
    /// simulation. The full diagnostic cards are never rendered on
    /// the home — they live on the diagnostics page.
    private var diagnosticsSummarySection: some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            displaySectionHeader(.diagnosticsSummary)
            homeSectionTile(.securityDiagnosis)
        }
    }

    // MARK: - Section 6: recent activity

    /// The last used catalog items (at most four), most recent
    /// first, as tiles that open their destination page. Tapping
    /// one records the use again, so the list stays fresh. An
    /// honest empty state when nothing has been used yet.
    private func recentActivitySection(columns: [GridItem]) -> some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            displaySectionHeader(.recentActivity)
            if recentItems.isEmpty {
                Text(L("No recent activity yet."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, spacing: GlassTokens.gridSpacing) {
                    ForEach(recentItems) { item in
                        NavigationLink {
                            destination(item.destination)
                        } label: {
                            GlassCard(cornerRadius: GlassTokens.tileRadius) {
                                GlassCategoryTile(
                                    title: item.chineseName,
                                    detail: item.englishTitle,
                                    symbol: item.symbol,
                                    tint: .gestaltAccent
                                )
                                .frame(maxWidth: .infinity, minHeight: GlassTokens.tileMinHeight, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture().onEnded { recordUse(item.id) })
                    }
                }
            }
        }
    }

    private func recordUse(_ id: String) {
        let updated = FeatureCatalog.recordingUse(id, in: catalogSettings)
        guard updated != catalogSettings else { return }
        catalogSettings = updated
        reloadRecentItems()
        guard let deviceID = RestoreIntelligence.installationDeviceID else { return }
        let store = FeatureCatalogSettingsStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        // Stage 6, TASKBOOK §7.1: the settings write (file I/O +
        // digest) runs off the main thread — recording a use must
        // never block navigation. A failed save leaves the
        // in-memory order (the next reload restores the stored
        // one); the failure is silent here, as before.
        Task.detached(priority: .utility) {
            try? store.save(updated)
        }
    }

    // MARK: - Section 7: pending items

    /// Things that need the user's attention: staged changes
    /// waiting to be applied, features waiting for a restart,
    /// modified values to review, a missing backup, a health
    /// score that needs attention. Each row opens the page where
    /// it can be handled. An honest empty state when there is
    /// nothing pending — never an invented task.
    private var pendingItemsSection: some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            displaySectionHeader(.pendingItems)
            if pendingItems.isEmpty {
                Text(L("No pending items."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(pendingItems) { item in
                    NavigationLink {
                        destination(item.destination)
                    } label: {
                        GlassCard(cornerRadius: GlassTokens.tileRadius) {
                            HStack(spacing: GlassTokens.gridSpacing) {
                                GlassIconPedestal(systemImage: "exclamationmark.circle",
                                                  tint: .gestaltAccent, size: GlassTokens.iconSizeSmall)
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                if let count = item.count {
                                    Text("\(count)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(GlassTokens.tilePadding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// One pending row: what needs attention, how many, and the
    /// page where it can be handled.
    private struct PendingHomeItem: Identifiable {
        let id: String
        let title: String
        let count: Int?
        let destination: DashboardV3Destination
    }

    private var pendingItems: [PendingHomeItem] {
        var items: [PendingHomeItem] = []
        let staged = diagnostics?.stagedFeatureIDs ?? []
        if !staged.isEmpty {
            items.append(PendingHomeItem(
                id: "pending.staged",
                title: L("Check which settings this will update."),
                count: staged.count, destination: .unlock))
        }
        let pendingRestart = diagnostics?.pendingRestartFeatureIDs ?? []
        if !pendingRestart.isEmpty {
            items.append(PendingHomeItem(
                id: "pending.restart",
                title: L("Needs restart"),
                count: pendingRestart.count, destination: .unlock))
        }
        if model.changeCount > 0 {
            items.append(PendingHomeItem(
                id: "pending.modified",
                title: L("Modified Values"),
                count: model.changeCount, destination: .unlock))
        }
        if model.hasDocument && model.backups.isEmpty {
            items.append(PendingHomeItem(
                id: "pending.backup",
                title: L("No backups stored yet."),
                count: nil, destination: .restore))
        }
        if diagnostics?.healthScore?.overallLevel == .poor {
            items.append(PendingHomeItem(
                id: "pending.health",
                title: L("Needs attention"),
                count: nil, destination: .diagnostics))
        }
        return items
    }

    // MARK: - Section 8: all features

    /// Entry tiles for the remaining destinations — backups,
    /// the catalog, tools, official tools and DVT — in the user's
    /// destination order (§4.3: safety and backup first,
    /// personalization next, advanced tools last). Together with
    /// sections 3 and 4 this keeps every destination reachable
    /// from the home (see the navigation tests).
    private var allFeaturesSection: some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            displaySectionHeader(.allFeatures)
            ForEach(destinationSections.filter {
                $0 == .backupRestore || $0 == .presetManagement || $0 == .moreTools
                    || $0 == .officialTools || $0 == .dvtLocation
            }) { section in
                homeSectionTile(section)
            }
        }
    }

    // MARK: - Destination summaries

    private func displaySectionHeader(_ section: DashboardHomeSection) -> some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: 2) {
            Label(section.title, systemImage: section.symbol)
                .font(GlassTokens.cardTitleFont)
            if let subtitle = section.subtitle {
                Text(subtitle)
                    .font(GlassTokens.cardSubtitleFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func homeSectionHeader(_ section: HomeSectionID) -> some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: 2) {
            Label(section.title, systemImage: section.symbol)
                .font(GlassTokens.cardTitleFont)
            if let subtitle = section.subtitle {
                Text(subtitle)
                    .font(GlassTokens.cardSubtitleFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One destination section: its header (title + description)
    /// plus a full-width summary tile that opens the page. The tile
    /// shows the live summary when the device has been read, and
    /// the section description otherwise — never a fabricated
    /// state. Text wraps; nothing is truncated.
    private func homeSectionBlock(_ section: HomeSectionID) -> some View {
        VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            homeSectionHeader(section)
            homeSectionTile(section)
        }
    }

    /// The summary tile alone, without the section header: for
    /// display sections that already carry their own header
    /// (Diagnostics Summary, All Features).
    private func homeSectionTile(_ section: HomeSectionID) -> some View {
        Group {
            if let page = section.destination {
                NavigationLink {
                    destination(page)
                } label: {
                    GlassCard(cornerRadius: GlassTokens.tileRadius) {
                        HStack(spacing: GlassTokens.gridSpacing) {
                            GlassIconPedestal(systemImage: section.symbol, tint: .gestaltAccent, size: GlassTokens.iconSize)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(section.title)
                                    .font(GlassTokens.cardTitleFont)
                                    .foregroundStyle(.primary)
                                if let summary = summaryText(for: section) {
                                    Text(summary)
                                        .font(GlassTokens.cardSubtitleFont)
                                        .foregroundStyle(.secondary)
                                } else if let subtitle = section.subtitle {
                                    Text(subtitle)
                                        .font(GlassTokens.cardSubtitleFont)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(GlassTokens.tilePadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// The one-line live summary for a section, or `nil` when there
    /// is nothing honest to show yet (device not read, no favorites).
    /// The caller then shows the section description instead.
    private func summaryText(for section: HomeSectionID) -> String? {
        switch section {
        case .deviceOverview, .commonFeatures, .moreTools, .officialTools, .dvtLocation:
            return nil
        case .chinaUnlock:
            guard model.hasDocument else { return nil }
            let aiStatus = model.isNativeAppleIntelligence ? L("Native") : "\(model.chinaUnlockAIEnabledCount)/\(ChinaUnlock.aiCapabilities.count)"
            return "\(L("eSIM")): \(esimStatusText) · \(L("Region Code")): \(model.previewRegionCode ?? L("Not read yet")) · \(L("Apple Intelligence")): \(aiStatus)"
        case .appleIntelligenceEsim:
            guard let checkup = model.aiReadinessCheckup else {
                return model.hasDocument ? L("Unknown") : nil
            }
            return String(format: L("Ready %d/4"), checkup.readyCount)
        case .securityDiagnosis:
            guard model.hasDocument else { return nil }
            let health = diagnostics?.healthScore?.overallScore.map { "\(L("Health Score")): \($0)" }
            let simulation = diagnostics?.oneTapSimulation.map {
                "\(L("Simulation")): \($0.canProceed ? L("Passed") : L("Blocked"))"
            }
            let parts = [health, simulation].compactMap { $0 }
            if parts.isEmpty { return L("Unknown") }
            return parts.joined(separator: " · ")
        case .backupRestore:
            guard model.hasDocument else { return nil }
            if model.backups.isEmpty { return L("No backups stored yet.") }
            return "\(model.backups.count) \(L("Backups"))"
        case .presetManagement:
            guard !favoriteIDs.isEmpty else { return nil }
            return "\(favoriteIDs.count) \(L("Favorites"))"
        }
    }

    private var esimStatusText: String {
        guard let flags = model.previewESIMFlags else { return L("Unsupported") }
        return L(flags == .enabled ? "Configured" : "Not Configured")
    }

    /// Loads the persisted favorites off the main thread (stage 6,
    /// TASKBOOK §7.1): `store.load()` reads and verifies a JSON
    /// file, and it used to run synchronously inside `.onAppear`.
    private func reloadFavorites() {
        // Cheap reads (URL construction / UserDefaults); the file
        // I/O happens inside the detached task.
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            favoriteIDs = []
            reloadCommonItems()
            return
        }
        let directory = RestoreIntelligence.historyDirectory
        Task {
            let ids = await Task.detached(priority: .userInitiated) {
                PresetFavoritesStore(directory: directory, deviceID: deviceID).load().ids
            }.value
            guard !Task.isCancelled else { return }
            // Explicit hop: this loader can also run from a
            // notification posted off the main thread, so the
            // apply must not rely on the Task inheriting the
            // main actor.
            await MainActor.run {
                favoriteIDs = ids
                reloadCommonItems()
            }
        }
    }

    /// Loads the persisted catalog settings off the main thread
    /// (stage 6, TASKBOOK §7.1): same file-I/O reason as
    /// `reloadFavorites`. The recent-use tiles are recomputed here,
    /// once per reload, instead of on every body evaluation.
    private func reloadCatalogSettings() {
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            catalogSettings = .defaults
            reloadCommonItems()
            reloadRecentItems()
            return
        }
        let directory = RestoreIntelligence.historyDirectory
        Task {
            let settings = await Task.detached(priority: .userInitiated) {
                FeatureCatalogSettingsStore(directory: directory, deviceID: deviceID).load().settings
            }.value
            guard !Task.isCancelled else { return }
            // Explicit hop: see `reloadFavorites` — this loader
            // can run from a notification posted off the main
            // thread, so the apply must not rely on the Task
            // inheriting the main actor.
            await MainActor.run {
                catalogSettings = settings
                reloadCommonItems()
                reloadRecentItems()
            }
        }
    }
}
