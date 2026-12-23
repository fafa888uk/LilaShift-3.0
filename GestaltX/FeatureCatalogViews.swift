// SPDX-License-Identifier: GPL-3.0-only
// Feature Catalog browser (Phase E) — the searchable, filterable
// front end of the unified catalog (`FeatureCatalog`). View-layer
// only: it reads the catalog, the user's catalog settings and the
// favorites store, and writes only its own settings files. It never
// stages, writes, or reads the MobileGestalt cache.
//
// Navigation (fix2): page rows navigate by ENUM VALUE
// (`NavigationLink(value:)`), and the destination view is resolved
// by the ancestor NavigationStack's `.navigationDestination(for:)`
// in ContentView. The catalog deliberately takes NO destination
// closure: passing one that called `dashboardDestination` from
// inside `dashboardDestination` made that function's `some View`
// return type refer to itself (opaque-type inference failure,
// Tests #147 / IPA #148 on 33c690a). A value-based link renders
// identically and keeps the catalog's type concrete.
//
// Eligibility is deliberately NOT shown here: the catalog is
// browsable before any device read, and per-device eligibility
// lives on the Preset Catalog card, which layers the device report
// on top. A row never claims a feature is available on this device.
import Combine
import SwiftUI

/// An already computed projection lets image tests snapshot the ready view
/// without racing disk or the background projection task. Runtime leaves it nil.
private struct FeatureCatalogSnapshotProjectionKey: EnvironmentKey {
    static let defaultValue: FeatureCatalogProjection? = nil
}

extension EnvironmentValues {
    var featureCatalogSnapshotProjection: FeatureCatalogProjection? {
        get { self[FeatureCatalogSnapshotProjectionKey.self] }
        set { self[FeatureCatalogSnapshotProjectionKey.self] = newValue }
    }
}

/// Input-version cache for the catalog projection request
/// (P1-1 item 4): the view body used to assemble a fresh
/// `FeatureCatalogProjectionRequest` — including a Set copy of
/// the favorite ids — on every evaluation. The request is now
/// built in this state-layer cache and rebuilt only when one
/// of its inputs actually changes; the body reads the cached
/// request, and the projection task keeps keying off it.
@MainActor
final class FeatureCatalogRequestCache: ObservableObject {
    /// Explicit publisher: same defect class as
    /// AppSourceFilterCache (build #24 step 7) — no @Published
    /// properties means no synthesized `objectWillChange`,
    /// while FeatureCatalogView holds this cache via
    /// @StateObject. The cache never sends on it; refresh is
    /// driven by the view's filter state, exactly as designed.
    nonisolated let objectWillChange = ObservableObjectPublisher()

    private struct Inputs: Equatable {
        var query: String
        var category: FeatureCatalogCategory?
        var riskLevel: CapabilityRiskLevel?
        var group: FeatureCategoryGroup?
        var settings: FeatureCatalogSettings
        var sort: CatalogSort
        var favoritesFirst: Bool
        var favoriteIDs: [String]
    }

    private var inputs: Inputs?
    private var cached: FeatureCatalogProjectionRequest?

    func request(query: String, category: FeatureCatalogCategory?,
                 riskLevel: CapabilityRiskLevel?, group: FeatureCategoryGroup?,
                 settings: FeatureCatalogSettings, sort: CatalogSort,
                 favoritesFirst: Bool, favoriteIDs: [String]) -> FeatureCatalogProjectionRequest {
        let next = Inputs(query: query, category: category, riskLevel: riskLevel,
                          group: group, settings: settings, sort: sort,
                          favoritesFirst: favoritesFirst, favoriteIDs: favoriteIDs)
        if inputs == next, let cached { return cached }
        let built = FeatureCatalogProjectionRequest(
            query: query, category: category, riskLevel: riskLevel,
            group: group, settings: settings, sort: sort,
            favoritesFirst: favoritesFirst, favoriteIDs: Set(favoriteIDs))
        inputs = next
        cached = built
        return built
    }
}

