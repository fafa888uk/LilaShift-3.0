// SPDX-License-Identifier: GPL-3.0-only
import Combine
import SwiftUI

/// Directory membership is independent of the destination's tab. One ordered
/// list per task drives both the picker and the default order within a group.
enum LilaToolGroup: String, CaseIterable, Identifiable, Sendable {
    case system, backup, signing, network, device, display, automation, apps
    case personalization, creative, files, maintenance, diagnostics, experimental, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return LilaCopy.localized("智能与地区", "Intelligence & Region")
        case .display: return LilaCopy.localized("屏幕与系统体验", "Display & Interaction")
        case .maintenance: return LilaCopy.localized("系统管理", "System Management")
        case .backup: return LilaCopy.localized("备份与还原", "Backup & Restore")
        case .signing: return LilaCopy.localized("签名与安装", "Signing & Install")
        case .network: return LilaCopy.localized("网络与定位", "Network & Location")
        case .device: return LilaCopy.localized("设备与健康", "Device & Health")
        case .automation: return LilaCopy.localized("自动化与 Siri", "Automation & Siri")
        case .apps: return LilaCopy.localized("应用与声音", "Apps & Sound")
        case .personalization: return LilaCopy.localized("桌面与个性化", "Home Screen & Personalization")
        case .creative: return LilaCopy.localized("壁纸与创作", "Wallpaper & Studio")
        case .files: return LilaCopy.localized("文件与清理", "Files & Cleanup")
        case .diagnostics: return LilaCopy.localized("诊断与日志", "Diagnostics & Logs")
        case .experimental: return LilaCopy.localized("实验功能", "Experimental")
        case .more: return LilaCopy.localized("设置与更多", "Settings & More")
        }
    }

    /// A stable visual cue, not a capability or a severity indicator.
    var accent: Color {
        switch self {
        case .system, .signing, .more: LilaColors.brand
        case .device, .network, .diagnostics: .teal
        case .display, .files, .backup: .blue
        case .personalization, .creative, .apps: .pink
        case .maintenance, .automation, .experimental: .indigo
        }
    }

    var orderedIDs: [String] {
        switch self {
        case .system:
            return ["dash.aiOnly", "dash.esimRegion", "page.esimWizard", "page.carrier5G", "dash.unlock",
                    "dash.siriAIMode", "page.lilaIntelligence", "dash.presets"]
        case .backup:
            return ["page.backups", "extra.cloudBackup", "page.facetBackups", "page.oneClickRestore", "page.modifiedValues",
                    "page.restoreIntelligence", "dash.restore"]
        case .signing:
            return ["home.signing", "page.signingHealth", "page.appSourceStore",
                    "page.pluginInject", "page.ipaAudit", "page.sideloadUpdates"]
        case .network:
            return ["page.networkProbe", "extra.networkHub", "page.networkCheck",
                    "page.egressProbe", "page.dvtLocation", "page.barkPush"]
        // page.healthCenter is deliberately absent from the
        // device group: health data was consolidated into the
        // Watch area (page.watchPairing) on 2027-01-02, and the
        // registry alias keeps the old id resolving there.
        // Listing it here would resurrect the standalone entry.
        case .device:
            return ["page.deviceDiagnostics", "page.watchPairing", "page.batteryPower",
                    "page.healthScore", "page.deviceFingerprint", "page.resourceMonitor",
                    "page.intelligenceReport", "extra.modelSpoof"]
        case .display:
            return ["page.systemAdjust", "page.globalRefresh", "page.customResolution", "page.brightnessWrite",
                    "page.stageManager", "page.duoAdaptation", "page.funSpringBoard", "page.facetRespring"]
        case .automation:
            return ["page.autoRestore", "page.shortcutsActions"]
        case .apps:
            return ["page.appGlass", "page.xInAppGlass", "page.wechatLab", "page.adLock",
                    "page.appSounds", "page.funCallTone", "page.funRingtone"]
        case .personalization:
            return ["page.beautify", "page.liquidGlassCustom", "page.facetStatusBar",
                    "page.facetIconTheme", "page.facetBadges", "page.facetWalletCard",
                    "page.passcodeTheme", "page.dialerTheme", "page.homePreset",
                    "page.iconThemeRepo", "page.funHomeLayout", "page.funFontInstaller",
                    "page.homeOrganizer", "page.controlCenterLayout"]
        case .creative:
            return ["page.wallpaperStudio", "page.wallpaperCatalog", "page.launchArtwork", "page.carPlayWallpaper",
                    "page.camloMorph", "page.camloParallax", "page.camloCutout", "page.camloParticles",
                    "page.camloVideo", "page.camloDayNight", "page.camloPreview",
                    "page.camloInstalled", "page.camloXray", "page.posterBoard",
                    "page.installedWallpapers"]
        case .files:
            return ["page.fileBrowser", "page.funCacheClean", "page.funContainers",
                    "page.funDuplicates", "page.funDataMigration", "page.funWiFiShare",
                    "page.systemOverwrite",
                    "page.plistWorkspace"]
        case .maintenance:
            return ["page.systemTweaks", "page.profilesTool", "page.otaBlock", "page.screenTime", "page.airDrop",
                    "page.systemApps", "classic.fields", "page.keyCatalog", "page.keyCatalogSettingsPhone", "page.uiKitKeys"]
        case .diagnostics:
            return ["dash.diagnostics", "page.faultDiagnosis", "page.faultTranslator",
                    "page.diagnosticsExpansion", "page.accessProbe", "page.reportLens", "page.dependencyAnalyzer",
                    "page.acceptance", "page.safePatch", "page.structuredLog",
                    "page.sessionLog"]
        case .experimental:
            return ["page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze",
                    "page.probeMode", "page.siriAISpoof", "page.kernelLab"]
        case .more:
            return ["page.personalization", "page.appearance", "extra.otaUpdateCenter",
                    "classic.about", "dash.officialTools", "dash.advanced"]
        }
    }

    private static let membership = Dictionary(
        allCases.flatMap { group in group.orderedIDs.map { ($0, group) } },
        uniquingKeysWith: { first, _ in first })

    static func group(for feature: LilaFeature) -> Self {
        membership[LilaFeatureRegistry.canonicalID(feature.id)] ?? .more
    }
}

