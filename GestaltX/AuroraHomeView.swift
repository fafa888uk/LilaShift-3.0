// SPDX-License-Identifier: GPL-3.0-only
// A compact summary of observed device state, user-selected shortcuts
// and recent activity. Detailed reports live in their original routes.
import Combine
import Network
import NetworkExtension
import NetworkHubCore
import SigningEngine
import SwiftUI
import UIKit

/// Live network reachability for the home status area. Starts as
/// "not checked" and only changes when NWPathMonitor actually
/// reports — the monitor is cancelled when the owner goes away.
@MainActor
final class AuroraNetworkProbe: ObservableObject {
    struct Snapshot: Equatable {
        let status: Network.NWPath.Status
        let interfaceKind: String?
    }

    @Published private(set) var snapshot: Snapshot?
    var pathStatus: Network.NWPath.Status? { snapshot?.status }
    var interfaceKind: String? { snapshot?.interfaceKind }

    private var monitor: Network.NWPathMonitor?
    private var generation = UUID()
    private let queue = DispatchQueue(label: "com.huami.gestultx.aurora.network-probe")

    func start() {
        guard monitor == nil else { return }
        let monitor = Network.NWPathMonitor()
        let ticket = generation
        monitor.pathUpdateHandler = { [weak self] path in
            let kind: String?
            if path.usesInterfaceType(.wifi) { kind = AL("Wi-Fi") }
            else if path.usesInterfaceType(.cellular) { kind = AL("Cellular") }
            else if path.usesInterfaceType(.wiredEthernet) { kind = AL("Ethernet") }
            else { kind = nil }
            let next = Snapshot(status: path.status, interfaceKind: kind)
            DispatchQueue.main.async {
                guard let self, self.generation == ticket, self.snapshot != next else { return }
                self.snapshot = next
            }
        }
        monitor.start(queue: queue)
        self.monitor = monitor
    }

    func stop() {
        generation = UUID()
        monitor?.cancel()
        monitor = nil
        snapshot = nil
    }

    var statusText: String {
        guard let pathStatus else { return AL("Not Checked") }
        switch pathStatus {
        case .satisfied: return interfaceKind ?? LilaCopy.localized("路径可用", "Path available")
        case .requiresConnection: return LilaCopy.localized("等待连接", "Waiting for connection")
        case .unsatisfied: return LilaCopy.localized("离线", "Offline")
        @unknown default: return AL("Not Checked")
        }
    }
}

/// Overrides presentation inputs for fixed visual snapshots. The live app
/// always uses the default initializer and retains its existing readings.
struct AuroraHomeSnapshotInputs {
    let versionLabel: String
    let model: String
    let system: String
    let architecture: String
    let hardwareID: String
    let battery: String
    let storage: String
    let network: String
    let networkStatus: LilaFeatureStatus
    let pairing: String
    let favoriteIDs: [String]
    let recentIDs: [String]
}

enum AuroraStatusRoute: String, CaseIterable {
    case network = "extra.networkHub"
    case updates = "extra.otaUpdateCenter"
    case backups = "page.backups"
    case pairing = "page.dvtLocation"
}

/// Home is the first-screen showcase (2027-01-01 layout ruling):
/// exactly five headline features, in the owner's order — on-device
/// AI unlock, eSIM writing, virtual location, ID signing and device
/// beautify — followed by the "what makes LilaShift" highlights
/// panel. Everything else lives on the Tools page, grouped and
/// fully expanded. The device card, status rows, quick actions,
/// favorites and recents are personal/dynamic surfaces, not part
/// of this curated inventory. Sections stay mutually disjoint —
/// a feature pinned in the hero row is not repeated below it.
/// All Tools belongs to the header, not to the feature inventory.
enum AuroraHomeCore {
    static let signingID = "home.signing"

    struct Section: Identifiable {
        let id: String
        let title: String
        let note: String?
        let entryIDs: [String]
        init(id: String, title: String, note: String? = nil, entryIDs: [String]) {
            self.id = id; self.title = title; self.note = note; self.entryIDs = entryIDs
        }
    }

    /// The two fixed home bands (6.4.10 layout ruling, direction
    /// A: status hero, then the task band). Band one — the core
    /// three at the highest weight, directly under the hero:
    /// eSIM writing, Apple Intelligence, one-tap unlock. Band
    /// two — the supplement band in usefulness order, model
    /// spoofing first. Watch settings and the health centre do
    /// NOT hold static home slots (low frequency / unverified
    /// surfaces); they live in the tool directory.
    static var sections: [Section] {
        [
            Section(id: "core",
                    title: LilaCopy.localized("核心功能", "Core"),
                    entryIDs: ["page.esimWizard", "dash.aiOnly", "dash.unlock"]),
            Section(id: "common",
                    title: LilaCopy.localized("常用工具", "Essentials"),
                    entryIDs: ["extra.modelSpoof", "extra.networkHub", signingID,
                               "page.dvtLocation", "page.signingHealth", "page.networkProbe",
                               "page.beautify", "extra.cloudBackup", "page.backups",
                               "extra.otaUpdateCenter"]),
        ]
    }

    // The sortable essentials are the supplement band; the
    // core band is fixed by the layout ruling. (The hero's
    // status strip also shows a live VPN line — that is a
    // status readout, while the band row is the feature
    // entry the layout ruling places second; both stay.)
    static let essentialIDs = sections.last?.entryIDs ?? []

    static func orderedEssentials(_ raw: String) -> [String] {
        let defaults = essentialIDs
        let saved = LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(raw))
        var available = Set(defaults)
        // Pins survive upgrades. Retired entries, duplicates and the
        // dedicated Network service never occupy an editable tile.
        return (saved + defaults).filter { available.remove($0) != nil }
    }

    static var orderedIDs: [String] {
        sections.flatMap(\.entryIDs)
    }

    static let featureIDs = Set(orderedIDs)
    static let commonIDs: Set<String> =
        Set(sections.last?.entryIDs ?? [])
    /// Entries already fixed on Home outside the sections
    /// (device card, status rows): quick actions must not
    /// repeat them.
    static let fixedDisplayedIDs: Set<String> = commonIDs.union([
        "page.deviceDiagnostics", "extra.otaUpdateCenter",
        "extra.networkHub", "page.dvtLocation",
    ])

    /// A shortcut or pinned favorite is shown in its higher-priority slot
    /// instead of repeating down the page. Stored preferences stay intact.
    static func remainingSections(pinned: Set<String>) -> [Section] {
        let shown = Set(pinned.map(LilaFeatureRegistry.canonicalID))
        return sections.dropFirst(2).compactMap { section in
            let ids = section.entryIDs.filter { !shown.contains($0) }
            guard !ids.isEmpty else { return nil }
            return Section(id: section.id, title: section.title, note: section.note, entryIDs: ids)
        }
    }

    /// Memoizes `Layout` for the current preference inputs. Body
    /// used to rebuild the shortcut/favorite/recent resolution on
    /// every evaluation (optimization audit P1-1 #6); the inputs
    /// are exactly the four values below — registry data is
    /// static and usage stores are read through them — so an
    /// unchanged key means the previous Layout is still correct.
    final class LayoutCache {
        struct Key: Equatable {
            let gridEnabled: Bool
            let shortcuts: String
            let favoriteIDs: [String]
            let recentIDs: [String]
        }

        private var key: Key?
        private var cached: Layout?

        func layout(for key: Key) -> Layout {
            if let cached, self.key == key { return cached }
            let built = AuroraHomeCore.Layout(gridEnabled: key.gridEnabled,
                                              shortcuts: key.shortcuts,
                                              favoriteIDs: key.favoriteIDs,
                                              recentIDs: key.recentIDs)
            self.key = key
            cached = built
            return built
        }
    }

    /// Resolve priority once per render. A hidden shortcut grid occupies no slots.
    struct Layout {
        let quick: [LilaFeature]
        let favorites: [LilaFeature]
        let recent: [LilaFeature]
        /// The fixed core band (band one) and the supplement
        /// band (band two), rendered directly under the hero.
        let core: Section?
        let common: Section?
        let remaining: [Section]

        init(gridEnabled: Bool, shortcuts: String, favoriteIDs: [String], recentIDs: [String]) {
            let actions = gridEnabled ? LilaUsageStore.shortcuts(shortcuts) : []
            let fixed = AuroraHomeCore.commonIDs.union(actions.map(\.id))
            let saved = LilaFeatureRegistry.features(ids: favoriteIDs).filter { !fixed.contains($0.id) }
            let pinned = fixed.union(saved.map(\.id))
            quick = actions
            favorites = saved
            recent = Array(LilaFeatureRegistry.features(ids: recentIDs)
                .filter { !pinned.contains($0.id) && !AuroraHomeCore.featureIDs.contains($0.id) }
                .prefix(LilaUsageStore.maxRecentCount))
            core = AuroraHomeCore.sections.first
            common = AuroraHomeCore.sections.last
            remaining = AuroraHomeCore.remainingSections(pinned: pinned)
        }
    }
}

/// The three local reads have independent data sources. A slow keychain
/// query must not hold up disk status or defer the signing check. Each
/// branch stays on the main actor only to schedule work and apply results.
/// Network callbacks and an explicit device read are not timed here.
enum HomeSummaryRefresh {
    typealias Read = @MainActor @Sendable () async -> Void

    @MainActor
    static func run(storage: @escaping Read, pairing: @escaping Read, signing: @escaping Read) async -> Duration? {
        guard !Task.isCancelled else { return nil }
        let start = ContinuousClock.now
        async let disk: Void = storage()
        async let pair: Void = pairing()
        async let grants: Void = signing()
        _ = await (disk, pair, grants)
        return Task.isCancelled ? nil : start.duration(to: .now)
    }

    static func label(for elapsed: Duration) -> String {
        guard elapsed >= .milliseconds(1) else { return "<1 ms" }
        let parts = elapsed.components
        return "\(parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000) ms"
    }
}

/// Tab re-entry should be cheap; a pull is an explicit request for current
/// capacity. A slow automatic read may not overwrite a newer manual result.
struct HomeCapacityReading {
    private(set) var value: String?
    private(set) var sampledAt: ContinuousClock.Instant?
    private var ticket: UInt = 0