struct FeatureCatalogView: View {
    @Environment(\.usesAuroraCatalogRoutes) private var usesAuroraRoutes
    @Environment(\.featureCatalogSnapshotProjection) private var snapshotProjection

    /// The shared diagnostics cache (nil when the view renders
    /// without it). Its device report is the ONLY source of
    /// per-device status here: the catalog stays browsable before
    /// any device read, and a row never claims a status the device
    /// has not been read for.
    @Environment(\.homeDiagnosticsCache) private var diagnostics: HomeDiagnosticsCache?

    /// The GestaltManager, for its live access verdict — one of
    /// the capability annotation's real signals (item 9).
    @EnvironmentObject private var model: GestaltManager

    /// The capability-annotation signals, rebuilt when the device
    /// report or the live access verdict changes (and on appear).
    /// Rows and cards read this stored value; they never re-read
    /// entitlements or token state per row.
    @State private var capabilitySignals = FeatureCapabilitySignals.empty

    private func refreshCapabilitySignals() {
        let updated = FeatureCapabilitySignals.live(
            report: diagnostics?.deviceReport,
            liveAccessAvailable: model.liveAccessVerdict)
        if updated != capabilitySignals { capabilitySignals = updated }
    }

    /// The capability annotation for one catalog item, from the
    /// stored signals. Determined annotations show on the row;
    /// undetermined ones stay off the row (the expanded card
    /// explains why nothing could be determined).
    private func capabilityAnnotation(for item: FeatureCatalogItem) -> FeatureCapabilityAnnotation {
        FeatureCapabilityAnnotationResolver.annotation(
            featureID: item.id, signals: capabilitySignals,
            staticNote: item.chineseDescription)
    }

    /// The unified compatibility status for one preset item, from
    /// the cached device report. `nil` when the device has not been
    /// read (no claim is shown), for page items (not a preset), and
    /// for group entries (no single feature id).
    private func statusDetail(for item: FeatureCatalogItem) -> CompatibilityStatusDetail? {
        guard item.kind == .preset, item.id != "modelNumber",
              let report = diagnostics?.deviceReport,
              let evaluation = report.evaluations.first(where: { $0.featureID == item.id }) else {
            return nil
        }
        return CompatibilityStatusResolver.resolve(
            featureID: evaluation.featureID, eligibility: evaluation.eligibility,
            reason: evaluation.reason, profile: report.profile,
            documentRead: true, working: nil,
            stagedFeatureIDs: diagnostics?.stagedFeatureIDs ?? [],
            pendingRestartFeatureIDs: diagnostics?.pendingRestartFeatureIDs ?? [],
            riskLevel: evaluation.riskLevel)
    }

    @State private var searchText = ""
    @State private var selectedCategory: FeatureCatalogCategory?
    @State private var selectedRisk: CapabilityRiskLevel?
    /// The selected first-level group (task book §4.2, stages 3–5).
    /// `nil` means all groups: the existing flat list. A–F filter
    /// the catalog to that group's items; G shows the help entries
    /// (`HelpEntry.all`) instead of catalog items.
    @State private var selectedGroup: FeatureCategoryGroup?
    @State private var settings = PersonalizationSettings.defaults
    @State private var lastSavedSettings = PersonalizationSettings.defaults
    @State private var settingsError: String?
    @State private var catalogSettings = FeatureCatalogSettings.defaults
    @State private var lastSavedCatalogSettings = FeatureCatalogSettings.defaults
    @State private var catalogSettingsError: String?
    @State private var favoriteIDs: [String] = []
    @State private var favoritesError: String?
    @State private var expandedID: String?
    @State private var showingManage = false
    @State private var projectedCatalog: FeatureCatalogProjection?
    @State private var catalogRead = UUID()
    @State private var preferencesRead = UUID()
    @State private var favoritesRead = UUID()
    @State private var catalogReady = false
    @State private var preferencesReady = false
    @State private var favoritesReady = false