enum LilaToolDirectory {
    static var presetPreferencesTitle: String {
        LilaCopy.localized("预设排序与卡片显示", "Preset Order & Cards")
    }

    // Compact links still participate in search, custom ordering and favorites.
    static let shortLinks: Set<String> = ["dash.officialTools"]

    static func usesCard(_ feature: LilaFeature) -> Bool {
        feature.category == .tools && !shortLinks.contains(feature.id)
    }

    /// Cache only IDs. Re-resolve the names in the current language.
    /// A newly registered destination stays discoverable under More even
    /// before a curated position is added. Aliases never produce extra rows.
    private static let defaultIDs: [String] = {
        let visible = LilaFeatureRegistry.visible.map(\.id)
        let allowed = Set(visible)
        let curated = LilaFeatureRegistry.canonicalIDs(LilaToolGroup.allCases.flatMap(\.orderedIDs))
            .filter { allowed.contains($0) }
        let known = Set(curated)
        return curated + visible.filter { !known.contains($0) }.sorted()
    }()

    static var defaults: [LilaFeature] {
        LilaFeatureRegistry.features(ids: defaultIDs)
    }

    static let ids = Set(defaultIDs)

    enum Filter: Hashable {
        case all, custom, group(LilaToolGroup)

        var title: String {
            switch self {
            case .all: AL("All Categories")
            case .custom: LilaCopy.localized("按自定义顺序平铺", "Flat Custom Order")
            case .group(let group): group.title
            }
        }
    }