    mutating func begin(force: Bool, now: ContinuousClock.Instant = .now) -> UInt? {
        if !force, let sampledAt, sampledAt.duration(to: now) < (value == nil ? .seconds(5) : .seconds(60)) {
            return nil
        }
        ticket &+= 1
        return ticket
    }

    mutating func finish(_ result: String?, ticket: UInt, now: ContinuousClock.Instant = .now) {
        guard self.ticket == ticket else { return }
        value = result
        sampledAt = now
    }
}

/// Width bands use the current window (including Split View), not the model.
/// Publishing a band change, not each pixel of a resize, keeps scrolling stable.
struct HomeDashboardLayout: Equatable {
    enum Band: Equatable {
        case narrow, phone, wide
        init(width: CGFloat) {
            self = width < 365 ? .narrow : (width >= 752 ? .wide : .phone)
        }
    }
    let band: Band
    let type: DynamicTypeSize
    var split: Bool { band == .wide && type < .xLarge }
    var stackLinks: Bool { band == .narrow || type >= .xLarge }
    var stackMetrics: Bool { type >= .xxLarge || (band == .narrow && type >= .xLarge) }
    var margin: CGFloat { band == .narrow ? 14 : (band == .wide ? 24 : 18) }
    var columns: Int { type >= .xxxLarge ? 1 : (type >= .xLarge ? 2 : 3) }
    var gap: CGFloat { band == .narrow ? 10 : 12 }

    static func timeLeft(until expiry: Date, now: Date) -> String {
        let seconds = expiry.timeIntervalSince(now)
        guard seconds.isFinite else { return LilaCopy.localized("待核对", "Check") }
        if seconds <= 0 { return LilaCopy.localized("已过期", "Expired") }
        let hours = Int(min(10_000_000, seconds / 3600))
        if hours >= 24 { return LilaCopy.localized("\(hours / 24) 天", "\(hours / 24)d") }
        if hours >= 1 { return LilaCopy.localized("\(hours) 小时", "\(hours)h") }
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return LilaCopy.localized("\(minutes) 分钟", "\(minutes)m")
    }
}

struct AuroraHomeView: View {
    private let snapshotInputs: AuroraHomeSnapshotInputs?

    private let selectCategory: ((LilaCategory) -> Void)?

    init(snapshotInputs: AuroraHomeSnapshotInputs? = nil, selectCategory: ((LilaCategory) -> Void)? = nil) {
        self.selectCategory = selectCategory
        self.snapshotInputs = snapshotInputs
    }

    @StateObject private var networkProbe = AuroraNetworkProbe()
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics: HomeDiagnosticsCache?
    @StateObject private var updateCenter = OTAUpdateCenter.shared
    @State private var pairingStatus: LilaFeatureStatus = .notChecked
    @AppStorage(LilaUsageStore.gridKey) private var gridEnabled = LilaUsageStore.defaultGridEnabled
    @AppStorage(LilaUsageStore.shortcutsKey) private var shortcutIDs = LilaUsageStore.recommended
    @AppStorage(LilaUsageStore.toolsOrderKey) private var toolOrder = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @ObservedObject private var signing = SigningCenter.shared
    @StateObject private var certificate = HomeTokenCertStatusModel()
    @State private var showsDeviceAccess = false
    @State private var readTab = false
    @State private var vpnRevision = 0
    @State private var vpnStatusText: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
    @State private var showingHomeSearch = false
    @State private var scrolledUnderHeader = false
    @State private var windowBand: HomeDashboardLayout.Band?
    @Environment(\.accessibilityReduceTransparency) private var solidSurfaces
    @Environment(\.lilaLightweightEffects) private var lightweightEffects

    private var dashboard: HomeDashboardLayout {
        HomeDashboardLayout(band: windowBand ?? (horizontalSizeClass == .regular ? .wide : .phone), type: textSize)
    }
    @FocusState private var homeSearchFocused: Bool
    @AppStorage(LilaUsageStore.essentialsOrderKey) private var essentialsOrder = ""
    @State private var editingEssentials = false
    @AppStorage(CloudBackupAuto.confirmedUploadKey) private var lastCloudUpload = 0.0
    @State private var layoutCache = AuroraHomeCore.LayoutCache()
    @State private var appliedSearch: LilaSearchRequest?
    private var searchRequest: LilaSearchRequest { LilaSearchRequest(searchText, order: toolOrder) }
    @State private var searchMatches: [LilaFeature] = []
    @State private var capacity = HomeCapacityReading()
    @State private var refreshingSummary = false
    @State private var lastSummaryDuration: Duration?
    @State private var pairingRevision: UInt = 0
    @State private var batteryPercent: Int?
    @State private var ownsBatteryMonitoring = false

    /// Entrance stagger plays only in the live app; snapshot
    /// hosts inject inputs and capture the first frame, which
    /// must already show the finished page.
    private var entranceEnabled: Bool { snapshotInputs == nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NativeDesign.panelGap) {
                if LilaFeatureRegistry.searchKey(searchText).isEmpty {
                    let layout = layoutCache.layout(for: .init(
                        gridEnabled: gridEnabled, shortcuts: shortcutIDs,
                        favoriteIDs: snapshotInputs?.favoriteIDs ?? LilaUsageStore.decode(favoritesRaw),
                        recentIDs: snapshotInputs?.recentIDs ?? LilaUsageStore.decode(recentRaw)))
                    // Direction A: the status hero first, then
                    // the task bands full-width beneath it —
                    // the core three as large cards, then the
                    // supplement band. (The pre-6.4.10 layout
                    // parked the essentials beside the hero on
                    // wide screens; the bands are the page's
                    // main act now and take the full width.)
                    VStack(alignment: .leading, spacing: dashboard.gap) {
                        deviceOverviewCard
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lilaEntrance(index: 0, key: "home.deviceOverview", enabled: entranceEnabled)
                        readRecovery
                        homeStatusCard
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let core = layout.core {
                        coreBand(core)
                            .lilaEntrance(index: 1, key: "home.coreBand", enabled: entranceEnabled)
                    }
                    if let common = layout.common {
                        commonBand(common)
                            .lilaEntrance(index: 2, key: "home.commonBand", enabled: entranceEnabled)
                    }
                    installationCard
                    if !layout.quick.isEmpty { quickActionsSection(layout.quick) }
                    favoritesSection(layout.favorites)
                    smartStatusSection
                        .lilaEntrance(index: 7, key: "home.smartStatus", enabled: entranceEnabled)
                    recentSection(layout.recent)
                    ForEach(Array(layout.remaining.enumerated()), id: \.element.id) { index, section in
                        coreCategory(section, entranceIndex: index + 3)
                    }
                    highlightsSection
                    recentModificationsSection
                } else {
                    searchResultsSection
                }
            }
            .padding(.horizontal, dashboard.margin)
            .padding(.top, 8)
            // The floating search capsule overlays the bottom of
            // the scroll view (58000065 #27 render: it covered the
            // last cards' text), so the content carries capsule
            // clearance on top of the usual panel gap.
            .padding(.bottom, NativeDesign.panelGap + NativeDesign.searchCapsuleClearance)
            .lilaContentWidth()
        }
        // Attach to the scroller, not to the composite view. Otherwise
        // SwiftUI propagates the root ID into every safe-area header control.
        .accessibilityIdentifier("aurora-screen-home")
        // Every card on this scroll path uses the list-grade
        // shadow (PERF-AUDIT P1-2).
        .lilaScrollingCards()
        .onGeometryChange(for: HomeDashboardLayout.Band.self) { proxy in
            HomeDashboardLayout.Band(width: proxy.size.width)
        } action: { windowBand = $0 }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .refreshable { await refreshSummary() }
        .sheet(isPresented: $editingEssentials) {
            NavigationStack {
                List {
                    ForEach(LilaFeatureRegistry.features(ids: AuroraHomeCore.orderedEssentials(essentialsOrder))) { item in
                        Label(essentialTitle(item), systemImage: item.systemImage)
                    }
                    .onMove { source, destination in
                        var ids = AuroraHomeCore.orderedEssentials(essentialsOrder)
                        ids.move(fromOffsets: source, toOffset: destination)
                        essentialsOrder = LilaUsageStore.encode(ids)
                    }
                    Button(LilaCopy.localized("恢复默认排序", "Restore default order")) { essentialsOrder = "" }
                }
                .environment(\.editMode, .constant(.active))
                .navigationTitle(LilaCopy.localized("常用工具排序", "Reorder essentials"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Done")) { editingEssentials = false }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .lilaRefreshRateHint()
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 1
        } action: { _, scrolled in
            scrolledUnderHeader = scrolled
        }
        .background(LilaBrandCanvas())
        .navigationTitle(AL("Home"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .background { LilaHomeAuroraBackdrop() }
        .safeAreaInset(edge: .top, spacing: 0) {
            homeHeader
                .padding(.horizontal, dashboard.margin)
                .padding(.vertical, 3)
                .lilaContentWidth()
                .frame(maxWidth: .infinity)
                .background {
                    // The header surface is always mounted; only
                    // its opacity follows the scroll position.
                    // Swapping a real material in and out at the
                    // scroll threshold used to rebuild the blur
                    // compositing chain mid-scroll and hitch
                    // (PERF-AUDIT P2-1). The surface itself is the
                    // same pre-composited canvas tone the cards
                    // use — no live backdrop blur anywhere on the
                    // home scroll path.
                    NativeDesign.canvas
                        .ignoresSafeArea(edges: .top)
                        .opacity(scrolledUnderHeader ? 0.92 : 0)
                }
        }
        .task(id: searchRequest) { [request = searchRequest] in
            guard let matches = await request.matches({ query, order in
                LilaToolDirectory.search(query, order: order)
            }), !Task.isCancelled else { return }
            if searchMatches != matches { searchMatches = matches }
            appliedSearch = request.query.isEmpty ? nil : request
        }
        .task(id: scenePhase) {
            guard snapshotInputs == nil, scenePhase == .active else { return }
            AutoRestoreEngine.shared.appBecameActive()
            refreshBattery()
            await refreshStorageIfNeeded()
            guard !Task.isCancelled else { return }
            await probeSmartStatus()
        }
        .onAppear {
            guard snapshotInputs == nil else { return }
            // Both top cards share this model. Recycling a LazyVStack
            // child must not cancel a permission check in the other one.
            certificate.start()
            networkProbe.start()
            if !UIDevice.current.isBatteryMonitoringEnabled {
                UIDevice.current.isBatteryMonitoringEnabled = true
                ownsBatteryMonitoring = true
            }
            refreshBattery()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            guard snapshotInputs == nil else { return }
            refreshBattery()
        }
        .onDisappear {
            certificate.stop()
            networkProbe.stop()
            if ownsBatteryMonitoring {
                UIDevice.current.isBatteryMonitoringEnabled = false
                ownsBatteryMonitoring = false
            }
        }
    }

    // MARK: Brand header

    // The system's leading toolbar slot can be as narrow as one glyph.
    // Keep the wordmark and the two actions in the content's own width.
    @ViewBuilder private var homeHeader: some View {
        if showingHomeSearch {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(AL("Search Features"), text: $searchText)
                    .accessibilityIdentifier("aurora-home-search-field")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($homeSearchFocused)
                    .submitLabel(.search)
                    .onAppear { homeSearchFocused = true }
                    .onSubmit { homeSearchFocused = false }
                Button {
                    homeSearchFocused = false
                    searchText = ""
                    showingHomeSearch = false
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("Close"))
                .accessibilityIdentifier("aurora-home-search-close")
            }
            .padding(.leading, 15)
            .foregroundStyle(LilaColors.ink)
            .background { LilaHomePanel(radius: 26) }
        } else {
            HStack(spacing: 8) {
                brandHeader
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("aurora-home-wordmark")
                Spacer(minLength: 0)
                Button { showingHomeSearch = true } label: { headerIcon("magnifyingglass") }
                    .accessibilityIdentifier("aurora-home-open-search")
                    .accessibilityLabel(AL("Search Features"))
                NavigationLink(value: AuroraCatalogRoute(featureID: "page.appearance")) {
                    headerIcon("gearshape")
                }
                .accessibilityIdentifier("aurora-home-settings")
                .accessibilityLabel(AL("Settings"))
            }
            .buttonStyle(LilaCardPressStyle(scale: 0.94))
        }
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(LilaColors.ink)
            .frame(width: 39, height: 39)
            .background { LilaHomePanel(radius: 20) }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var brandHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: "紫序").font(.title2.bold())
            if textSize < .xxxLarge {
                Text(verbatim: "LilaShift")
                    .font(.subheadline.weight(.semibold)).fontDesign(.rounded)
                    .foregroundStyle(LilaColors.selectedInk)
            }
        }
        .foregroundStyle(LilaColors.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "紫序 LilaShift"))
    }