    /// Debounced search text: the visible items filter on the
    /// published value, so fast typing runs the pipeline once per
    /// pause instead of once per keystroke.
    @StateObject private var searchDebouncer = SearchDebouncer()

    /// The projection request, from the input-version cache:
    /// rebuilt only when a filter input actually changes, never
    /// reassembled per body evaluation.
    @StateObject private var requestCache = FeatureCatalogRequestCache()

    private var projectionRequest: FeatureCatalogProjectionRequest {
        requestCache.request(
            query: searchDebouncer.debounced, category: selectedCategory, riskLevel: selectedRisk,
            group: selectedGroup, settings: catalogSettings, sort: settings.catalogSort,
            favoritesFirst: settings.favoritesFirst, favoriteIDs: favoriteIDs)
    }

    /// Whether the help group (G) is selected: the list area then
    /// shows the help entries instead of catalog items.
    private var isHelpGroupSelected: Bool { selectedGroup == .aboutHelp }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether a search is active (debounced text non-blank).
    /// While searching, results render grouped by category (W11);
    /// with no query the flat list below is unchanged.
    private var isSearching: Bool {
        !searchDebouncer.debounced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let request = projectionRequest
        let projected = snapshotProjection ?? projectedCatalog
        let result = projected?.request == request ? projected : nil
        let items = result?.items ?? []
        return GlassCard(cornerRadius: GlassTokens.cardRadius) {
            LazyVStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
                HStack(spacing: GlassTokens.gridSpacing) {
                    GlassIconPedestal(systemImage: "books.vertical", tint: .gestaltAccent, size: GlassTokens.iconSize)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Feature Catalog"))
                            .font(GlassTokens.cardTitleFont)
                            .foregroundStyle(.primary)
                        Text(L("Browse, search and organize every preset."))
                            .font(GlassTokens.cardSubtitleFont)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button(L("Manage")) { showingManage = true }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                }

                TextField(L("Search features…"), text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: searchText) { _, newValue in searchDebouncer.submit(newValue) }

                // Browse by group (task book §4.2): seven chips, one
                // per first-level group, each with its item count
                // (G counts its seven help entries). Tapping a chip
                // filters the list to that group; tapping it again
                // (or All) clears the filter. The chips scroll
                // horizontally and wrap their labels at large
                // Dynamic Type sizes.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        groupChip(group: nil)
                        ForEach(FeatureCategoryGroup.allCases) { group in
                            groupChip(group: group)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityLabel(L("Feature Categories"))

                HStack(spacing: 8) {
                    Picker(L("Category"), selection: $selectedCategory) {
                        Text(L("All Categories")).tag(nil as FeatureCatalogCategory?)
                        ForEach(FeatureCatalogCategory.allCases) { category in
                            Text(category.title).tag(category as FeatureCatalogCategory?)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker(L("Risk"), selection: $selectedRisk) {
                        Text(L("All")).tag(nil as CapabilityRiskLevel?)
                        Text(L("Low")).tag(CapabilityRiskLevel.low as CapabilityRiskLevel?)
                        Text(L("Medium")).tag(CapabilityRiskLevel.medium as CapabilityRiskLevel?)
                        Text(L("High")).tag(CapabilityRiskLevel.high as CapabilityRiskLevel?)
                    }
                    .pickerStyle(.menu)
                }

                Picker(L("Catalog Sort"), selection: Binding(
                    get: { settings.catalogSort },
                    set: { newValue in updateSettings { $0.catalogSort = newValue } }
                )) {
                    ForEach(CatalogSort.allCases, id: \.self) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
                .pickerStyle(.menu)

                Toggle(L("Favorites first"), isOn: Binding(
                    get: { settings.favoritesFirst },
                    set: { newValue in updateSettings { $0.favoritesFirst = newValue } }
                ))
                .font(.subheadline)

                if isHelpGroupSelected {
                    // Group G has no catalog items: the seven help
                    // entries, each with its honest status. Entries
                    // with a destination navigate; entries without
                    // one show "Not implemented" and do not navigate.
                    ForEach(HelpEntry.all) { entry in
                        helpRow(entry)
                    }
                } else if result == nil {
                    ProgressView().accessibilityLabel(L("Search features…"))
                } else if items.isEmpty {
                    Text(L("No features match this search."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if isSearching && selectedGroup == nil {
                    // W11: while searching, results are grouped
                    // under one header per category, so a match
                    // also shows which part of the catalog it lives
                    // in. The groups are the same visible items,
                    // in category display order, each item once.
                    // A selected group already scopes the list, so
                    // the extra grouping is skipped then.
                    // The header and its rows are direct children
                    // of the LazyVStack: wrapping each group in a
                    // plain VStack would make the whole group a
                    // single lazy child, so every row in it builds
                    // as soon as the group header scrolls into view
                    // (a broad search can match dozens of rows).
                    ForEach(result?.groups ?? [], id: \.category) { group in
                        Text(group.category.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(group.items) { item in
                            catalogRow(item)
                        }
                    }
                    .transition(LilaTransition.slide)
                } else {
                    ForEach(items) { item in
                        catalogRow(item)
                    }
                }

                if let favoritesError {
                    Text(favoritesError).font(.caption).foregroundStyle(.red)
                }
                if let settingsError {
                    Text(settingsError).font(.caption).foregroundStyle(.red)
                }
                if let catalogSettingsError {
                    Text(catalogSettingsError).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(GlassTokens.cardPadding)
            .animation(reduceMotion ? nil : LilaMotion.standard, value: isSearching)
        }
        .disabled(snapshotProjection == nil && (!catalogReady || !preferencesReady || !favoritesReady))
        .onAppear { refreshCapabilitySignals() }
        .onChange(of: model.liveAccessVerdict) { _, _ in refreshCapabilitySignals() }
        .onChange(of: diagnostics?.deviceReport) { _, _ in refreshCapabilitySignals() }
        .onReceive(NotificationCenter.default.publisher(for: .personalizationSettingsDidChange)) { _ in
            preferencesRead = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: .featureCatalogSettingsDidChange)) { _ in
            catalogRead = UUID()
        }
        .task(id: catalogRead) {
            guard snapshotProjection == nil else { return }
            await reloadCatalogSettings(stamp: catalogRead)
        }
        .task(id: preferencesRead) {
            guard snapshotProjection == nil else { return }
            await reloadSettings(stamp: preferencesRead)
        }
        .task(id: favoritesRead) {
            guard snapshotProjection == nil else { return }
            await reloadFavorites(stamp: favoritesRead)
        }
        .task(id: request) {
            guard snapshotProjection == nil else { return }
            let worker = Task.detached(priority: .userInitiated) { try FeatureCatalogProjection.build(request) }
            let result = await withTaskCancellationHandler(operation: { try? await worker.value },
                                                          onCancel: { worker.cancel() })
            if !Task.isCancelled, let result, projectionRequest == request { projectedCatalog = result }
        }
        .sheet(isPresented: $showingManage) {
            FeatureCatalogManageView(
                settings: $catalogSettings,
                catalogSort: settings.catalogSort,
                favoritesFirst: settings.favoritesFirst,
                favoriteIDs: Set(favoriteIDs),
                save: saveCatalogSettings,
                restoreDefaults: { saveCatalogSettings(.defaults) })
        }
    }

    @ViewBuilder
    private func catalogRow(_ item: FeatureCatalogItem) -> some View {
        switch item.kind {
        case .preset:
            presetRow(item)
        case .page:
            // Value-based navigation: the destination is the enum
            // value itself, resolved by the ancestor
            // NavigationStack's `.navigationDestination(for:)`.
            // No destination closure is passed in (see the file
            // header — a closure back into `dashboardDestination`
            // made its opaque return type self-referential).
            // The info button sits OUTSIDE the link: it expands
            // the unified card inline without navigating.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button {
                        recordUse(item.id)
                        withAnimation(reduceMotion ? nil : LilaMotion.standard) {
                            expandedID = expandedID == item.id ? nil : item.id
                        }
                    } label: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(Color.gestaltAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Show"))
                    Group {
                        if usesAuroraRoutes {
                            NavigationLink(value: AuroraCatalogRoute(featureID: item.id)) {
                                catalogRowContent(item)
                            }
                        } else {
                            NavigationLink(value: item.destination) {
                                catalogRowContent(item)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture().onEnded { recordUse(item.id) })
                }
                if expandedID == item.id {
                    FeatureCardView(detail: cardDetail(for: item))
                }
            }
        }
    }

    /// The unified card detail for one catalog item: the live
    /// compatibility status when the device has been read, the
    /// preset entry for preset items.
    private func cardDetail(for item: FeatureCatalogItem) -> FeatureCardDetail {
        FeatureCardDetailBuilder.detail(
            for: item,
            entry: item.kind == .preset ? PresetCatalog.entry(for: item.id) : nil,
            status: statusDetail(for: item),
            deviceRead: diagnostics?.deviceReport != nil,
            signals: capabilitySignals)
    }

    /// One group chip: the letter, the title and the item count
    /// (seven help entries for G; the whole catalog for All). The
    /// selected chip is filled with the accent; the rest are
    /// outline chips. The animation follows Reduce Motion.
    private func groupChip(group: FeatureCategoryGroup?) -> some View {
        let selected = selectedGroup == group
        let title: String
        let count: Int
        if let group {
            title = "\(group.letter) · \(group.title)"
            count = group == .aboutHelp ? HelpEntry.all.count : group.items().count
        } else {
            title = L("All")
            count = FeatureCatalog.allItems.count
        }
        return Button {
            withAnimation(reduceMotion ? nil : LilaMotion.quick) {
                selectedGroup = selected ? nil : group
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Text("(\(count))")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? .white : Color.gestaltAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(selected ? Color.gestaltAccent : Color.gestaltAccent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// One group-G help row: an icon, the title and the status
    /// badge. Entries with a destination navigate (compatibility
    /// and license pages push on this stack; the channel entries
    /// open the Telegram link); entries without one show the
    /// "Not implemented" status and do not navigate.
    @ViewBuilder
    private func helpRow(_ entry: HelpEntry) -> some View {
        let content = HStack(spacing: 10) {
            GlassIconPedestal(systemImage: entry.symbol, tint: .gestaltAccent, size: GlassTokens.iconSizeSmall)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if entry.destination == .updatesChannel {
                    Text(L("Telegram Updates Channel"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            GlassStatusBadge(text: entry.status.title, tint: entry.status.tint)
                .accessibilityLabel(entry.status.title)
            if entry.destination != nil {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        switch entry.destination {
        case .compatibility:
            NavigationLink { CompatibilityView() } label: { content }
                .buttonStyle(.plain)
        case .about:
            NavigationLink { AboutView() } label: { content }
                .buttonStyle(.plain)
        case .license:
            NavigationLink { LicenseTextView(name: "GestaltX-GPL-3.0", title: "GNU GPL v3") } label: { content }
                .buttonStyle(.plain)
        case .updatesChannel:
            Link(destination: URL(string: "https://t.me/LilaShiftUpdates")!) { content }
                .buttonStyle(.plain)
        case nil:
            content
        }
    }

    private func presetRow(_ item: FeatureCatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    toggleFavorite(item.id)
                } label: {
                    Image(systemName: favoriteIDs.contains(item.id) ? "star.fill" : "star")
                        .foregroundStyle(favoriteIDs.contains(item.id) ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                Button {
                    recordUse(item.id)
                    expandedID = expandedID == item.id ? nil : item.id
                } label: {
                    catalogRowContent(item)
                }
                .buttonStyle(.plain)
            }
            if expandedID == item.id {
                // The unified card (stage 4): the eleven facts —
                // purpose, what it changes, requirements, whether
                // it modifies the system, preview-only, restart,
                // risk, recovery and the live verification status.
                // It replaces the old description + status + risk
                // lines, which showed the same facts in three
                // different shapes.
                FeatureCardView(detail: cardDetail(for: item))
            }
        }
    }

    /// The shared row content: icon, Chinese name, English title,
    /// category and risk. Text wraps instead of truncating; the
    /// trailing chevron (pages) or disclosure (presets) is separate.
    private func catalogRowContent(_ item: FeatureCatalogItem) -> some View {
        HStack(spacing: 10) {
            GlassIconPedestal(systemImage: item.symbol, tint: .gestaltAccent, size: GlassTokens.iconSizeSmall)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.chineseName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(item.englishTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.category.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // Item 9: the capability annotation's short line
                // (badge + recommendation) on the row itself.
                // Undetermined annotations show nothing here —
                // the expanded card explains why.
                if let shortLine = capabilityAnnotation(for: item).shortLine {
                    Text(shortLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                }
            }
            Spacer(minLength: 4)
            if let risk = item.riskLevel {
                Text(riskTitle(risk))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(riskColor(risk))
            }
            if item.kind == .page {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func riskTitle(_ risk: CapabilityRiskLevel) -> String {
        switch risk {
        case .low: return L("Low")
        case .medium: return L("Medium")
        case .high: return L("High")
        }
    }

    private func riskColor(_ risk: CapabilityRiskLevel) -> Color {
        switch risk {
        case .low: return GlassTokens.successColor
        case .medium: return GlassTokens.warningColor
        case .high: return GlassTokens.dangerColor
        }
    }

    private func recordUse(_ id: String) {
        let updated = FeatureCatalog.recordingUse(id, in: catalogSettings)
        guard updated != catalogSettings else { return }
        saveCatalogSettings(updated)
    }

    private func toggleFavorite(_ id: String) {
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            favoritesError = L("History is unavailable: no installation ID has been recorded yet.")
            return
        }
        let store = PresetFavoritesStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        do {
            favoriteIDs = try store.toggle(id)
            favoritesRead = UUID()
            favoritesError = nil
        } catch {
            favoritesError = L("The favorites could not be saved and verified. No system changes were made.")
        }
    }

    private func reloadFavorites(stamp: UUID) async {
        guard !Task.isCancelled, favoritesRead == stamp else { return }
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            favoriteIDs = []
            favoritesError = L("History is unavailable: no installation ID has been recorded yet.")
            favoritesReady = true
            return
        }
        let store = PresetFavoritesStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        let loaded = await Task.detached(priority: .userInitiated) { store.load() }.value
        guard !Task.isCancelled, favoritesRead == stamp else { return }
        favoriteIDs = loaded.ids
        favoritesError = loaded.error
        favoritesReady = true
    }

    private func reloadCatalogSettings(stamp: UUID) async {
        guard !Task.isCancelled, catalogRead == stamp else { return }
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            catalogSettings = .defaults
            lastSavedCatalogSettings = .defaults
            catalogSettingsError = L("History is unavailable: no installation ID has been recorded yet.")
            catalogReady = true
            return
        }
        let store = FeatureCatalogSettingsStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        let loaded = await Task.detached(priority: .userInitiated) { store.load() }.value
        guard !Task.isCancelled, catalogRead == stamp else { return }
        catalogSettings = loaded.settings
        lastSavedCatalogSettings = loaded.settings
        catalogSettingsError = loaded.error
        catalogReady = true
    }

    private func saveCatalogSettings(_ updated: FeatureCatalogSettings) {
        catalogSettings = updated
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            catalogSettings = lastSavedCatalogSettings
            catalogSettingsError = L("History is unavailable: no installation ID has been recorded yet.")
            return
        }
        let store = FeatureCatalogSettingsStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        do {
            try store.save(updated)
            lastSavedCatalogSettings = updated
            catalogRead = UUID()
            catalogSettingsError = nil
        } catch {
            catalogSettings = lastSavedCatalogSettings
            catalogSettingsError = L("The settings could not be saved and verified. No system changes were made.")
        }
    }

    private func reloadSettings(stamp: UUID) async {
        guard !Task.isCancelled, preferencesRead == stamp else { return }
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            settings = .defaults
            lastSavedSettings = .defaults
            settingsError = L("History is unavailable: no installation ID has been recorded yet.")
            preferencesReady = true
            return
        }
        let store = PersonalizationSettingsStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        let loaded = await Task.detached(priority: .userInitiated) { store.load() }.value
        guard !Task.isCancelled, preferencesRead == stamp else { return }
        settings = loaded.settings
        lastSavedSettings = loaded.settings
        settingsError = loaded.error
        preferencesReady = true
    }

    private func updateSettings(_ change: (inout PersonalizationSettings) -> Void) {
        var updated = settings
        change(&updated)
        settings = updated
        guard let deviceID = RestoreIntelligence.installationDeviceID else {
            settings = lastSavedSettings
            settingsError = L("History is unavailable: no installation ID has been recorded yet.")
            return
        }
        let store = PersonalizationSettingsStore(
            directory: RestoreIntelligence.historyDirectory, deviceID: deviceID)
        do {
            try store.save(updated)
            lastSavedSettings = updated
            preferencesRead = UUID()
            settingsError = nil
        } catch {
            settings = lastSavedSettings
            settingsError = L("The settings could not be saved and verified. No system changes were made.")
        }
    }
}

// MARK: - Manage sheet

/// Drag reorder, hide / show and restore defaults for the catalog.
/// Every change saves immediately (like the dashboard reorder
/// sheet): there is no unsaved draft to lose. The list shows every
/// item in the current order, hidden ones included and marked, so
/// a hidden item can always be shown again from here.
private struct FeatureCatalogManageView: View {
    @Binding var settings: FeatureCatalogSettings
    let catalogSort: CatalogSort
    let favoritesFirst: Bool
    let favoriteIDs: Set<String>
    let save: (FeatureCatalogSettings) -> Void
    let restoreDefaults: () -> Void
    @Environment(\.dismiss) private var dismiss

    /// Every item in the current order (hidden included): the same
    /// single ordering rule, without search or category filters, so
    /// a drag reorder stores the full order.
    private var orderedItems: [FeatureCatalogItem] {
        HomeSorting.sortCatalogItems(
            FeatureCatalog.allItems, by: catalogSort,
            favoritesFirst: favoritesFirst, favoriteIDs: favoriteIDs,
            customOrder: settings.customOrder, recentIDs: settings.recentIDs)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(orderedItems) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol)
                            .foregroundStyle(Color.gestaltAccent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.chineseName)
                                .font(.subheadline.weight(.semibold))
                            Text(item.category.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button(settings.hiddenIDs.contains(item.id) ? L("Show") : L("Hide")) {
                            var updated = settings
                            if updated.hiddenIDs.contains(item.id) {
                                updated.hiddenIDs.remove(item.id)
                            } else {
                                updated.hiddenIDs.insert(item.id)
                            }
                            settings = updated
                            save(updated)
                        }
                        .buttonStyle(LilaTextButtonStyle())
                    }
                    .opacity(settings.hiddenIDs.contains(item.id) ? 0.5 : 1)
                }
                .onMove { offsets, destination in
                    var ids = orderedItems.map(\.id)
                    ids.move(fromOffsets: offsets, toOffset: destination)
                    var updated = settings
                    updated.customOrder = ids
                    settings = updated
                    save(updated)
                }
            }
            .environment(\.editMode, .constant(EditMode.active))
            .navigationTitle(L("Custom Order"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Restore Defaults")) { restoreDefaults() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}