    /// The menu, its counts and its rows share the same post-hide snapshot.
    /// Keep the original flat order: a cross-category drag must be reversible.
    struct Listing {
        let flat: [LilaFeature]
        let groups: [LilaToolGroup]
        let members: [LilaToolGroup: [LilaFeature]]
        let allowsCustom: Bool

        init(order: String, hidden: String) {
            let visible = LilaToolDirectory.visible(order: order, hidden: hidden, group: nil)
            let grouped = Dictionary(grouping: visible, by: LilaToolGroup.group(for:))
            flat = visible
            members = grouped
            groups = LilaToolGroup.allCases.filter { grouped[$0] != nil }
            allowsCustom = !visible.isEmpty && LilaUsageStore.decode(order).contains {
                LilaToolDirectory.ids.contains(LilaFeatureRegistry.canonicalID($0))
            }
        }

        /// A drag across two categories is only visible in flat mode. Within
        /// a category, leave the current view alone. Reset restores grouping.
        func afterReordering(_ current: Filter) -> Filter {
            guard allowsCustom else { return .all }
            let grouped = groups.flatMap { members[$0] ?? [] }
            return grouped == flat ? resolved(current) : .custom
        }

        func resolved(_ requested: Filter) -> Filter {
            switch requested {
            case .custom where !allowsCustom: .all
            case .group(let group) where members[group] == nil: .all
            default: requested
            }
        }
    }

    /// A search is global even if a category was selected or a row was hidden.
    static func search(_ query: String, order: String) -> [LilaFeature] {
        LilaFeatureRegistry.search(query, within: ordered(order))
    }

    /// A catalog opened within the Network navigation stack must not
    /// offer a second way into its own root or other tabs' destinations.
    static func networkTools(_ query: String) -> [LilaFeature] {
        LilaFeatureRegistry.search(query, category: .network).filter { $0.auroraDestination != .networkHub }
    }

    static func ordered(_ raw: String) -> [LilaFeature] {
        guard !raw.isEmpty else { return defaults }
        let stored = LilaFeatureRegistry.features(ids: LilaUsageStore.decode(raw)).filter { ids.contains($0.id) }
        let included = Set(stored.map(\.id))
        return stored + defaults.filter { !included.contains($0.id) }
    }

    static func hiddenIDs(_ raw: String) -> Set<String> {
        Set(LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(raw))).intersection(ids)
    }

    static func visible(order: String, hidden: String, group: LilaToolGroup?) -> [LilaFeature] {
        let omitted = hiddenIDs(hidden)
        return ordered(order).filter { feature in
            !omitted.contains(feature.id) && (group == nil || LilaToolGroup.group(for: feature) == group)
        }
    }
}

/// Input-version cache for the tools listing (P1-1 item 5):
/// building a `Listing` groups the whole directory and computes
/// the visible set, and the view body used to rebuild it on
/// every evaluation. The listing is now built in this
/// state-layer cache and rebuilt only when its inputs (the
/// custom order or the hidden set) actually change.
@MainActor
final class LilaToolListingCache: ObservableObject {
    /// Explicit publisher: same defect class as
    /// AppSourceFilterCache (build #24 step 7) — no @Published
    /// properties means no synthesized `objectWillChange`,
    /// while AuroraToolsView holds this cache via @StateObject.
    /// The cache never sends on it; refresh is driven by the
    /// view's @AppStorage inputs, exactly as designed.
    nonisolated let objectWillChange = ObservableObjectPublisher()

    private var inputs: (order: String, hidden: String, language: String)?
    private var noteLanguage: String?
    private var notes: [String: String] = [:]

