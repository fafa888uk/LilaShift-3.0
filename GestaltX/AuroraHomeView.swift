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

/// Home is a curated subset of the directory. The first eight shortcuts
/// keep their established order; the remaining sections are grouped by
/// user scenario (58000062 regrouping: signing, device, network,
/// beautify and cleanup lead; high-frequency features sit at the front
/// of each group, and the eSIM wizard, splash-ad lock and cache cleaner
/// join their scenario group near the front). Sections stay mutually
/// disjoint — a feature pinned in Common is not repeated below it.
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

    static var sections: [Section] {
        [
            // Eight most important features (58000049
            // user-confirmed order) — 国行 AI, eSIM, signing,
            // backups, network check, beautify, global refresh
            // and app glass, right below the pinned device and
            // version/token status cards. The 2026-12-26
            // full-integration ordering (checklist section 10)
            // appends three more first-screen staples after
            // them, original eight untouched: standalone 5G,
            // cache cleanup / storage analysis and custom
            // resolution. 60000024 appends one more at the end:
            // Stage Manager / multi-window, which users could
            // not find on the preset pages.
            Section(id: "common",
                    title: LilaCopy.localized("常用", "Common"),
                    entryIDs: ["dash.aiOnly", "dash.esimRegion",
                               signingID, "page.backups",
                               "page.networkProbe", "page.beautify",
                               "page.globalRefresh", "page.appGlass",
                               "page.carrier5G", "page.funCacheClean",
                               "page.customResolution", "page.stageManager"]),
            Section(id: "signing",
                    title: LilaCopy.localized("签名与安装", "Signing & Install"),
                    entryIDs: ["page.appSourceStore", "page.signingHealth",
                               "page.pluginInject", "page.ipaAudit",
                               "page.sideloadUpdates"]),
            Section(id: "device",
                    title: LilaCopy.localized("设备增强", "Device Boost"),
                    entryIDs: ["page.esimWizard", "page.dvtLocation",
                               "page.healthCenter", "page.batteryPower"]),
            Section(id: "network",
                    title: LilaCopy.localized("网络与定位", "Network & Location"),
                    entryIDs: ["extra.networkHub", "page.networkCheck",
                               "page.egressProbe"]),
            Section(id: "beauty",
                    title: LilaCopy.localized("美化", "Beautify"),
                    entryIDs: ["page.facetIconTheme", "page.facetWalletCard",
                               "page.wallpaperStudio", "page.wallpaperCatalog",
                               "page.liquidGlassCustom", "page.facetStatusBar",
                               "page.facetBadges", "page.passcodeTheme",
                               "page.dialerTheme", "page.homePreset",
                               "page.iconThemeRepo", "page.funHomeLayout",
                               "page.funFontInstaller", "page.launchArtwork",
                               "page.carPlayWallpaper"]),
            Section(id: "files",
                    title: LilaCopy.localized("清理与工具", "Cleanup & Tools"),
                    entryIDs: ["page.adLock",
                               "page.fileBrowser", "page.funContainers",
                               "page.funDuplicates", "page.funDataMigration",
                               "page.funWiFiShare"]),
            Section(id: "system",
                    title: LilaCopy.localized("系统与适配", "System & Adaptation"),
                    entryIDs: ["page.systemAdjust", "page.duoAdaptation", "page.systemTweaks",
                               "page.funSpringBoard", "page.facetRespring"]),
            Section(id: "automation",
                    title: LilaCopy.localized("自动化与 Siri", "Automation & Siri"),
                    entryIDs: ["page.autoRestore", "page.shortcutsActions", "page.siriLLM"]),
            Section(id: "enhance",
                    title: LilaCopy.localized("应用与声音", "Apps & Sound"),
                    entryIDs: ["page.wechatLab", "page.funCallTone", "page.funRingtone"]),
            Section(id: "experimental",
                    title: LilaCopy.localized("实验功能", "Experimental"),
                    entryIDs: ["page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze"]),
        ]
    }

    static var orderedIDs: [String] {
        sections.flatMap(\.entryIDs)
    }

    static let featureIDs = Set(orderedIDs)
    static let commonIDs: Set<String> =
        Set(sections.first?.entryIDs ?? [])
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
        return sections.dropFirst().compactMap { section in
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
            remaining = AuroraHomeCore.remainingSections(pinned: pinned)
        }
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
    @State private var certExpiryText: String?
    @State private var vpnStatusText: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
    @State private var layoutCache = AuroraHomeCore.LayoutCache()
    @StateObject private var searchDebouncer = SearchDebouncer()
    @State private var appliedSearch = ""
    @State private var searchMatches: [LilaFeature] = []
    @State private var storageValue: String?
    @State private var storageReadAt: ContinuousClock.Instant?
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
                    // The device card is a plain navigation link;
                    // tutorials live only on the website, reached
                    // from 我的 → 使用教程 (item 8 removal).
                    NavigationLink(value: AuroraCatalogRoute(featureID: "page.deviceDiagnostics")) {
                        deviceOverviewCard
                    }
                    .buttonStyle(LilaCardPressStyle())
                    .accessibilityIdentifier("aurora-device-overview")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lilaEntrance(index: 0, key: "home.deviceOverview", enabled: entranceEnabled)
                    .lilaScrollFade()
                    readRecovery
                    // Version card. Token + certificate state is
                    // integrated inside it (2026-12-21 group
                    // follow-up: 加到主页版本卡片里，不另起一块),
                    // not a separate card. Device + version/token
                    // cards are pinned to the very top of Home
                    // (2026-12-22 user request: 需要置顶).
                    homeStatusCard
                        .lilaEntrance(index: 1, key: "home.statusCard",
                                      enabled: entranceEnabled)
                        .lilaScrollFade()
                    // Brand slogan back at the top of the first
                    // screen (60000009, audit M3): in the accepted
                    // 58000050 layout it was the first row under
                    // the device card; the 65-line reorganisation
                    // had pushed it below the smart-status section,
                    // off the first screen entirely. The status
                    // card above it stays — the user explicitly
                    // ordered it pinned to the top on 2026-12-21/22,
                    // after the baseline was accepted (audit M4,
                    // adjudicated: keep).
                    coreSlogan
                    if let common = AuroraHomeCore.sections.first {
                        coreCategory(common, entranceIndex: 2)
                    }
                    if !layout.quick.isEmpty { quickActionsSection(layout.quick) }
                    favoritesSection(layout.favorites)
                    smartStatusSection
                        .lilaEntrance(index: 7, key: "home.smartStatus", enabled: entranceEnabled)
                    recentSection(layout.recent)
                    ForEach(Array(layout.remaining.enumerated()), id: \.element.id) { index, section in
                        coreCategory(section, entranceIndex: index + 3)
                    }
                    recentModificationsSection
                } else {
                    searchResultsSection
                }
            }
            .padding(.horizontal, NativeDesign.pageMarginHero)
            .padding(.top, NativeDesign.panelGap)
            // The floating search capsule overlays the bottom of
            // the scroll view (58000065 #27 render: it covered the
            // last cards' text), so the content carries capsule
            // clearance on top of the usual panel gap.
            .padding(.bottom, NativeDesign.panelGap + NativeDesign.searchCapsuleClearance)
            .lilaContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in
            // Refresh-rate hint only while actually scrolling.
            if phase == .idle { RefreshRateHint.shared.release() }
            else { RefreshRateHint.shared.activate() }
        }
        .background(NativeBackdrop())
        .navigationTitle(AL("Home"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { brandHeader }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: AuroraCatalogRoute(featureID: "page.appearance")) {
                    Image(systemName: "gearshape")
                        .frame(minWidth: LilaSpacing.minTapTarget, minHeight: LilaSpacing.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LilaCardPressStyle(scale: 0.9))
                .accessibilityLabel(AL("Settings"))
            }
        }
        .searchable(text: $searchText, prompt: AL("Search Features"))
        .onChange(of: searchText) { _, value in
            searchDebouncer.submit(LilaFeatureRegistry.searchKey(value))
        }
        .onReceive(searchDebouncer.$debounced) { query in
            searchMatches = query.isEmpty ? [] : LilaToolDirectory.search(query, order: toolOrder)
            appliedSearch = query
        }
        .onChange(of: toolOrder) { _, updated in
            if !appliedSearch.isEmpty {
                searchMatches = LilaToolDirectory.search(appliedSearch, order: updated)
            }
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
            networkProbe.stop()
            if ownsBatteryMonitoring {
                UIDevice.current.isBatteryMonitoringEnabled = false
                ownsBatteryMonitoring = false
            }
        }
    }

    // MARK: Brand header

    private var brandHeader: some View {
        HStack(spacing: LilaSpacing.small) {
            BrandMark(size: 30)
            Text(verbatim: GestaltBrand.productTitle)
                .font(.headline)
                .foregroundStyle(LilaColors.ink)
        }
        .accessibilityElement(children: .combine)
    }

    /// The one next action the read-failure banner offers, keyed
    /// by the recorded failure category (guidance batch,
    /// 2026-12-29): signing-side blockers go to the signing
    /// health page, transient channel states retry in place, and
    /// the cooldown retries only once its deadline passes.
    private enum ReadRecoveryAction {
        case retry
        case signingHealth
        case cooldownRetry
    }

    private var readRecoveryAction: ReadRecoveryAction {
        switch model.deviceAccessFailureCategory {
        case .parentGrant, .bundleMismatch, .noGroup:
            return .signingHealth
        case .coolingDown:
            return .cooldownRetry
        default:
            return .retry
        }
    }

    private var readRecoveryNextStep: String {
        switch model.deviceAccessFailureCategory {
        case .parentGrant:
            return LilaCopy.localized("下一步：到签名体检看缺哪一项，处理好签名再回来读。",
                                      "Next step: open Signing Health to see what the signature is missing, fix the signing, then read again.")
        case .bundleMismatch:
            return LilaCopy.localized("下一步：到官网直装页重装对包名的正规包，装好后读取自动恢复；成因在签名体检里有说明。",
                                      "Next step: reinstall the matching package from the official install page; reading recovers once the bundle IDs match. Signing Health explains the cause.")
        case .noGroup:
            return LilaCopy.localized("下一步：到签名体检确认证书带应用组能力，重新签名后再读。",
                                      "Next step: check in Signing Health that the certificate carries an App Group, then sign again and read.")
        case .raceFailed:
            return LilaCopy.localized("下一步：直接重新读一次，多半是这次没抢到系统通道。",
                                      "Next step: just read again — the channel is contested and usually opens on a retry.")
        case .coolingDown:
            return LilaCopy.localized("下一步：等倒计时结束再读，连续点只会继续等。",
                                      "Next step: wait for the countdown to finish; tapping again early only keeps you waiting.")
        case .probeTimedOut:
            return LilaCopy.localized("下一步：稍等片刻重新读一次。这次只是没等到结果，不算失败。",
                                      "Next step: read again in a moment. This round only ran out of time — it is not a failure.")
        case .swapContaminated:
            return LilaCopy.localized("下一步：重新读一次，会先把上次中断留下的残留状态恢复好。",
                                      "Next step: read again — the next attempt restores the leftover state first.")
        case .protectedGroup:
            return LilaCopy.localized("下一步：独立安装紫序，或给宿主应用多留一个空闲应用组。",
                                      "Next step: install LilaShift standalone, or give the host app an extra unused App Group.")
        case .consume, .denied, .none:
            return LilaCopy.localized("仍可使用其他工具。",
                                      "Other tools are still available.")
        }
    }

    @ViewBuilder
    private var readRecovery: some View {
        if snapshotInputs == nil, !model.hasDocument, !model.isReading,
           model.lastLiveReadError != nil || model.deviceAccessFailureCategory != nil {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                Label(model.deviceAccessNote ?? LilaCopy.localized("暂时无法读取设备配置。", "Device configuration could not be read."),
                      systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(readRecoveryNextStep)
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                readRecoveryActionRow
            }
        }
    }

    @ViewBuilder
    private var readRecoveryActionRow: some View {
        switch readRecoveryAction {
        case .signingHealth:
            NavigationLink(value: AuroraCatalogRoute(featureID: "page.signingHealth")) {
                Label(LilaCopy.localized("查看签名体检", "View Signing Health"),
                      systemImage: "stethoscope")
                    .frame(minHeight: 44)
            }
        case .cooldownRetry:
            if let deadline = model.deviceAccessRetryDeadline {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let remaining = max(0, Int(deadline.timeIntervalSinceNow.rounded(.up)))
                    Button(remaining > 0
                           ? String(format: LilaCopy.localized("%lld 秒后重试", "Retry in %lld s"), remaining)
                           : AL("Read Again"),
                           systemImage: "arrow.clockwise") {
                        Task { await model.connectForAuroraIfNeeded(showErrorAlert: true) }
                    }
                    .disabled(remaining > 0 || model.isBusy || model.changeCount != 0)
                    .frame(minHeight: 44)
                }
            } else {
                readAgainButton
            }
        case .retry:
            readAgainButton
        }
    }

    private var readAgainButton: some View {
        Button(AL("Read Again"), systemImage: "arrow.clockwise") {
            Task { await model.connectForAuroraIfNeeded(showErrorAlert: true) }
        }
        .disabled(model.isBusy || model.changeCount != 0)
        .frame(minHeight: 44)
    }

    // MARK: Device overview

    private var deviceOverviewCard: some View {
        let identity = LilaDeviceIdentity.current
        let device = snapshotInputs?.model ?? identity.marketingName
        let system = snapshotInputs?.system ?? identity.systemVersion
        return LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                HStack(spacing: LilaSpacing.medium) {
                    if !textSize.isAccessibilitySize {
                        LilaFeatureGlyph(symbol: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone", size: 48)
                    }
                    VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                        Text(device)
                            .font(LilaTypography.brandTitle)
                            .foregroundStyle(LilaColors.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(system)
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                        if snapshotInputs == nil && identity.isSimulator {
                            Label(LilaCopy.localized("模拟器", "Simulator"), systemImage: "desktopcomputer")
                                .font(.footnote)
                                .foregroundStyle(LilaColors.selectedInk)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .foregroundStyle(LilaColors.muted)
                        .accessibilityHidden(true)
                }
                let metrics = (textSize.isAccessibilitySize || textSize >= .xxxLarge)
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.small))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: LilaSpacing.small))
                metrics {
                    metric(AL("Battery"), symbol: "battery.75percent", value: snapshotInputs?.battery ?? batteryText)
                    metric(LilaCopy.localized("可用空间", "Free space"), symbol: "internaldrive",
                           value: snapshotInputs?.storage ?? storageText)
                }
                LabeledContent(AL("Device Read")) { deviceReadStatus }
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(LilaCopy.localized("查看型号、架构、屏幕和存储详情", "View model, architecture, display and storage details"))
    }

    private func metric(_ label: String, symbol: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            Label(label, systemImage: symbol)
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(LilaColors.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(LilaSpacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeGlassPanel(cornerRadius: NativeDesign.radiusHero)
    }

    @ViewBuilder
    private var deviceReadStatus: some View {
        if snapshotInputs != nil { Text(AL("Not Checked")) }
        else if model.isReading { Text(AL("Cache Read In Progress")) }
        else if model.hasDocument && !model.sourceIsDevice { Text(AL("Local configuration copy")) }
        else if model.lastLiveReadError != nil { Text(AL("Read Failed")) }
        else if model.sourceIsDevice, let date = model.lastLiveReadAt {
            Text(date, format: .dateTime.month().day().hour().minute())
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
        storageValue ?? (storageReadAt == nil ? AL("Not Checked") : AL("Unavailable"))
    }

    private func refreshStorageIfNeeded() async {
        if let last = storageReadAt, last.duration(to: .now) < .seconds(60) { return }
        let reading = Task.detached(priority: .utility) { Self.readStorageValue() }
        let value = await withTaskCancellationHandler(operation: {
            await reading.value
        }, onCancel: {
            reading.cancel()
        })
        guard !Task.isCancelled else { return }
        storageReadAt = .now
        if storageValue != value { storageValue = value }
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
            LilaCopy.localized("风控值、IP 类型、DNS / WebRTC 泄露检测",
                               "Risk score, IP type, DNS / WebRTC leak checks")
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
    private var homeStatusCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: LilaSpacing.medium) {
                    statusItem(LilaCopy.localized("版本", "Version"), "app.badge",
                               snapshotInputs?.versionLabel ?? "\(LilaResources.marketingVersion ?? "—") (\(LilaResources.buildNumber ?? "—"))")
                    statusItem(LilaCopy.localized("当前紫序剩余", "LilaShift signing left"), "signature",
                               certExpiryText ?? LilaCopy.localized("读取中", "Loading"))
                    statusItem(LilaCopy.localized("VPN 状态", "VPN"), "lock.shield",
                               vpnStatusText ?? LilaCopy.localized("读取中", "Loading"))
                    statusItem(LilaCopy.localized("更新状态", "Updates"), "arrow.down.circle",
                               softwareUpdateDetail
                                   ?? LilaCopy.localized("未检查", "Not checked"))
                }
                Divider()
                HomeTokenCertStatusSection(placeholder: snapshotInputs != nil)
            }
        }
        .accessibilityIdentifier("aurora-home-status-card")
        .task { await loadHomeStatus() }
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
            certExpiryText = AL("Not Checked")
            vpnStatusText = AL("Not Checked")
            return
        }
        // Prefer the current package's own receipt expiry.
        // Externally signed (random-bundle) installs leave no
        // readable receipt; then fall back to the saved
        // certificate/profile expiry, labelled as saved
        // material so it never impersonates the package expiry.
        //
        // The overview comes from SigningCenter's cache: the
        // foreground checks and the Signing page keep it
        // populated, so this card must not spin up a fresh
        // SigningWorker read of its own. A refresh is only
        // triggered when the cache was never populated or
        // the last read marked it stale.
        let signing = SigningCenter.shared
        if signing.overviewReadAt == nil || signing.overviewStale {
            _ = await signing.readOverview()
        }
        let overview = signing.overview
        if let resolved = HomeExpirySource.resolve(
            installed: overview.installed?.expiry,
            savedCertificate: overview.certificateExpiry,
            savedProfile: overview.earliestProfileExpiry) {
            let remaining = signingRemainingText(expiry: resolved.date)
                + LilaCopy.localized(" · 至 ", " · through ")
                + resolved.date.formatted(date: .abbreviated, time: .omitted)
            switch resolved.source {
            case .installedPackage:
                certExpiryText = remaining
            case .savedCertificate:
                certExpiryText = LilaCopy.localized(
                    "已保存证书 ", "Saved certificate ") + remaining
            case .savedProfile:
                certExpiryText = LilaCopy.localized(
                    "已保存描述文件 ", "Saved profile ") + remaining
            }
        } else if signing.overviewStale {
            certExpiryText = LilaCopy.localized(
                "读取失败 · 见签名页", "Read failed · see Signing")
        } else {
            certExpiryText = LilaCopy.localized(
                "当前包到期未读取到 · 见签名页",
                "Package expiry unread · see Signing")
        }
        // Same state source as the network hub (our tunnel config),
        // not NEVPNManager.shared() personal VPN.
        switch await HubVPNStateReader.current() {
        case .unsupported:
            vpnStatusText = LilaCopy.localized("此包不支持 VPN", "VPN unsupported in this package")
        case .notConfigured:
            vpnStatusText = LilaCopy.localized(
                "未配置 · 点 VPN 连接配置", "Not set up · open VPN Connection")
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

    private var coreSlogan: some View {
        Text(AL("Your iPhone, styled your way."))
            .font(.title3.weight(.semibold))
            .foregroundStyle(LilaColors.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("aurora-home-slogan")
            .lilaEntrance(index: 1, key: "home.slogan", enabled: entranceEnabled)
    }

    private func coreCategory(_ section: AuroraHomeCore.Section, entranceIndex: Int) -> some View {
        let entries = LilaFeatureRegistry.features(ids: section.entryIDs)
        // Wide layouts show each row as its own card and those
        // stagger individually (coreRows); only the single
        // glass list panel rises as one block.
        let isCardGrid = horizontalSizeClass == .regular && !textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                HStack {
                    LilaSectionHeader(title: section.title)
                        .accessibilityIdentifier("aurora-home-section.\(section.id)")
                    if section.id == "common" {
                        Group {
                            if let selectCategory {
                                Button { selectCategory(.tools) } label: { allToolsLabel }
                            } else {
                                NavigationLink { AuroraToolsView() } label: { allToolsLabel }
                            }
                        }
                        .accessibilityIdentifier("aurora-home-all-tools")
                    }
                }
                if let note = section.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .lilaEntrance(index: entranceIndex, key: "home.section.\(section.id)",
                          enabled: entranceEnabled && isCardGrid)
            if section.id == "common" && textSize < .xxxLarge {
                let columns = horizontalSizeClass == .regular ? 4 : 2
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.small),
                                         count: columns), spacing: LilaSpacing.small) {
                    ForEach(entries) { entry in coreCard(entry, style: .compact) }
                }
            } else {
                coreRows(entries, entranceIndex: entranceIndex)
            }
        }
        .lilaEntrance(index: entranceIndex, key: "home.category.\(section.id)",
                      enabled: entranceEnabled && !isCardGrid)
    }

    private var allToolsLabel: some View {
        Label(LilaCopy.localized("全部工具", "All Tools"), systemImage: "square.grid.2x2")
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: LilaSpacing.minTapTarget)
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
            LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) {
                HStack(spacing: LilaSpacing.small) {
                    LilaFeatureGlyph(symbol: entry.systemImage, size: 28)
                    Text(entry.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LilaColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityHint(homeSubtitle(entry))
            }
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

    private func probeSmartStatus() async {
        guard snapshotInputs == nil, !Task.isCancelled else { return }
        do {
            pairingStatus = try DVTPairingStore().hasPairingFile() ? .needsVerification : .needsPairing
        } catch {
            pairingStatus = .failed
        }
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
            if appliedSearch != LilaFeatureRegistry.searchKey(searchText) {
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