    @ViewBuilder
    private var readRecovery: some View {
        if snapshotInputs == nil, !model.hasDocument, model.lastLiveReadError != nil, !model.isReading {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Label(LilaCopy.localized("暂时无法读取设备配置。仍可使用其他工具。", "Device configuration could not be read. Other tools are still available."),
                      systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                Button(AL("Read Again"), systemImage: "arrow.clockwise") {
                    Task { await model.connectForAuroraIfNeeded(showErrorAlert: true) }
                }
                .disabled(model.isBusy || model.changeCount != 0)
                .frame(minHeight: 44)
            }
        }
    }

    // MARK: Device overview

    private var deviceOverviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            deviceTitle
                .padding(.horizontal, 5)
            let metricsLayout = dashboard.stackMetrics
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            metricsLayout { deviceMetrics }
                .padding(.horizontal, 5)
            accessRail
            heroSuggestionRow
            if let lastSummaryDuration {
                Label(LilaCopy.localized("本地刷新 · ", "Local refresh · ")
                      + HomeSummaryRefresh.label(for: lastSummaryDuration),
                      systemImage: "arrow.clockwise")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 5)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("home-refresh-receipt")
            }
        }
        .padding(.top, 12)
        .padding([.horizontal, .bottom], 12)
        .foregroundStyle(.white)
        .background { LilaHomeDeviceBackdrop() }
        .sheet(isPresented: $showsDeviceAccess) { [readTab, lastSummaryDuration] in
            NavigationStack {
                deviceAccessDetails(readTab: readTab, elapsed: lastSummaryDuration)
            }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .task(id: scenePhase) {
            guard snapshotInputs == nil, scenePhase == .active else { return }
            if !signing.busy && (signing.overviewReadAt == nil || signing.overviewStale) {
                _ = await signing.readOverview()
            }
            if !Task.isCancelled { certificate.refreshOnForeground() }
        }
        .onReceive(signing.$overview.dropFirst()) { _ in
            if snapshotInputs == nil { certificate.refresh() }
        }
        .onChange(of: signing.overviewStale) { _, _ in
            if snapshotInputs == nil { certificate.refresh() }
        }
    }

    private var deviceTitle: some View {
        let identity = LilaDeviceIdentity.current
        let device = snapshotInputs?.model ?? identity.marketingName
        let system = snapshotInputs?.system ?? identity.systemVersion
        return NavigationLink(value: AuroraCatalogRoute(featureID: "page.deviceDiagnostics")) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(device)
                        .font(.title2.bold()).fontDesign(.rounded)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 7) {
                        Text(system).font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                        if let packageLabel, textSize < .xxxLarge {
                            Text(verbatim: packageLabel)
                                .font(.caption2.bold())
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.white.opacity(0.16), in: Capsule())
                        }
                    }
                    if snapshotInputs == nil && identity.isSimulator {
                        Label(LilaCopy.localized("模拟器", "Simulator"), systemImage: "desktopcomputer")
                            .font(.caption)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                if textSize < .xxLarge {
                    BrandMark(size: dashboard.band == .narrow ? 50 : 62)
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(LilaCardPressStyle())
        .accessibilityIdentifier("aurora-device-overview")
        .accessibilityHint(LilaCopy.localized("查看设备详情", "View device details"))
    }

    private var accessRail: some View {
        let stacked = dashboard.stackLinks
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            Button {
                readTab = false
                showsDeviceAccess = true
            } label: {
                accessItem(LilaCopy.localized("签名权限", "Permissions"), "checkmark.shield") {
                    Text(permissionSummary)
                }
            }
            .accessibilityIdentifier("home-signing-permissions")
            if stacked {
                Rectangle().fill(.white.opacity(0.17)).frame(height: 0.7)
            } else {
                Rectangle().fill(.white.opacity(0.2)).frame(width: 0.7, height: 32)
            }
            Button {
                readTab = true
                showsDeviceAccess = true
            } label: {
                accessItem(AL("Device Read"), "waveform.path.ecg") { deviceReadStatus }
            }
            .accessibilityIdentifier("home-device-read")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(.black.opacity(0.17), in: Capsule())
    }

    private var packageLabel: String? {
        guard snapshotInputs == nil, !signing.overviewStale,
              let variant = signing.overview.displayVariant else { return nil }
        return variant == .full ? "Full" : "Free"
    }

    private var packageSuffix: String { packageLabel.map { " · " + $0 } ?? "" }

    private func accessItem<Detail: View>(_ title: String, _ icon: String,
                                          @ViewBuilder detail: () -> Detail) -> some View {
        HStack(spacing: 7) {
            if !textSize.isAccessibilitySize {
                Image(systemName: icon).font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                ViewThatFits(in: .horizontal) {
                    Text(title).font(.subheadline.weight(.semibold)).fixedSize()
                    Text(title).font(.footnote.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                detail().font(.caption).foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.75)).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var permissionSummary: String {
        let snapshot = certificate.snapshot
        if snapshotInputs != nil { return AL("Not Checked") }
        if !snapshot.checked { return LilaCopy.localized("读取中", "Loading") }
        if signing.overviewStale { return LilaCopy.localized("签名资料读取失败", "Signing data unavailable") }
        if let deadline = signing.overview.installed?.expiry ?? signing.overview.hostOnlyExpiry, deadline <= Date() {
            return LilaCopy.localized("当前签名已过期", "Installed signature expired")
        }
        // A known pending state does not hang on the hero as a
        // permanent warning line: the rail shows a neutral
        // marker and the specific state moves into the hero's
        // suggestion slot below, which disappears once handled.
        if heroPermissionIssue != nil {
            return LilaCopy.localized("有待处理项", "Action needed")
        }
        return snapshot.grants.summary(matches: snapshot.bundleMatches)
    }

    /// The hero's suggestion slot content: the first
    /// actionable permission state, in the same priority the
    /// grants summary uses. Nil when nothing needs handling —
    /// the slot then renders nothing at all.
    private var heroPermissionIssue: String? {
        guard snapshotInputs == nil else { return nil }
        let snapshot = certificate.snapshot
        guard snapshot.checked, !signing.overviewStale else { return nil }
        if snapshot.bundleMatches == false {
            return LilaCopy.localized("包名不一致", "Bundle ID mismatch")
        }
        let grants = snapshot.grants
        if grants.tunnel != .notBundled, grants.mainVPN.absent || grants.tunnel.absent {
            return LilaCopy.localized("VPN 权限不全", "VPN permission incomplete")
        }
        if grants.sharedGroup.absent {
            return LilaCopy.localized("缺少共享组", "Shared group missing")
        }
        if grants.shareLink == .mismatch || grants.tunnelLink == .mismatch {
            return LilaCopy.localized("共享组不匹配", "Shared group mismatch")
        }
        if grants.widgetLink == .mismatch {
            return LilaCopy.localized("小组件共享组不匹配", "Widget group mismatch")
        }
        return nil
    }

    /// Suggestion row inside the hero: names the pending
    /// state and offers the way to handle it; gone the moment
    /// the state clears.
    @ViewBuilder private var heroSuggestionRow: some View {
        if let issue = heroPermissionIssue {
            NavigationLink {
                PermissionOverviewView()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb")
                        .font(.footnote.weight(.semibold))
                    Text(LilaCopy.localized("建议处理：", "Suggested: ") + issue)
                        .font(.footnote.weight(.medium))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text(LilaCopy.localized("去处理", "Handle"))
                        .font(.footnote.weight(.bold))
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(.white.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-hero-suggestion")
        }
    }

    private var installedRemaining: String {
        guard snapshotInputs == nil else { return AL("Not Checked") }
        if signing.overviewStale { return LilaCopy.localized("读取失败", "Read failed") }
        guard let expiry = signing.overview.installed?.expiry ?? signing.overview.hostOnlyExpiry else {
            return signing.overviewReadAt == nil
                ? LilaCopy.localized("读取中", "Loading")
                : LilaCopy.localized("待核对", "Check")
        }
        return HomeDashboardLayout.timeLeft(until: expiry, now: Date())
    }

    private var installedScope: String {
        if snapshotInputs == nil, !signing.overviewStale, signing.overview.installed == nil {
            if signing.overview.hostOnlyExpiry != nil { return LilaCopy.localized("主程序剩余", "Host expiry") }
            if signing.overviewReadAt != nil { return LilaCopy.localized("缺到期信息", "Expiry missing") }
        }
        return LilaCopy.localized("签名剩余", "Signing left")
    }

    private var savedMaterialStatus: String {
        if snapshotInputs != nil { return AL("Not Checked") }
        if signing.overviewStale { return LilaCopy.localized("上次更新失败", "Refresh failed") }
        guard signing.overviewReadAt != nil else { return LilaCopy.localized("读取中", "Loading") }
        let overview = signing.overview
        if overview.certificateUnreadable || overview.profileUnreadableCount > 0 {
            return LilaCopy.localized("部分未读取", "Partly unreadable")
        }
        guard overview.materialSaved || overview.profileCount > 0 else {
            return LilaCopy.localized("未保存", "Not saved")
        }
        if let expiry = overview.certificateExpiry, expiry <= Date() {
            return LilaCopy.localized("证书已过期", "Certificate expired")
        }
        return LilaCopy.localized("\(overview.profileCount) 份描述文件", "\(overview.profileCount) profiles")
    }

    private func deviceAccessDetails(readTab: Bool, elapsed: Duration?) -> some View {
        Form {
            Picker(LilaCopy.localized("权限与读取", "Permissions and reads"), selection: self.$readTab) {
                Text(LilaCopy.localized("签名权限", "Signing")).tag(false)
                Text(AL("Device Read")).tag(true)
            }
            .pickerStyle(.segmented)
            if readTab {
                deviceReadSection(lastSummaryDuration: elapsed)
            } else {
                installedAccessSection
                savedAccessSection
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .navigationTitle(readTab ? AL("Device Read") : LilaCopy.localized("签名权限", "Signing permissions"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L("Done")) { showsDeviceAccess = false }
                    .accessibilityIdentifier("home-access-close")
            }
        }
        .refreshable {
            if readTab {
                await refreshHomeDevice()
            } else if !signing.busy {
                _ = await signing.readOverview()
                await certificate.recheckSignature()
            }
        }
    }

    @ViewBuilder private var installedAccessSection: some View {
        let snapshot = certificate.snapshot
        let grants = snapshot.grants
        Section {
            LilaSignatureBanner(title: LilaCopy.localized("当前安装包", "Installed package") + packageSuffix,
                                value: installedRemaining,
                                detail: installedScope)
                .accessibilityIdentifier("home-installed-validity")
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if !signing.overviewStale, let expiry = signing.overview.installed?.expiry {
                LabeledContent(LilaCopy.localized("到期时间", "Expires"), value: expiry.formatted())
            } else if !signing.overviewStale, signing.overviewReadAt != nil {
                if let date = signing.overview.hostOnlyExpiry {
                    LabeledContent(LilaCopy.localized("主程序到期", "Host expires"), value: date.formatted())
                }
                Text(signing.overview.expiryExplanation)
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if signing.overviewStale {
                Text(LilaCopy.localized("签名资料读取失败，下拉重新检测。", "Signing material unavailable. Pull down to check again."))
                    .font(.footnote)
            } else if let variant = signing.overview.displayVariant {
                LabeledContent(LilaCopy.localized("安装包类型", "Package"), value: variant == .full ? "Full" : "Free")
            }
            LabeledContent(LilaCopy.localized("签名包名", "Signed bundle ID"),
                           value: snapshot.bundleMatches.map {
                $0 ? LilaCopy.localized("匹配", "Matches") : LilaCopy.localized("不匹配", "Mismatch")
            } ?? AL("Not Checked"))
            grantRow("Siri", grants.siri)
            grantRow(LilaCopy.localized("主程序 VPN", "App VPN"), grants.mainVPN)
            grantRow(LilaCopy.localized("隧道扩展 VPN", "Tunnel VPN"), grants.tunnel)
            grantRow(LilaCopy.localized("应用共享组", "App Groups"), grants.sharedGroup)
            grantRow(LilaCopy.localized("健康数据", "HealthKit"), grants.health)
            InstalledGroupReadings(grants: grants)
        } header: {
            Text(LilaCopy.localized("当前安装包", "Installed package"))
        } footer: {
            Text(InstalledGroupReadings.note)
        }
    }

    private func refreshHomeDevice() async {
        guard !model.isBusy, !model.readGatePending, model.changeCount == 0,
              !model.hasDocument || model.sourceIsDevice else { return }
        await model.connect(showErrorAlert: false)
    }

    private func deviceReadSection(lastSummaryDuration: Duration?) -> some View {
        Section {
            HStack(spacing: 12) {
                BrandMark(size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(LilaDeviceIdentity.current.marketingName).font(.headline)
                    Text(LilaDeviceIdentity.current.systemVersion + packageSuffix)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            LabeledContent(AL("Device Read")) { deviceReadStatus }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home-read-status")
            if let date = model.lastLiveReadAt {
                LabeledContent(LilaCopy.localized("上次读取成功", "Last successful read"), value: date.formatted())
            }
            if !model.readGatePending, let elapsed = model.lastReadAttemptMilliseconds {
                LabeledContent(LilaCopy.localized("上次尝试耗时", "Last attempt"), value: "\(elapsed) ms")
            }
            if let lastSummaryDuration {
                LabeledContent(LilaCopy.localized("首页本地刷新", "Local home refresh"),
                               value: HomeSummaryRefresh.label(for: lastSummaryDuration))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("home-local-refresh-duration")
            }
            if let message = model.lastLiveReadError {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            if model.changeCount != 0 || (model.hasDocument && !model.sourceIsDevice) {
                Text(LilaCopy.localized("请先处理当前更改或关闭本地副本，再读取设备。", "Finish pending changes or close the local copy before reading the device."))
                    .font(.footnote)
            } else {
                Button(AL("Read Again"), systemImage: "arrow.clockwise") {
                    Task { await refreshHomeDevice() }
                }
                .buttonStyle(.borderedProminent)
                .tint(NativeDesign.prominentFill)
                .controlSize(.large)
                .disabled(model.isBusy || model.readGatePending)
            }
        } header: {
            Text(LilaCopy.localized("设备读取", "Device read"))
        }
    }

    private var savedAccessSection: some View {
        Section {
            LabeledContent(LilaCopy.localized("本机保存资料", "Saved material"), value: savedMaterialStatus)
            if !signing.overviewStale, let date = signing.overview.certificateExpiry {
                LabeledContent(LilaCopy.localized("已保存证书到期", "Saved certificate expires"),
                               value: date.formatted(date: .abbreviated, time: .omitted))
            }
            if !signing.overviewStale, signing.overview.materialSaved,
               let caps = signing.overview.capabilities {
                capabilityRow(LilaCopy.localized("签署应用", "App signing"), caps.appSigning)
                capabilityRow(LilaCopy.localized("紫序续签", "Self-renewal"), caps.selfRenewal)
                capabilityRow(LilaCopy.localized("设备授权", "Device coverage"), caps.deviceAuthorized)
            }
            NavigationLink { SigningCapabilityView() } label: {
                Label(LilaCopy.localized("证书能力检测", "Check signing material"), systemImage: "checkmark.seal")
            }
        } header: {
            Text(LilaCopy.localized("导入证书与描述文件", "Imported certificates and profiles"))
        } footer: {
            Text(LilaCopy.localized("导入的证书不改变已安装紫序的权限或到期时间。", "Importing a certificate does not change the installed app’s entitlements or expiry."))
        }
    }

    private func capabilityRow(_ title: String, _ value: Bool) -> some View {
        LabeledContent(title, value: value ? LilaCopy.localized("条件满足", "Requirements met")
                                           : LilaCopy.localized("待核对", "Check required"))
    }

    private func grantRow(_ title: String, _ value: HomeGrant) -> some View {
        LabeledContent(title) {
            Text(value.label)
                .foregroundStyle(value == .effective ? LilaColors.success : LilaColors.muted)
        }
    }

    @ViewBuilder private var deviceMetrics: some View {
        metric(AL("Battery"), value: snapshotInputs?.battery ?? batteryText)
        metric(LilaCopy.localized("可用空间", "Free space"), value: snapshotInputs?.storage ?? storageText)
        metric(installedScope, value: installedRemaining)
    }

    private func metric(_ label: String, value: String) -> some View {
        let number = Text(value == AL("Not Checked") ? "—" : value)
            .font(.title3.weight(.semibold).monospacedDigit()).fontDesign(.rounded)
        let caption = Text(label).font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.82))
        return Group {
            if dashboard.stackMetrics {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        number.fixedSize()
                        Spacer(minLength: 10)
                        caption.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        caption.fixedSize(horizontal: false, vertical: true)
                        number.fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    number.lineLimit(2).minimumScaleFactor(0.78)
                        .fixedSize(horizontal: false, vertical: true)
                    caption.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    @ViewBuilder
    private var deviceReadStatus: some View {
        if snapshotInputs != nil { Text(AL("Not Checked")) }
        else if model.isReading || model.readGatePending { Text(AL("Cache Read In Progress")) }
        else if model.hasDocument && !model.sourceIsDevice { Text(AL("Local configuration copy")) }
        else if model.lastLiveReadError != nil { Text(AL("Read Failed")) }
        else if model.sourceIsDevice, let date = model.lastLiveReadAt {
            let value = date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated,
                                       time: .shortened)
            Text(LilaCopy.localized("成功 · ", "Read · ") + value)
        } else { Text(AL("Not Checked")) }
    }

    private var batteryText: String {
        batteryPercent.map { "\($0)%" } ?? AL("Unavailable")
    }

    private func refreshBattery() {
        let level = UIDevice.current.batteryLevel
        let next = level.isFinite && (0...1).contains(level) ? Int((level * 100).rounded()) : nil
        if batteryPercent != next { batteryPercent = next }
    }

    private var storageText: String {
        capacity.value ?? (capacity.sampledAt == nil ? AL("Not Checked") : AL("Unavailable"))
    }

    // Pull-to-refresh covers the live summary only. It must not trigger an
    // OTA request, start a VPN or replace a user's open/edited document.
    private func refreshSummary() async {
        guard snapshotInputs == nil, scenePhase == .active, !refreshingSummary,
              LilaFeatureRegistry.searchKey(searchText).isEmpty else { return }
        refreshingSummary = true
        defer { refreshingSummary = false }
        refreshBattery()
        vpnRevision &+= 1
        let elapsed = await HomeSummaryRefresh.run(
            storage: {
                guard !Task.isCancelled, scenePhase == .active else { return }
                await refreshStorageIfNeeded(force: true)
            },
            pairing: {
                guard !Task.isCancelled, scenePhase == .active else { return }
                await refreshPairingStatus()
            },
            signing: {
                guard !Task.isCancelled, scenePhase == .active, !signing.busy else { return }
                // Recheck the installed signature against this overview, not
                // the previous pull. Do not queue an install or renewal.
                _ = await signing.readOverview()
                if !Task.isCancelled, scenePhase == .active { await certificate.recheckSignature() }
            })
        guard let elapsed, !Task.isCancelled, scenePhase == .active else { return }
        lastSummaryDuration = elapsed
    }

    private func refreshStorageIfNeeded(force: Bool = false) async {
        guard let ticket = capacity.begin(force: force) else { return }
        let reading = Task.detached(priority: force ? .userInitiated : .utility) { Self.readStorageValue() }
        let value = await withTaskCancellationHandler(operation: {
            await reading.value
        }, onCancel: {
            reading.cancel()
        })
        guard !Task.isCancelled else { return }
        capacity.finish(value, ticket: ticket)
    }

    private nonisolated static func readStorageValue() -> String? {
        guard !Task.isCancelled else { return nil }
        guard let free = DiskCapacity.read().availableBytes else { return nil }
        return ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
    }

    nonisolated static func marketingName(for identifier: String) -> String? {
        LilaDeviceIdentity.marketingName(for: identifier)
    }

    // MARK: Core entries (fixed categories)

    private enum CoreCardStyle { case compact, row, rowCard }

    /// Only the supporting text is shorter on Home. The title, icon and
    /// destination always come from the same registration as the directory.
    private func homeSubtitle(_ feature: LilaFeature) -> String {
        switch feature.id {
        case "dash.aiOnly":
            // Naming ruling (6.4.10): the feature is called
            // Apple 智能; 国行强开 moves to the subtitle.
            LilaCopy.localized("国行强开", "China-model unlock")
        case "page.esimWizard":
            LilaCopy.localized("把 eSIM 写进国行设备，跟着向导走",
                               "Write an eSIM into a China-model device, step by step")
        case "dash.unlock":
            LilaCopy.localized("资格与功能解锁链，一步步带你开",
                               "Eligibility and feature unlocks, guided step by step")
        case AuroraHomeCore.signingID:
            LilaCopy.localized("轻松签名，自动续签，到期提前提醒",
                               "Sign easily, renew automatically, get expiry reminders")
        case "page.appGlass":
            LilaCopy.localized("微信 / QQ / 淘宝 / 小红书 / 哔哩哔哩 / 微博 / X / 企业微信开关",
                               "Liquid Glass switches for WeChat, QQ, Taobao, Xiaohongshu, Bilibili, Weibo, X and WeCom")
        case "page.liquidGlassCustom":
            LilaCopy.localized("去亮边 / Dock / 灰底回退 / 强开老 App / 高光与边框",
                               "Rim highlights, Dock, gray fallback, force older apps, opacity")
        case "page.networkProbe":
            LilaCopy.localized("连接质量、出口特征与 DNS 对照",
                               "Link quality, egress signals and DNS comparison")
        case "extra.networkHub":
            LilaCopy.localized("订阅、节点、规则导入，一键连接",
                               "Subscriptions, nodes and rule import, one-tap connect")
        case "page.globalRefresh":
            LilaCopy.localized("透明画中画恢复最高 120Hz 自适应刷新",
                               "Transparent PiP restores up to 120 Hz adaptive refresh")
        case "page.wallpaperStudio":
            LilaCopy.localized("视频壁纸生成、壁纸制作与导入管理",
                               "Video wallpaper generation, wallpaper creation and imports")
        default: feature.summary
        }
    }

    /// Brand line above the fixed categories. Each category is a
    /// direct child of the home LazyVStack (flattened in `body`),
    /// so off-screen sections are not built until scrolled to —
    /// the old single VStack built every row up front.
    /// Version card: version, certificate expiry, VPN and
    /// update state, with the token + paid-certificate status
    /// integrated below the grid in the same card (2026-12-21
    /// group follow-up) — each read for real, placeholder when
    /// the read has not landed or is unavailable. Never invented.
    /// The token/certificate section taps through to 签名体检,
    /// which hosts token import.
    private var installationCard: some View {
        let version = snapshotInputs?.versionLabel ?? "\(LilaResources.marketingVersion ?? "—") (\(LilaResources.buildNumber ?? "—"))"
        return VStack(alignment: .leading, spacing: 12) {
            DisclosureGroup {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                         count: dashboard.stackMetrics ? 1 : 2),
                          alignment: .leading, spacing: LilaSpacing.medium) {
                    statusItem(LilaCopy.localized("安装包", "Package"), "shippingbox",
                               packageLabel ?? AL("Not Checked"))
                    statusItem(LilaCopy.localized("更新状态", "Updates"), "arrow.down.circle",
                               softwareUpdateDetail ?? LilaCopy.localized("未检查", "Not checked"))
                }
                .padding(.vertical, 8)
            } label: {
                let layout = dashboard.stackLinks
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Label(LilaCopy.localized("版本", "Version"), systemImage: "app.badge")
                        .font(.subheadline.weight(.semibold))
                    if !dashboard.stackLinks { Spacer(minLength: 0) }
                    Text(version).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
            Divider()
            LabeledContent(LilaCopy.localized("签名资料", "Signing material"), value: savedMaterialStatus)
                .font(.subheadline)
            HomeTokenCertStatusSection(placeholder: snapshotInputs != nil, model: certificate)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6).padding(.bottom, 16)
        .background { LilaHomePanel() }
        .accessibilityIdentifier("aurora-home-installation")
    }

    private var homeStatusCard: some View {
        let stacked = dashboard.stackLinks
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            if let hub = LilaFeatureRegistry.feature(id: "extra.networkHub") {
                AuroraFeatureLink(feature: hub, pressKind: .row) {
                    serviceLine(icon: "checkmark.shield.fill", color: NativeDesign.adaptive(light: 0x017B77, dark: 0x60E4CD),
                                title: NetworkHubTunnelView.providerIsEmbedded
                                    ? LilaCopy.localized("VPN 连接", "VPN")
                                    : LilaCopy.localized("节点与订阅", "Nodes"),
                                status: vpnStatusText ?? AL("Not Checked"))
                }
                .accessibilityIdentifier("aurora-home-core.extra.networkHub")
                if stacked {
                Divider().padding(.leading, textSize.isAccessibilitySize ? 0 : 45)
                } else {
                    Divider().frame(height: 34)
                }
            }
            NavigationLink { CloudBackupView() } label: {
                serviceLine(icon: "icloud.and.arrow.up.fill", color: NativeDesign.adaptive(light: 0x345AC4, dark: 0x8BADFF),
                            title: LilaCopy.localized("云备份", stacked ? "Cloud backup" : "Cloud"),
                            status: cloudUploadStatus)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aurora-home-cloud")
        }
        .padding(.horizontal, 13).padding(.vertical, 7)
        .background { LilaHomePanel(radius: 19) }
        .accessibilityElement(children: .contain)
        .task(id: vpnRevision) { await loadHomeStatus() }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            if snapshotInputs == nil && scenePhase == .active { vpnRevision &+= 1 }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { vpnRevision &+= 1 }
        }
    }

    private var cloudUploadStatus: String {
        guard snapshotInputs == nil, lastCloudUpload.isFinite, lastCloudUpload > 0,
              lastCloudUpload <= Date().timeIntervalSince1970 else {
            return LilaCopy.localized("备份与恢复", dashboard.stackLinks ? "Back up & restore" : "Backups")
        }
        let date = Date(timeIntervalSince1970: lastCloudUpload)
        return LilaCopy.localized("已备份 ", "Saved ") + date.formatted(
            date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }

    private func serviceLine(icon: String, color: Color, title: String, status: String) -> some View {
        HStack(spacing: 9) {
            if !textSize.isAccessibilitySize {
                Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.caption2.weight(.medium))
                .foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .foregroundStyle(LilaColors.ink)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func statusItem(_ label: String, _ symbol: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            Label(label, systemImage: symbol)
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LilaColors.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadHomeStatus() async {
        guard snapshotInputs == nil else {
            vpnStatusText = AL("Not Checked")
            return
        }
        guard scenePhase == .active else { return }
        if vpnStatusText != nil {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        }
        let status = await HubVPNStateReader.current()
        guard !Task.isCancelled, scenePhase == .active else { return }
        switch status {
        case .unsupported:
            vpnStatusText = LilaCopy.localized("此包不支持 VPN", "VPN unsupported in this package")
        case .notConfigured:
            vpnStatusText = LilaCopy.localized("轻点配置", "Tap to set up")
        case .disconnected: vpnStatusText = LilaCopy.localized("未连接", "Not connected")
        case .connecting: vpnStatusText = LilaCopy.localized("连接中", "Connecting")
        case .connected: vpnStatusText = LilaCopy.localized("已连接", "Connected")
        case .reasserting: vpnStatusText = LilaCopy.localized("恢复中", "Reconnecting")
        case .disconnecting: vpnStatusText = LilaCopy.localized("断开中", "Disconnecting")
        case .failed: vpnStatusText = LilaCopy.localized("连接失败", "Connection failed")
        case .unreadable: vpnStatusText = LilaCopy.localized("未读取到", "Unavailable")
        case .unknown: vpnStatusText = LilaCopy.localized("未知", "Unknown")
        }
    }

    /// Long-press any home row to pin it here （收藏置顶）; the
    /// context menu lives in AuroraFeatureLink.
    @ViewBuilder
    private func favoritesSection(_ favorites: [LilaFeature]) -> some View {
        if !favorites.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: LilaCopy.localized("收藏置顶", "Pinned Favorites"))
                LilaGlassCard {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(favorites.enumerated()), id: \.element.id) { index, feature in
                            AuroraFeatureLink(feature: feature, pressKind: .row) {
                                HStack(spacing: LilaSpacing.medium) {
                                    LilaFeatureGlyph(symbol: feature.systemImage)
                                    Text(feature.displayName)
                                        .font(.body)
                                        .foregroundStyle(LilaColors.ink)
                                    Spacer(minLength: 0)
                                    Image(systemName: "star.fill")
                                        .font(.caption)
                                        .foregroundStyle(LilaColors.warning)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            if index < favorites.count - 1 {
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                }
            }
        }
    }

    private func essentialTitle(_ entry: LilaFeature) -> String {
        switch entry.id {
        case "dash.aiOnly": return LilaCopy.localized("Apple 智能", "Apple Intelligence")
        case "page.esimWizard": return LilaCopy.localized("eSIM 写卡", "eSIM Writing")
        case "dash.unlock": return LilaCopy.localized("一键解锁", "One-Tap Unlock")
        case "extra.modelSpoof": return LilaCopy.localized("伪装机型", "Model Spoofing")
        case "extra.cloudBackup": return LilaCopy.localized("云备份", "Cloud Backup")
        case "extra.nodeSubscription": return LilaCopy.localized("节点订阅", "Node Subscriptions")
        case "extra.otaUpdateCenter": return LilaCopy.localized("软件更新", "Software Update")
        case "extra.networkHub": return LilaCopy.localized("VPN 连接", "VPN Connection")
        case "dash.esimRegion": return LilaCopy.localized("eSIM 地区", "eSIM & Region")
        case AuroraHomeCore.signingID: return LilaCopy.localized("应用签名", "App Signing")
        case "page.dvtLocation": return LilaCopy.localized("虚拟定位", "Location")
        case "page.networkProbe": return LilaCopy.localized("网络体检", "Network Test")
        case "page.beautify": return LilaCopy.localized("设备美化", "Customize")
        case "page.watchPairing": return LilaCopy.localized("手表设置", "Watch Settings")
        case "page.signingHealth": return LilaCopy.localized("签名体检", "Signing Check")
        case "page.backups": return LilaCopy.localized("本地备份", "Local Backup")
        default: return entry.displayName
        }
    }

    private func gemColor(_ id: String) -> Color {
        switch id {
        case "dash.aiOnly": return Color(red: 0.92, green: 0.46, blue: 0.15)
        case "dash.esimRegion": return Color(red: 0.32, green: 0.41, blue: 0.88)
        case "page.dvtLocation": return Color(red: 0.13, green: 0.51, blue: 0.94)
        case "page.networkProbe": return Color(red: 0.02, green: 0.62, blue: 0.61)
        case "page.beautify": return Color(red: 0.88, green: 0.25, blue: 0.47)
        case "page.watchPairing": return Color(red: 0.14, green: 0.57, blue: 0.78)
        case "page.signingHealth": return Color(red: 0.15, green: 0.62, blue: 0.39)
        case "page.backups": return Color(red: 0.38, green: 0.40, blue: 0.83)
        default: return Color(red: 0.48, green: 0.30, blue: 0.93)
        }
    }

    // MARK: Home bands — direction A structure, direction-one
    // visuals (single ink line icons, no per-item tint or
    // backplate, no live blur in the content layer; the glass
    // feel is the pre-composited card surface plus the static
    // shadow grade from the performance pass). Purple is
    // reserved for the hero and primary buttons; Apple
    // Intelligence keeps the one gradient accent in the set.

    /// The refined line symbol per band entry: outline
    /// variants, one visual weight, chosen for the closest
    /// semantic fit (eSIM gets the card outline with its
    /// contact notch, unlock the open-shackle arc, AI the
    /// sparkles cluster).
    private func bandSymbol(_ entry: LilaFeature) -> String {
        switch entry.id {
        case "page.esimWizard": return "simcard"
        case "dash.aiOnly": return "sparkles"
        case "dash.unlock": return "lock.open"
        case "extra.modelSpoof": return "person.badge.key"
        case "extra.networkHub": return "network"
        case AuroraHomeCore.signingID: return "signature"
        case "page.dvtLocation": return "mappin.and.ellipse"
        case "page.signingHealth": return "checkmark.shield"
        case "page.networkProbe": return "waveform.path.ecg"
        case "page.beautify": return "paintbrush.pointed"
        case "extra.cloudBackup": return "icloud.and.arrow.up"
        case "page.backups": return "clock.arrow.circlepath"
        case "extra.otaUpdateCenter": return "arrow.triangle.2.circlepath"
        case "extra.nodeSubscription": return "list.bullet.rectangle"
        default: return entry.systemImage
        }
    }

    private static let appleIntelligenceGradient = LinearGradient(
        colors: [Color(red: 0.60, green: 0.36, blue: 0.96),
                 Color(red: 0.94, green: 0.40, blue: 0.63),
                 Color(red: 0.98, green: 0.63, blue: 0.30)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    private func bandGlyph(_ entry: LilaFeature, pointSize: CGFloat) -> some View {
        let symbol = bandSymbol(entry)
        return Group {
            if entry.id == "dash.aiOnly" {
                Image(systemName: symbol)
                    .font(.system(size: pointSize, weight: .regular))
                    .foregroundStyle(Self.appleIntelligenceGradient)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: pointSize, weight: .regular))
                    .foregroundStyle(LilaColors.ink)
            }
        }
        .accessibilityHidden(true)
    }

    /// Band one: the core three as large cards.
    private func coreBand(_ section: AuroraHomeCore.Section) -> some View {
        let entries = LilaFeatureRegistry.features(ids: section.entryIDs)
        return VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: section.title)
            VStack(spacing: LilaSpacing.medium) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    AuroraFeatureLink(feature: entry, pressKind: .card) {
                        LilaGlassCard {
                            HStack(spacing: LilaSpacing.large) {
                                bandGlyph(entry, pointSize: 26)
                                    .frame(width: 38, alignment: .center)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(essentialTitle(entry))
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(LilaColors.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(homeSubtitle(entry))
                                        .font(.footnote)
                                        .foregroundStyle(LilaColors.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: LilaSpacing.small)
                                FeatureSupportBadgeView(featureID: entry.id)
                                Image(systemName: "chevron.forward")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(NativeDesign.ink3)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 74)
                            .contentShape(Rectangle())
                        }
                    }
                    .accessibilityIdentifier("aurora-home-coreband.\(entry.id)")
                }
            }
        }
        .lilaScrollingCards()
    }

    /// Band two: the supplement band as one glass panel of
    /// monochrome rows, in the user's saved order.
    private func commonBand(_ section: AuroraHomeCore.Section) -> some View {
        let ids = AuroraHomeCore.orderedEssentials(snapshotInputs == nil ? essentialsOrder : "")
        let entries = LilaFeatureRegistry.features(ids: ids)
        return VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            HStack(spacing: 5) {
                Text(section.title)
                    .font(.headline)
                    .foregroundStyle(LilaColors.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("aurora-home-section.\(section.id)")
                Button { editingEssentials = true } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("aurora-essentials-sort")
                .accessibilityLabel(LilaCopy.localized("常用工具排序", "Reorder essentials"))
                Group {
                    if let selectCategory {
                        Button { selectCategory(.tools) } label: { allToolsLabel }
                    } else {
                        NavigationLink { AuroraToolsView() } label: { allToolsLabel }
                    }
                }
                .accessibilityIdentifier("aurora-home-all-tools")
                .accessibilityLabel(LilaCopy.localized("全部工具", "All Tools"))
            }
            .tint(LilaColors.selectedInk)
            LilaGlassCard {
                LazyVStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().padding(.leading, 52) }
                        AuroraFeatureLink(feature: entry, pressKind: .row) {
                            HStack(spacing: LilaSpacing.medium) {
                                bandGlyph(entry, pointSize: 19)
                                    .frame(width: 28, alignment: .center)
                                Text(essentialTitle(entry))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(LilaColors.ink)
                                    .lineLimit(2)
                                Spacer(minLength: LilaSpacing.small)
                                FeatureSupportBadgeView(featureID: entry.id)
                                Image(systemName: "chevron.forward")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(NativeDesign.ink3)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("aurora-home-commonband.\(entry.id)")
                    }
                    // Node subscriptions close the band as a
                    // labelled shortcut row: in the registry
                    // extra.nodeSubscription is an alias of the
                    // network hub (the hub hosts the
                    // subscription managers), so it cannot be
                    // a second feature row — features(ids:)
                    // canonicalises it away. The row opens the
                    // same hub, titled for what the user came
                    // for.
                    if let hub = LilaFeatureRegistry.feature(id: "extra.networkHub") {
                        Divider().padding(.leading, 52)
                        AuroraFeatureLink(feature: hub, pressKind: .row) {
                            HStack(spacing: LilaSpacing.medium) {
                                Image(systemName: "list.bullet.rectangle")
                                    .font(.system(size: 19, weight: .regular))
                                    .foregroundStyle(LilaColors.ink)
                                    .frame(width: 28, alignment: .center)
                                    .accessibilityHidden(true)
                                Text(LilaCopy.localized("节点订阅", "Node Subscriptions"))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(LilaColors.ink)
                                    .lineLimit(2)
                                Spacer(minLength: LilaSpacing.small)
                                Image(systemName: "chevron.forward")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(NativeDesign.ink3)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("aurora-home-commonband.extra.nodeSubscription")
                    }
                }
                .padding(LilaSpacing.small)
            }
        }
        .lilaScrollingCards()
    }

    private func coreCategory(_ section: AuroraHomeCore.Section, entranceIndex: Int) -> some View {
        let ids = section.id == "common"
            ? AuroraHomeCore.orderedEssentials(snapshotInputs == nil ? essentialsOrder : "")
            : section.entryIDs
        let entries = LilaFeatureRegistry.features(ids: ids)
        // Wide layouts show each row as its own card and those
        // stagger individually (coreRows); only the single
        // glass list panel rises as one block.
        let isCardGrid = horizontalSizeClass == .regular && !textSize.isAccessibilitySize
        let common = section.id == "common"
        return VStack(alignment: .leading, spacing: common ? 4 : LilaSpacing.medium) {
            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                HStack(spacing: 5) {
                    Text(section.title)
                        .font(common ? .headline : LilaTypography.sectionTitle)
                        .foregroundStyle(common ? LilaColors.ink : NativeDesign.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("aurora-home-section.\(section.id)")
                    if common {
                        Button { editingEssentials = true } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("aurora-essentials-sort")
                        .accessibilityLabel(LilaCopy.localized("常用工具排序", "Reorder essentials"))
                        Group {
                            if let selectCategory {
                                Button { selectCategory(.tools) } label: { allToolsLabel }
                            } else {
                                NavigationLink { AuroraToolsView() } label: { allToolsLabel }
                            }
                        }
                        .accessibilityIdentifier("aurora-home-all-tools")
                        .accessibilityLabel(LilaCopy.localized("全部工具", "All Tools"))
                    }
                }
                .tint(LilaColors.selectedInk)
                if let note = section.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .lilaEntrance(index: entranceIndex, key: "home.section.\(section.id)",
                          enabled: entranceEnabled && isCardGrid)
            if common && dashboard.columns > 1 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
                                         count: dashboard.columns), spacing: 16) {
                    ForEach(entries) { entry in coreCard(entry, style: .compact) }
                }
                .padding(.vertical, 17)
                .padding(.horizontal, 10)
                .background { LilaHomePanel() }
            } else {
                coreRows(entries, entranceIndex: entranceIndex)
            }
        }
        .lilaEntrance(index: entranceIndex, key: "home.category.\(section.id)",
                      enabled: entranceEnabled && !isCardGrid)
    }

    private var allToolsLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: "square.grid.2x2")
            if textSize < .xxxLarge {
                Text(LilaCopy.localized("全部工具", "All Tools"))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(LilaColors.brand.opacity(0.13), in: Capsule())
        .frame(minWidth: 44, minHeight: LilaSpacing.minTapTarget)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func coreRows(_ entries: [LilaFeature], entranceIndex: Int) -> some View {
        if horizontalSizeClass == .regular && !textSize.isAccessibilitySize {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.medium, alignment: .top),
                                     count: LilaLayout.rowColumns(horizontalSizeClass,
                                                                  accessibility: textSize.isAccessibilitySize)),
                      spacing: LilaSpacing.medium) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    coreCard(entry, style: .rowCard)
                        .lilaEntrance(index: entranceIndex + index, key: "home.coreCard.\(entry.id)",
                                      enabled: entranceEnabled)
                }
            }
        } else {
            LilaGlassCard {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        coreCard(entry, style: .row)
                        if index < entries.count - 1 {
                            Divider().padding(.leading, 44)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func coreCard(_ entry: LilaFeature, style: CoreCardStyle) -> some View {
        AuroraFeatureLink(feature: entry, pressKind: style == .row ? .row : .card) {
            coreCardContent(entry, style: style)
        }
        .accessibilityIdentifier("aurora-home-core.\(entry.id)")
    }

    @ViewBuilder
    private func coreCardContent(_ entry: LilaFeature, style: CoreCardStyle) -> some View {
        switch style {
        case .compact:
            VStack(spacing: 7) {
                LilaToolGem(symbol: entry.systemImage, tint: gemColor(entry.id))
                Text(essentialTitle(entry))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(LilaColors.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .top)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(homeSubtitle(entry))
        case .row, .rowCard:
            let row = HStack(spacing: LilaSpacing.medium) {
                LilaFeatureGlyph(symbol: entry.systemImage, size: 32)
                // Icon + name only: the one-line feature summary
                // is not rendered on the row; VoiceOver still
                // receives it through the compact card's hint.
                Text(entry.displayName)
                    .font(LilaTypography.body.weight(.medium))
                    .foregroundStyle(LilaColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                FeatureSupportBadgeView(featureID: entry.id)
                coreChevron
            }
            .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
            .padding(.vertical, LilaSpacing.small)
            .contentShape(Rectangle())
            if style == .rowCard {
                LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) {
                    row
                }
            } else {
                row
            }
        }
    }

    private var coreChevron: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.medium))
            .foregroundStyle(LilaColors.muted)
            .accessibilityHidden(true)
    }

    // MARK: Quick actions

    private func quickActionsSection(_ quickActionFeatures: [LilaFeature]) -> some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            HStack(spacing: LilaSpacing.small) {
                LilaSectionHeader(title: AL("Quick Actions"))
                NavigationLink {
                    AuroraHomeCustomization()
                } label: {
                    Label(LilaCopy.localized("编辑", "Edit"), systemImage: "pencil")
                        .font(.subheadline)
                        .frame(minWidth: 44, minHeight: 44)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(LilaRowPressStyle())
                .accessibilityIdentifier("aurora-home-edit")
            }
            .lilaEntrance(index: 5, key: "home.quickActions", enabled: entranceEnabled)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.medium),
                                     count: LilaLayout.gridColumns(horizontalSizeClass, accessibility: textSize.isAccessibilitySize)),
                      spacing: LilaSpacing.medium) {
                ForEach(Array(quickActionFeatures.enumerated()), id: \.element.id) { index, feature in
                    AuroraFeatureLink(feature: feature) {
                        LilaFeatureCard(feature: feature, compact: true)
                    }
                    .accessibilityIdentifier("aurora-quick-action.\(feature.id)")
                    .lilaEntrance(index: index + 6, key: "home.quick.\(feature.id)",
                                  enabled: entranceEnabled)
                }
            }
        }
    }

    // MARK: Recent modifications

    @ViewBuilder
    private var recentModificationsSection: some View {
        if snapshotInputs == nil {
            let records = model.sourceIsDevice ? RestoreIntelligence.recentOperations(diagnostics?.records ?? []) : []
            let known = Set(records.map(\.key))
            let rows = model.modifiedValuesReport.rows.filter { !known.contains($0.key) }
            if !records.isEmpty {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    LilaSectionHeader(title: AL("Recent Modifications"))
                    ForEach(records.prefix(2), id: \.id) { entry in
                        NavigationLink(value: AuroraCatalogRoute(featureID: "page.restoreIntelligence")) {
                            LilaGlassCard {
                                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                                    Text(ModifiedValues.title(forKey: entry.key)).font(.headline)
                                    Text(entry.original.displayText + " → " + entry.new.displayText)
                                        .lineLimit(2).privacySensitive()
                                    Text(entry.date, format: .dateTime.month().day().hour().minute())
                                    Text(entry.verified ? AL("Verified Change") : AL("Pending Verification"))
                                }
                                .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(LilaCardPressStyle())
                        .lilaEntrance(index: 8, key: "home.recentMod.\(entry.id)",
                                      enabled: entranceEnabled)
                    }
                }
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    LilaSectionHeader(title: AL("Current Changes"))
                    LilaGlassCard {
                        VStack(alignment: .leading, spacing: LilaSpacing.small) {
                            ForEach(rows.prefix(3), id: \.key) { row in
                                HStack {
                                    Text(row.title)
                                        .font(LilaTypography.body)
                                    Spacer()
                                    Text(row.currentText)
                                        .font(LilaTypography.body.weight(.medium))
                                        .foregroundStyle(LilaColors.muted)
                                        .multilineTextAlignment(.trailing)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if let feature = LilaFeatureRegistry.feature(id: "page.modifiedValues") {
                        AuroraFeatureLink(feature: feature, pressKind: .row) {
                            Label(AL("View All Modified Values"), systemImage: "list.bullet")
                                .font(LilaTypography.body)
                                .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget,
                                       alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                }
            }
        }
    }

    // MARK: Smart status

    /// "What makes LilaShift" — the standing characteristics
    /// panel on Home (2027-01-01 layout ruling). Pure showcase:
    /// no navigation, no live state, pre-composited panel surface
    /// so it costs nothing while scrolling.
    private var highlightsSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: LilaCopy.localized("紫序的特点", "Why LilaShift"))
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                highlightRow("sparkles",
                             LilaCopy.localized("免费开源", "Free & open source"),
                             LilaCopy.localized("全部功能免费开放，不设付费墙。", "Every feature is free. No paywalls."))
                highlightRow("signature",
                             LilaCopy.localized("证书签名无需令牌", "Certificate signing, no token"),
                             LilaCopy.localized("装上即带全功能权限，不用另配令牌助手。", "Full permissions on install. No token helper needed."))
                highlightRow("iphone",
                             LilaCopy.localized("支持 iOS 26.0 – 27.4 Beta", "iOS 26.0 – 27.4 Beta"),
                             LilaCopy.localized("按运行时实测适配，不按小版本封堵。", "Adapted by live measurement, not version gates."))
                highlightRow("arrow.triangle.branch",
                             LilaCopy.localized("内置分流规则", "Built-in routing rules"),
                             LilaCopy.localized("开箱即用：国内直连，海外走所选节点。", "Works out of the box: domestic direct, the rest via your node."))
                highlightRow("lock.shield",
                             LilaCopy.localized("备份加密与设备密钥", "Encrypted backup, device key"),
                             LilaCopy.localized("云备份在本机加密，恢复与下载都要验本机密钥。", "Cloud backups are encrypted on-device; restore proves the device key."))
                highlightRow("wand.and.stars",
                             LilaCopy.localized("玻璃美化与系统增强", "Glass beautify & system tuning"),
                             LilaCopy.localized("应用玻璃、状态栏、字体与桌面个性化一站完成。", "App glass, status bar, fonts and home-screen styling in one place."))
            }
            .padding(LilaSpacing.large)
            .nativeGlassPanel(cornerRadius: 22)
        }
        .accessibilityIdentifier("aurora-home-highlights")
    }

    private func highlightRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.medium) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(LilaColors.brand)
                .frame(width: 26, alignment: .center)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(LilaColors.ink)
                Text(detail).font(.footnote).foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var smartStatusSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: LilaCopy.localized("当前状态", "Status"))
                statusRow(.network, label: LilaCopy.localized("网络路径", "Network path"),
                          status: snapshotInputs?.networkStatus ?? networkStatus,
                          detail: snapshotInputs?.network ?? networkProbe.statusText)
                // Software update lives in the version card and
                // 配置备份 in 常用； repeating them here read as
                // duplicate entries on device.
                statusRow(.pairing, label: AL("Pairing Status"),
                          status: snapshotInputs != nil ? .notChecked : pairingStatus,
                          detail: snapshotInputs?.pairing ?? pairingDetail)
            }
        }
    }

    private var networkStatus: LilaFeatureStatus {
        guard let status = networkProbe.pathStatus else { return .notChecked }
        switch status {
        case .satisfied: return .available
        case .requiresConnection: return .notEnabled
        case .unsatisfied: return .failed
        @unknown default: return .notChecked
        }
    }

    /// Subdivided update state for both status cards: checking,
    /// available (forced or not, with version), up to date,
    /// ignored, rollout, withdrawn, variant mismatch,
    /// incompatible, check failed, auto-check off, not checked.
    private var softwareUpdateDetail: String? {
        guard snapshotInputs == nil else { return nil }
        if updateCenter.isChecking {
            return LilaCopy.localized("正在检查", "Checking")
        }
        switch updateCenter.updateStatus {
        case .updateAvailable(let forced):
            let version = updateCenter.latestManifest.map { " \($0.version) (\($0.buildNumber))" } ?? ""
            return forced
                ? LilaCopy.localized("必须更新\(version)", "Update required\(version)")
                : LilaCopy.localized("有可用更新\(version)", "Update available\(version)")
        case .upToDate:
            return LilaCopy.localized("暂无更新", "No update available")
        case .ignored:
            return LilaCopy.localized("已忽略此版本", "Version ignored")
        case .rolloutExcluded:
            return LilaCopy.localized("暂未推送", "Not offered yet")
        case .revokedWarning:
            return LilaCopy.localized("版本已撤回", "Version withdrawn")
        case .variantMismatch:
            return LilaCopy.localized("更新包型不匹配", "Update package type mismatch")
        case .incompatibleDevice:
            return LilaCopy.localized("系统版本不满足更新要求", "System version does not meet the update requirement")
        case nil:
            if updateCenter.lastError != nil {
                return LilaCopy.localized("检查失败，点开重试", "Check failed; open to retry")
            }
            if !updateCenter.store.autoCheckEnabled {
                return LilaCopy.localized("自动检查已关闭", "Auto-check is off")
            }
            return LilaCopy.localized("未检查", "Not checked")
        }
    }

    private var softwareUpdateStatus: LilaFeatureStatus {
        guard snapshotInputs == nil, !updateCenter.isChecking else { return .notChecked }
        switch updateCenter.updateStatus {
        case .upToDate: return .available
        case .updateAvailable: return .updateAvailable
        case .revokedWarning: return .failed
        case .incompatibleDevice: return .incompatible
        case .ignored, .rolloutExcluded, .variantMismatch: return .notEnabled
        case nil: return updateCenter.lastError == nil ? .notChecked : .failed
        }
    }

    private var backupDetail: String? {
        guard snapshotInputs == nil else { return nil }
        if diagnostics?.isComputing == true { return LilaCopy.localized("正在校验", "Verifying") }
        if backupStatus == .available { return LilaCopy.localized("校验通过", "Verified") }
        if model.backups.isEmpty { return LilaCopy.localized("尚未确认", "Unconfirmed") }
        return nil
    }

    private var backupStatus: LilaFeatureStatus {
        guard snapshotInputs == nil else { return .notChecked }
        guard !model.backups.isEmpty else { return .notChecked }
        guard let diagnostics, !diagnostics.isComputing else { return .notChecked }
        let checks = diagnostics.backupVerifications
        guard checks.map(\.record) == model.backups else { return .notChecked }
        if checks.contains(where: { $0.status == .notFound || $0.layoutMatchesCurrent == false }) { return .failed }
        if checks.contains(where: { if case .failed = $0.status { return true }; return false }) { return .failed }
        return checks.allSatisfy { $0.status == .verified } ? .available : .notChecked
    }

    private var pairingDetail: String? {
        switch pairingStatus {
        case .needsVerification: return LilaCopy.localized("已有文件，连接未验证", "File saved, connection unverified")
        case .failed: return AL("Read Failed")
        default: return nil
        }
    }

    private func refreshPairingStatus() async {
        pairingRevision &+= 1
        let ticket = pairingRevision
        // Keychain queries can block. Nothing beyond availability leaves the worker.
        let present = await Task.detached(priority: .utility) {
            try? DVTPairingStore().hasPairingFile()
        }.value
        guard !Task.isCancelled, ticket == pairingRevision else { return }
        guard let present else {
            pairingStatus = .failed
            return
        }
        pairingStatus = present ? .needsVerification : .needsPairing
    }

    private func probeSmartStatus() async {
        guard snapshotInputs == nil, !Task.isCancelled else { return }
        await refreshPairingStatus()
        guard updateCenter.store.autoCheckEnabled, !Task.isCancelled else { return }
        await updateCenter.checkForUpdates()
    }

    @ViewBuilder
    private func statusRow(_ route: AuroraStatusRoute, label: String, status: LilaFeatureStatus, detail: String?) -> some View {
        if let feature = LilaFeatureRegistry.feature(id: route.rawValue) {
            AuroraFeatureLink(feature: feature, pressKind: .row) {
                let stacked = textSize.isAccessibilitySize || textSize >= .xxxLarge
                let layout = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.xSmall))
                    : AnyLayout(HStackLayout(spacing: LilaSpacing.small))
                layout {
                    Label(label, systemImage: feature.systemImage)
                        .font(.body)
                        .foregroundStyle(LilaColors.ink)
                    if !stacked { Spacer(minLength: 0) }
                    HStack(spacing: LilaSpacing.xSmall) {
                        Text(detail ?? status.title)
                            .font(.subheadline)
                            .foregroundStyle(status == .failed ? LilaColors.error : LilaColors.muted)
                            .multilineTextAlignment(stacked ? .leading : .trailing)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.forward")
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("aurora-check.\(route.rawValue)")
        }
    }

    // MARK: Recent & search

    @ViewBuilder
    private func recentSection(_ recentFeatures: [LilaFeature]) -> some View {
        if !recentFeatures.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Recent"))
                ScrollView(.horizontal) {
                    LazyHStack(spacing: LilaSpacing.medium) {
                        ForEach(Array(recentFeatures.enumerated()), id: \.element.id) { index, feature in
                            AuroraFeatureLink(feature: feature) {
                                LilaFeatureCard(feature: feature, compact: true)
                                    .frame(width: textSize.isAccessibilitySize ? 264 : (horizontalSizeClass == .regular ? 220 : 174))
                            }
                            .lilaEntrance(index: index, key: "home.recent.\(feature.id)",
                                          enabled: entranceEnabled)
                        }
                    }.scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private var searchResultsSection: some View {
        LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: AL("Search Results"))
            if appliedSearch != searchRequest {
                ProgressView().accessibilityLabel(AL("Search Features"))
            } else if searchMatches.isEmpty {
                LilaEmptyState(title: AL("No Results"),
                               message: AL("No feature matches your search."),
                               systemImage: "magnifyingglass")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.medium, alignment: .top),
                                         count: LilaLayout.rowColumns(horizontalSizeClass, accessibility: textSize.isAccessibilitySize)),
                          spacing: LilaSpacing.medium) {
                    ForEach(Array(searchMatches.enumerated()), id: \.element.id) { index, feature in
                        AuroraFeatureLink(feature: feature) {
                            LilaFeatureCard(feature: feature)
                        }
                        .accessibilityIdentifier("aurora-home-search.\(feature.id)")
                        .lilaEntrance(index: index, key: "home.search.\(feature.id)",
                                      enabled: entranceEnabled)
                    }
                }
            }
        }
    }
}