    func note(for feature: LilaFeature) -> String? {
        let language = LilaLanguage.selected
        if noteLanguage != language {
            noteLanguage = language
            notes.removeAll(keepingCapacity: true)
        }
        if let line = notes[feature.id] { return line.isEmpty ? nil : line }
        // These are static directory annotations; live device signals are never cached here.
        let line = FeatureCapabilityAnnotationResolver.annotation(
            featureID: feature.id, signals: .empty, registryStatus: feature.status,
            staticNote: feature.compatibility ?? feature.summary).shortLine
        notes[feature.id] = line ?? ""
        return line
    }
    private var cached: LilaToolDirectory.Listing?

    func listing(order: String, hidden: String) -> LilaToolDirectory.Listing {
        let language = LilaLanguage.selected
        if let inputs, inputs.order == order, inputs.hidden == hidden, inputs.language == language, let cached {
            return cached
        }
        let built = LilaToolDirectory.Listing(order: order, hidden: hidden)
        inputs = (order, hidden, language)
        cached = built
        return built
    }
}

private enum LilaToolScope: String, CaseIterable, Identifiable {
    case all, favorites, recent
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return LilaCopy.localized("全部", "All")
        case .favorites: return AL("Favorites")
        case .recent: return LilaCopy.localized("最近", "Recent")
        }
    }
}

/// A request owns its immutable inputs. Typing, changing language or leaving
/// the screen cancels both the idle delay and any in-flight indexing.
struct LilaSearchRequest: Equatable, Sendable {
    let query: String
    let order: String
    let networkOnly: Bool
    let language: String

    init(_ query: String, order: String, networkOnly: Bool = false) {
        self.query = LilaFeatureRegistry.searchKey(query)
        self.order = networkOnly ? "" : order
        self.networkOnly = networkOnly
        language = LilaLanguage.selected
    }

    func matches(_ search: @escaping @Sendable (String, String) -> [LilaFeature]) async -> [LilaFeature]? {
        guard !query.isEmpty else { return [] }
        do { try await Task.sleep(nanoseconds: 125_000_000) } catch { return nil }
        guard !Task.isCancelled else { return nil }
        let job = Task.detached(priority: .userInitiated) { [self] in
            guard !Task.isCancelled else { return [LilaFeature]() }
            return networkOnly ? LilaToolDirectory.networkTools(query) : search(query, order)
        }
        let results = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
        return Task.isCancelled || language != LilaLanguage.selected ? nil : results
    }
}

struct AuroraToolsView: View {
    var networkOnly = false
    @AppStorage(LilaUsageStore.professionalModeKey) private var professional = false
    @AppStorage(LilaUsageStore.toolsOrderKey) private var order = ""
    @AppStorage(LilaUsageStore.toolsHiddenKey) private var hidden = ""
    @AppStorage(LilaUsageStore.favoritesKey) private var favorites = ""
    @AppStorage(LilaUsageStore.recentKey) private var recent = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var scope: LilaToolScope = .all
    @State private var availableOnly = false
    @EnvironmentObject private var support: FeatureSupportCenter
    @State private var filter: LilaToolDirectory.Filter = .all
    @State private var query = ""
    @State private var appliedSearch: LilaSearchRequest?
    @State private var searchMatches: [LilaFeature] = []
    @StateObject private var listingCache = LilaToolListingCache()

