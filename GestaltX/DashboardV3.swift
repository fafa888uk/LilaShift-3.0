// SPDX-License-Identifier: GPL-3.0-only
// LilaShift: a lightweight, task-oriented landing page.
// All device readings remain sourced from GestaltManager, never placeholders.
import SwiftUI

/// A navigation destination. `Hashable` so the catalog can
/// navigate by enum value (`NavigationLink(value:)` +
/// `.navigationDestination(for:)`): the destination view is
/// resolved by the NavigationStack, never by a closure passed
/// back into the view that builds the destination (see fix2 in
/// ContentView — a closure that called `dashboardDestination`
/// from inside `dashboardDestination` made its `some View`
/// return type refer to itself and the build failed).
///
/// The four one-tap family groups each have their OWN
/// destination (Stage 14): `.unlock` is the one-tap card only,
/// `.aiOnly` the AI-only card, `.siriAIMode` the Siri AI Mode
/// card, `.esimRegion` the eSIM & region card. Before Stage 14
/// all four opened `.unlock`, so every home tile led to the same
/// long page.
enum DashboardV3Destination: String, CaseIterable, Identifiable, Hashable {
    // Merge (LilaShift 5.0.0): .officialTools hosts the merged
    // official-API features (brightness write, intelligence report,
    // resource monitor, network egress check, wallpaper studio,
    // local plist workspace, session log, appearance mode). New
    // cases go at the end so stored destination orders never shift.
    // DVT port (5.1.0): .dvtLocation hosts the developer-
    // simulation page over the LocalDevVPN loopback (fixed pin
    // only in v1). Same end-of-list rule as above. It is the
    // only virtual-location destination: the former
    // .virtualLocation (Reloc MFi route) retired in 5.1.2
    // stage 2, so stored orders containing it resolve to
    // nothing — `resolvedOrder` ignores unknown raw values.
    case unlock, aiOnly, siriAIMode, esimRegion, diagnostics, restore, presets, advanced, officialTools, dvtLocation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unlock: return L("One-Tap Unlock")
        case .aiOnly: return L("AI Only")
        case .siriAIMode: return L("Siri AI Mode")
        case .esimRegion: return L("eSIM & Region")
        case .diagnostics: return L("Advanced & Diagnostics")
        case .restore: return L("Backups")
        case .presets: return L("Feature Categories")
        case .advanced: return L("Tools")
        case .officialTools: return L("Official API Tools")
        case .dvtLocation: return L("dvt.page.title")
        }
    }

    var subtitle: String {
        switch self {
        case .unlock: return L("Apple Intelligence & Region")
        case .aiOnly: return L("Region and generative model capabilities")
        case .siriAIMode: return L("Experimental")
        case .esimRegion: return L("eSIM options, WAPI and call audio.")
        case .diagnostics: return L("Compatibility")
        case .restore: return L("Restore pre-unlock state")
        case .presets: return L("Personalization")
        case .advanced: return L("All tools")
        case .officialTools: return L("Brightness, reports, resource monitoring, wallpaper studio and local plist workspace — official APIs only.")
        case .dvtLocation: return L("dvt.page.subtitle")
        }
    }

    var symbol: String {
        switch self {
        case .unlock: return "lock.open.fill"
        case .aiOnly: return "sparkles"
        case .siriAIMode: return "waveform"
        case .esimRegion: return "simcard.fill"
        case .diagnostics: return "stethoscope"
        case .restore: return "clock.arrow.circlepath"
        case .presets: return "square.grid.2x2"
        case .advanced: return "slider.horizontal.3"
        case .officialTools: return "hammer"
        case .dvtLocation: return "mappin.circle"
        }
    }

    // Keep newly introduced sections visible when opening saved settings from
    // an older build; never trust stored values as arbitrary navigation routes.
    static func resolvedOrder(_ raw: String) -> [DashboardV3Destination] {
        let saved = raw.split(separator: ",").compactMap { DashboardV3Destination(rawValue: String($0)) }
        var unique: [DashboardV3Destination] = []
        for item in saved where !unique.contains(item) { unique.append(item) }
        for item in allCases where !unique.contains(item) { unique.append(item) }
        return unique
    }
}

/// The eight display sections of the redesigned home (LilaShift
/// 5.1.2 stage 3, task book §4.1), in display order. The sections
/// are a presentation layer: the destination-backed blocks inside
/// them still follow the user's destination order
/// (`HomeSectionID.resolvedSections`), so a stored order from an
/// older build keeps working and the Sort sheet keeps reordering
/// them. `destinations` is the static reachability model — the
/// destinations a section opens — used by the navigation tests to
/// prove every destination is still reachable from the home after
/// the redesign (the group tiles in Common Features cover the
/// unlock family; see DashboardV3NavigationTests).
enum DashboardHomeSection: String, CaseIterable, Identifiable, Sendable {
    case myDevice
    case deviceStatus
    case commonFeatures
    case smartEnhancement
    case diagnosticsSummary
    case recentActivity
    case pendingItems
    case allFeatures

    var id: String { rawValue }

    var title: String {
        switch self {
        case .myDevice: return L("My Device")
        case .deviceStatus: return L("Device Status")
        case .commonFeatures: return L("Common Features")
        case .smartEnhancement: return L("Smart Enhancements")
        case .diagnosticsSummary: return L("Diagnostics Summary")
        case .recentActivity: return L("Recent Activity")
        case .pendingItems: return L("Pending Items")
        case .allFeatures: return L("All Features")
        }
    }

    var subtitle: String? {
        switch self {
        case .myDevice, .deviceStatus, .recentActivity, .pendingItems:
            return nil
        case .commonFeatures:
            return L("Most-used presets at a glance.")
        case .smartEnhancement:
            return L("Set up eSIM, region code and Apple Intelligence in one tap.")
        case .diagnosticsSummary:
            return L("Health, simulation and recorded changes at a glance. Details are on the pages below.")
        case .allFeatures:
            return L("All tools")
        }
    }

    var symbol: String {
        switch self {
        case .myDevice: return "iphone"
        case .deviceStatus: return "checkmark.circle"
        case .commonFeatures: return "star.fill"
        case .smartEnhancement: return "sparkles"
        case .diagnosticsSummary: return "stethoscope"
        case .recentActivity: return "clock.arrow.circlepath"
        case .pendingItems: return "exclamationmark.circle"
        case .allFeatures: return "square.grid.2x2"
        }
    }

    /// The destinations this section opens directly. Sections
    /// without a destination open none: My Device and Device
    /// Status are summaries, Recent Activity tiles open whatever
    /// the user used last (dynamic, not static), and Pending
    /// Items rows open destinations already covered by the other
    /// sections.
    var destinations: [DashboardV3Destination] {
        switch self {
        case .myDevice, .deviceStatus, .commonFeatures,
             .recentActivity, .pendingItems:
            return []
        case .smartEnhancement:
            return [.unlock, .aiOnly]
        case .diagnosticsSummary:
            return [.diagnostics]
        case .allFeatures:
            return [.restore, .presets, .advanced, .officialTools, .dvtLocation]
        }
    }
}

enum DashboardV3HomeLayout {
    /// Allow space for both localized labels after the icon and chevron.
    static func tileColumnCount(viewportWidth: CGFloat, accessibility: Bool) -> Int {
        let contentWidth = viewportWidth - 2 * GlassTokens.pageMargin
        let minimumTileWidth: CGFloat = 200
        return !accessibility && contentWidth >= 2 * minimumTileWidth + GlassTokens.gridSpacing ? 2 : 1
    }
}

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