/// Same evidence on the installed-signature sheet and in Signing Health.
/// This view never performs file I/O or inspects imported certificates.
struct InstalledGroupReadings: View {
    let grants: HomeInstalledGrants

    static var note: String {
        LilaCopy.localized(
            "仅计入主程序和对应扩展共同声明、主程序本次可访问的容器。同一共享组只计一次。扩展仍需自行确认访问，数量不代表已同步或 VPN 已连接。健康数据授权单独核对。",
            "Counts include only groups shared with an extension and reachable by the app. Each group counts once in the total. Extensions must check access separately. This does not prove sync, VPN connectivity or health consent.")
    }

    var body: some View {
        LabeledContent(LilaCopy.localized("已确认可达（去重）", "Distinct confirmed groups"),
                       value: grants.distinctContainerCount.map { String($0) } ?? AL("Not Checked"))
            .accessibilityIdentifier("installed-groups-total")
        LabeledContent(LilaCopy.localized("分享扩展共享组", "Share extension group"),
                       value: grants.routeLabel(grants.shareLink, count: grants.shareContainerCount))
            .accessibilityIdentifier("installed-groups-share")
        if grants.tunnelLink != .notBundled {
            LabeledContent(LilaCopy.localized("隧道共享组", "Tunnel group"),
                           value: grants.routeLabel(grants.tunnelLink, count: grants.tunnelContainerCount))
                .accessibilityIdentifier("installed-groups-tunnel")
        }
        if grants.widgetLink != .notBundled {
            LabeledContent(LilaCopy.localized("小组件共享组", "Widget group"),
                           value: grants.routeLabel(grants.widgetLink, count: grants.widgetContainerCount))
                .accessibilityIdentifier("installed-groups-widget")
        }
    }
}