    var body: some View {
        let request = LilaSearchRequest(query, order: order, networkOnly: networkOnly)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                if !request.query.isEmpty {
                    if appliedSearch == request { results(searchMatches) }
                    else { ProgressView().accessibilityLabel(AL("Search Features")) }
                } else if networkOnly {
                    results(LilaToolDirectory.networkTools(""))
                } else {
                    if textSize.isAccessibilitySize || textSize >= .xxxLarge {
                        scopePicker.pickerStyle(.menu)
                    } else {
                        scopePicker.pickerStyle(.segmented)
                    }
                    Toggle(isOn: $availableOnly) {
                        Text(LilaCopy.localized("只看可用", "Available only"))
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.ink)
                    }
                    .tint(LilaColors.brand)
                    .accessibilityIdentifier("aurora-tools-available-only")
                    switch scope {
                    case .all: allTools
                    case .favorites:
                        results(LilaFeatureRegistry.features(ids: LilaUsageStore.decode(favorites)))
                    case .recent:
                        results(Array(LilaFeatureRegistry.features(ids: LilaUsageStore.decode(recent))
                            .prefix(LilaUsageStore.maxRecentCount)))
                    }
                }
            }
            .padding(.horizontal, LilaSpacing.large)
            // Top rhythm matches Home (panelGap above the first
            // group); the bottom keeps the compact list margin.
            .padding(.top, NativeDesign.panelGap)
            .padding(.bottom, LilaSpacing.small)
            .lilaContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: request) {
            guard let matches = await request.matches({ query, order in
                LilaToolDirectory.search(query, order: order)
            }), !Task.isCancelled else { return }
            if searchMatches != matches { searchMatches = matches }
            appliedSearch = request.query.isEmpty ? nil : request
        }
        .lilaRefreshRateHint()
        .onChange(of: order) { _, updated in
            guard !networkOnly else { return }
            filter = listingCache.listing(order: updated, hidden: hidden).afterReordering(filter)
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        // List-grade shadows for every panel on this scroll
        // path (PERF-AUDIT P1-2).
        .lilaScrollingCards()
        .navigationTitle(networkOnly ? AL("Network Tools Catalog") : LilaCategory.tools.title)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: AL("Search Features"))
        .toolbar {
            if !networkOnly, let organizer = LilaFeatureRegistry.feature(id: "page.personalization") {
                ToolbarItem(placement: .topBarTrailing) {
                    AuroraFeatureLink(feature: organizer) {
                        Label(organizer.displayName, systemImage: "slider.horizontal.3")
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                    }
                    .frame(width: 44, height: 44)
                    .accessibilityIdentifier("aurora-tools-organize")
                }
            }
        }
    }

    private var scopePicker: some View {
        Picker(LilaCategory.tools.title, selection: $scope) {
            ForEach(LilaToolScope.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .accessibilityIdentifier("aurora-tools-scope")
    }

    @ViewBuilder
    private var allTools: some View {
        let listing = listingCache.listing(order: order, hidden: hidden)
        let selection = listing.resolved(filter)
        groupPicker(listing)
            .onChange(of: selection, initial: true) { _, value in
                if value != filter { filter = value }
            }
        switch selection {
        case .all:
            if listing.flat.isEmpty { empty }
            ForEach(listing.groups) { group in
                if let members = listing.members[group] {
                    HStack(spacing: 8) {
                        LilaSectionHeader(title: group.title)
                        Text(members.count.formatted())
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(LilaColors.selectedInk)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(LilaColors.brand.opacity(0.09), in: Capsule())
                    }
                    .padding(.top, LilaSpacing.small)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("aurora-tool-section.\(group.id)")
                    rows(members)
                }
            }
        case .custom: rows(listing.flat)
        case .group(let group): results(listing.members[group] ?? [])
        }
    }

    private func groupPicker(_ listing: LilaToolDirectory.Listing) -> some View {
        typealias Filter = LilaToolDirectory.Filter
        let stacked = textSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.xSmall))
            : AnyLayout(HStackLayout(spacing: LilaSpacing.medium))
        return layout {
            Menu {
                Picker(AL("All Categories"), selection: Binding(
                    get: { listing.resolved(filter) },
                    set: { filter = $0 })) {
                    Text(Filter.all.title + " · \(listing.flat.count)").tag(Filter.all)
                        .accessibilityIdentifier("aurora-category.all")
                    if listing.allowsCustom {
                        Text(Filter.custom.title).tag(Filter.custom)
                            .accessibilityIdentifier("aurora-category.custom")
                    }
                    ForEach(listing.groups) { group in
                        Text(group.title + " · \(listing.members[group]?.count ?? 0)")
                            .tag(Filter.group(group))
                            .accessibilityIdentifier("aurora-category.\(group.id)")
                    }
                }
            } label: {
                Label(listing.resolved(filter).title, systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: LilaSpacing.minTapTarget)
            }
            .accessibilityIdentifier("aurora-tools-categories")
            if !stacked { Spacer(minLength: 0) }
            Text(LilaCopy.localized("长按收藏或查看详情", "Hold for favorites or details"))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(stacked ? .leading : .trailing)
        }
    }

    @ViewBuilder
    private func results(_ features: [LilaFeature]) -> some View {
        if features.isEmpty { empty } else { rows(features) }
    }

    @ViewBuilder
    private func rows(_ features: [LilaFeature]) -> some View {
        // The available-only filter reads the same live
        // support states the badges render (FeatureSupport
        // Center) — one source for both.
        let visible = availableOnly
            ? features.filter { support.state(for: $0.id).isUsable }
            : features
        if visible.isEmpty, !features.isEmpty {
            Text(LilaCopy.localized("当前筛选下没有可用功能。", "No available features under this filter."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
                .padding(.vertical, LilaSpacing.small)
        } else {
            rowsGrid(visible)
        }
    }

    private func rowsGrid(_ features: [LilaFeature]) -> some View {
        let columns = LilaLayout.rowColumns(horizontalSizeClass, accessibility: textSize.isAccessibilitySize)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                        count: columns), spacing: 0) {
            ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                AuroraFeatureLink(feature: feature) {
                    directoryItem(feature)
                }
                .accessibilityIdentifier("aurora-catalog-feature.\(feature.id)")
                .accessibilityHint(LilaCopy.localized("长按可收藏或查看详情", "Touch and hold to save or see details"))
                .overlay(alignment: .bottom) {
                    if index + columns < features.count {
                        Divider().padding(.leading, 58).padding(.trailing, 12)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        // The rows sit on the shared 58000050 glass backdrop,
        // not a flat system-gray slab: the tools page shares the
        // brand canvas with Home, and a gray grouped background
        // reads as a foreign surface on it. The backdrop form
        // (pre-composited gradient fill + rim, no backdrop blur)
        // carries NO shadow: a group panel can run a thousand
        // points tall, and its shadow rasterized as one giant
        // offscreen pass exactly when the group scrolled in —
        // the "scroll a stretch, hitch once" pattern
        // (PERF-AUDIT P1-3).
        .nativeGlassBackdrop(cornerRadius: 22)
    }

    private var searching: Bool { !query.isEmpty }

    private func directoryItem(_ feature: LilaFeature) -> some View {
        let group = LilaToolGroup.group(for: feature)
        let note = listingCache.note(for: feature)
        return HStack(spacing: 11) {
            if !textSize.isAccessibilitySize {
                Image(systemName: feature.systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(group.accent)
                    .frame(width: 34, height: 34)
                    .background(group.accent.opacity(0.11),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.displayName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(LilaColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !feature.summary.isEmpty {
                    Text(feature.summary).font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .lineLimit(textSize.isAccessibilitySize || searching ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let shortLine = note {
                    Text(shortLine).font(.caption.weight(.semibold))
                        .foregroundStyle(LilaColors.selectedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // The live support badge: same computed state
                // as Home and the feature pages (FeatureSupport
                // Center), including the grey unverified state —
                // a row never claims a state the centre did not
                // compute.
                FeatureSupportBadgeView(featureID: feature.id)
                if professional {
                    Text(verbatim: feature.id)
                        .font(.caption.monospaced())
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var empty: some View {
        if searching {
            ContentUnavailableView.search(text: query)
        } else if networkOnly {
            ContentUnavailableView(AL("No Results"), systemImage: "network")
        } else if scope == .favorites {
            LilaEmptyState(title: LilaCopy.localized("还没有收藏", "No favorites yet"),
                           message: LilaCopy.localized("长按工具，选择添加到收藏。", "Touch and hold a tool to add it to Favorites."),
                           systemImage: "star")
        } else if scope == .recent {
            LilaEmptyState(title: LilaCopy.localized("还没有使用记录", "Nothing opened yet"),
                           message: LilaCopy.localized("打开过的功能会显示在这里。", "Tools you open will appear here."),
                           systemImage: "clock")
        } else {
            LilaEmptyState(title: LilaCopy.localized("此分类下没有可见工具", "No visible tools"),
                           message: LilaCopy.localized("换一个分类，或在整理工具中重新显示。", "Choose another category or show hidden tools in Organize Tools."),
                           systemImage: "eye.slash")
            if let organizer = LilaFeatureRegistry.feature(id: "page.personalization") {
                AuroraFeatureLink(feature: organizer) {
                    Label(organizer.displayName, systemImage: "slider.horizontal.3")
                }
                .buttonStyle(LilaAuroraSecondaryButtonStyle())
            }
        }
    }
}

struct AuroraToolsCustomization<Preferences: View>: View {
    @ViewBuilder var preferences: () -> Preferences
    @AppStorage(LilaUsageStore.toolsOrderKey) private var order = ""
    @AppStorage(LilaUsageStore.toolsHiddenKey) private var hidden = ""
    @State private var resetting = false

    var body: some View {
        let tools = LilaToolDirectory.ordered(order)
        let omitted = LilaToolDirectory.hiddenIDs(hidden)
        List {
            Section {
                NavigationLink { preferences() } label: {
                    Label(LilaToolDirectory.presetPreferencesTitle, systemImage: "rectangle.stack")
                }
                .accessibilityIdentifier("aurora-preset-preferences")
                Button(LilaCopy.localized("恢复默认排列和显示", "Reset Order & Visibility")) { resetting = true }
                    .disabled(hidden.isEmpty && order.isEmpty)
                    .confirmationDialog(LilaCopy.localized("恢复默认工具列表？", "Reset the tool list?"),
                                        isPresented: $resetting, titleVisibility: .visible) {
                        Button(LilaCopy.localized("恢复默认", "Reset"), role: .destructive) {
                            order = ""
                            hidden = ""
                        }
                    } message: {
                        Text(LilaCopy.localized("所有工具会按分类显示，收藏和首页不受影响。", "Show all tools by category. Your favorites and Home stay unchanged."))
                    }
            }
            Section {
                ForEach(tools) { feature in
                    let isHidden = omitted.contains(feature.id)
                    let category = LilaToolGroup.group(for: feature).title
                    Button {
                        var updated = LilaToolDirectory.hiddenIDs(hidden)
                        if updated.contains(feature.id) { updated.remove(feature.id) } else { updated.insert(feature.id) }
                        hidden = LilaUsageStore.encode(updated.sorted())
                    } label: {
                        HStack(spacing: LilaSpacing.medium) {
                            Label {
                                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                                    Text(feature.displayName).foregroundStyle(LilaColors.ink)
                                    Text(category).font(.caption).foregroundStyle(LilaColors.muted)
                                }
                            } icon: {
                                Image(systemName: feature.systemImage).foregroundStyle(LilaColors.ink)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: isHidden ? "eye.slash" : "eye")
                                .foregroundStyle(isHidden ? LilaColors.muted : LilaColors.brand)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(feature.displayName + " · " + category)
                    .accessibilityValue(isHidden ? LilaCopy.localized("已隐藏", "Hidden") : LilaCopy.localized("已显示", "Visible"))
                    .accessibilityIdentifier("aurora-tool-visible.\(feature.id)")
                }
                .onMove { from, target in
                    var ids = tools.map(\.id)
                    ids.move(fromOffsets: from, toOffset: target)
                    order = LilaUsageStore.encode(ids)
                }
            }
        }
        .navigationTitle(LilaCopy.localized("整理工具", "Organize Tools"))
        .navigationBarTitleDisplayMode(.inline)
        .lilaPageBackground()
        .toolbar { EditButton() }
    }
}
