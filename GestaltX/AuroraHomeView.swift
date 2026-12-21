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

/// The home entries in fixed order (58000049 reorder): the eight
/// most important features sit in 常用 on the first screen, the
/// rest are grouped by task below, experimental last and
/// labelled. Every practical feature is reachable from Home
/// directly — an entry that cannot be found counts as not
/// delivered — and nothing hides in a flat "new features" list.
/// 常用（第一屏） 国行 AI / 国行 eSIM / 签名与自动续签 / 配置备份 /
///   网络环境检测 / 美化中心 / 全局高刷 / 应用液态玻璃;
/// 解锁与适配 Duo 全屏适配 / 温控与升级;
/// 应用增强 通话录音提示音 / 系统铃声;
/// 签名与安装 签名体检 / IPA 检查;
/// 网络与代理 VPN 连接 / 虚拟定位 / 解锁后自动恢复 / Siri 大模型 /
///   Wi-Fi 文件分享;
/// 美化与系统 状态栏 / 图标 / 角标 / 钱包卡面 / 壁纸工坊（含视频
///   壁纸）/ 启动图 / 桌面布局 / 字体 / SpringBoard / 刷新主屏幕;
/// 文件与清理 真清缓存 / 容器管理 / 文件浏览 / 重复文件 / 数据迁移;
/// 实验功能 相机专业开关 / Metal HUD / 秒针冻结（明确标注实验）.
/// 更多工具 stays as the trailing row into the Tools tab.
/// Registry IDs resolve through `LilaFeatureRegistry`; tapping a
/// row opens the feature page directly. 应用签名 and 更多工具 are
/// injected by the root. Most entries are home-owned in the
/// registry; 壁纸工坊 / 文件浏览 / 配置备份 / IPA 检查 intentionally
/// also keep their Create/Tools/Profile homes (same canonical ID,
/// same page) so those tabs do not lose their main entries.
enum AuroraHomeCore {
    static let signingID = "home.signing"
    static let moreToolsID = "home.moreTools"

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
            // First screen: the eight most important features
            // (58000049 user-confirmed order) — 国行 AI, eSIM,
            // signing, backups, network check, beautify, global
            // refresh and app glass, visible without scrolling
            // past the status cards.
            Section(id: "common",
                    title: LilaCopy.localized("常用", "Common"),
                    entryIDs: ["dash.aiOnly", "dash.esimRegion",
                               signingID, "page.backups",
                               "page.networkProbe", "page.beautify",
                               "page.globalRefresh", "page.appGlass"]),
            Section(id: "unlock",
                    title: LilaCopy.localized("解锁与适配", "Unlock & Adaptation"),
                    entryIDs: ["page.duoAdaptation", "page.systemTweaks"]),
            Section(id: "enhance",
                    title: LilaCopy.localized("应用增强", "App Enhancements"),
                    entryIDs: ["page.wechatLab", "page.funCallTone", "page.funRingtone"]),
            Section(id: "health",
                    title: LilaCopy.localized("健康", "Health"),
                    entryIDs: ["page.healthCenter"]),
            Section(id: "signing",
                    title: LilaCopy.localized("签名与安装", "Signing & Install"),
                    entryIDs: ["page.pluginInject", "page.appSourceStore",
                               "page.signingHealth", "page.ipaAudit"]),
            Section(id: "network",
                    title: LilaCopy.localized("网络与代理", "Network & Proxy"),
                    entryIDs: ["extra.networkHub", "page.dvtLocation",
                               "page.autoRestore", "page.shortcutsActions",
                               "page.siriLLM",
                               "page.funWiFiShare"]),
            Section(id: "beauty",
                    title: LilaCopy.localized("美化与系统", "Appearance & System"),
                    entryIDs: ["page.liquidGlassCustom", "page.facetStatusBar", "page.facetIconTheme",
                               "page.facetBadges", "page.facetWalletCard",
                               "page.passcodeTheme", "page.dialerTheme",
                               "page.homePreset", "page.iconThemeRepo",
                               "page.wallpaperStudio", "page.wallpaperCatalog", "page.launchArtwork",
                               "page.funHomeLayout", "page.funFontInstaller",
                               "page.funSpringBoard", "page.systemAdjust", "page.carPlayWallpaper", "page.facetRespring"]),
            Section(id: "files",
                    title: LilaCopy.localized("文件与清理", "Files & Cleanup"),
                    entryIDs: ["page.funCacheClean", "page.funContainers",
                               "page.fileBrowser", "page.funDuplicates",
                               "page.funDataMigration"]),
            Section(id: "experimental",
                    title: LilaCopy.localized("实验功能", "Experimental"),
                    note: LilaCopy.localized("实验性功能，效果因机型与系统版本而异",
                                             "Experimental; results vary by model and iOS version"),
                    entryIDs: ["page.batteryPower", "page.funCameraPro", "page.funMetalHUD",
                               "page.funClockFreeze"]),
        ]
    }

    static var orderedIDs: [String] {
        sections.flatMap { $0.entryIDs } + [moreToolsID]
    }

    /// Registry IDs among the home entries (for de-duplicating the
    /// recent strip and quick actions, which would otherwise
    /// repeat them).
    /// Cached: consulted by quick-action de-duplication on every
    /// home render, and the IDs never change with language.
    static let featureIDs: Set<String> =
        Set(sections.flatMap { $0.entryIDs }
            .filter { $0 != signingID && $0 != moreToolsID })

    /// The eight entries fixed in the first-screen 常用 section
    /// (signing included). Only these are excluded from the
    /// customizable shortcut row: entries in the categorized
    /// sections below (e.g. 配置备份， 国行AI) stay eligible, so a
    /// user's stored shortcuts are never silently dropped just
    /// because the entry also has a categorized home.
    static let commonIDs: Set<String> =
        Set(sections.first?.entryIDs ?? [])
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
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.signingDestination) private var signingDestination
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @State private var certExpiryText: String?
    @State private var vpnStatusText: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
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
                    HStack(spacing: LilaSpacing.xSmall) {
                        NavigationLink(value: AuroraCatalogRoute(featureID: "page.deviceDiagnostics")) {
                            deviceOverviewCard
                        }
                        .buttonStyle(LilaCardPressStyle())
                        .accessibilityIdentifier("aurora-device-overview")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        LilaTutorialButton(
                            featureID: "page.deviceDiagnostics",
                            title: LilaFeatureRegistry.feature(id: "page.deviceDiagnostics")?.displayName
                                ?? LilaCopy.localized("设备诊断", "Device Diagnostics"))
                    }
                    .lilaEntrance(index: 0, key: "home.deviceOverview", enabled: entranceEnabled)
                    .lilaScrollFade()
                    readRecovery
                    // Version card. Token + certificate state is
                    // integrated inside it (2026-12-21 group
                    // follow-up: 加到主页版本卡片里，不另起一块),
                    // not a separate card, so 常用 keeps the
                    // first screen.
                    homeStatusCard
                        .lilaEntrance(index: 1, key: "home.statusCard",
                                      enabled: entranceEnabled)
                        .lilaScrollFade()
                    smartStatusSection
                        .lilaEntrance(index: 7, key: "home.smartStatus", enabled: entranceEnabled)
                    coreSlogan
                    // Common-8 first, then the user's custom quick
                    // actions, favorites and recent; the remaining
                    // categories follow in their fixed order.
                    if let common = AuroraHomeCore.sections.first {
                        coreCategory(common, entranceIndex: 2)
                    }
                    if gridEnabled && !quickActionFeatures.isEmpty { quickActionsSection }
                    favoritesSection
                    recentSection
                    ForEach(Array(AuroraHomeCore.sections.dropFirst().enumerated()), id: \.element.id) { index, section in
                        coreCategory(section, entranceIndex: index + 3)
                    }
                    if let entry = coreEntry(AuroraHomeCore.moreToolsID) {
                        coreCard(entry, style: .rowCard)
                            .lilaEntrance(index: 8, key: "home.moreTools", enabled: entranceEnabled)
                    }
                    recentModificationsSection
                } else {
                    searchResultsSection
                }
            }
            .padding(.horizontal, NativeDesign.pageMarginHero)
            .padding(.top, NativeDesign.panelGap)
            // TabView and safeAreaInset already reserve the current bottom bar.
            .padding(.bottom, NativeDesign.panelGap)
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
            searchMatches = query.isEmpty ? [] : LilaFeatureRegistry.search(query)
            appliedSearch = query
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

    private struct CoreEntry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
    }

    private enum CoreCardStyle { case compact, row, rowCard }

    private func coreEntry(_ id: String) -> CoreEntry? {
        switch id {
        case AuroraHomeCore.signingID:
            return CoreEntry(
                id: id,
                title: LilaCopy.localized("签名与自动续签", "Signing & Auto-Renewal"),
                subtitle: LilaCopy.localized("轻松签名，自动续签，到期提前提醒",
                                             "Sign easily, renew automatically, get expiry reminders"),
                symbol: "signature")
        case AuroraHomeCore.moreToolsID:
            return CoreEntry(
                id: id,
                title: L("More Tools"),
                subtitle: L("Explore more practical features"),
                symbol: "square.grid.2x2")
        default:
            guard let feature = LilaFeatureRegistry.feature(id: id) else { return nil }
            // Direct names on Home: registry titles stay for
            // search/catalog, but the home row says what the page
            // does now (multi-app glass, environment check inside
            // diagnostics, video wallpaper in the studio).
            let override: (title: String, subtitle: String)? = switch id {
            case "page.appGlass":
                (LilaCopy.localized("应用液态玻璃", "App Liquid Glass"),
                 LilaCopy.localized("微信 / QQ / 淘宝 / 小红书 / 哔哩哔哩 / 微博 / X / 企业微信开关",
                                    "Liquid Glass switches for WeChat, QQ, Taobao, Xiaohongshu, Bilibili, Weibo, X and WeCom"))
            case "page.liquidGlassCustom":
                (LilaCopy.localized("液态玻璃定制", "Liquid Glass Customization"),
                 LilaCopy.localized("去亮边 / Dock / 灰底回退 / 强开老 App / 高光与边框",
                                    "Rim highlights, Dock, gray fallback, force older apps, opacity"))
            case "page.networkProbe":
                (LilaCopy.localized("网络环境检测", "Network Environment Check"),
                 LilaCopy.localized("风控值、IP 类型、DNS / WebRTC 泄露检测",
                                    "Risk score, IP type, DNS / WebRTC leak checks"))
            case "extra.networkHub":
                (feature.displayName,
                 LilaCopy.localized("订阅、节点、规则导入，一键连接",
                                    "Subscriptions, nodes and rule import, one-tap connect"))
            case "page.globalRefresh":
                (LilaCopy.localized("全局高刷", "Global High Refresh"),
                 LilaCopy.localized("透明画中画恢复最高 120Hz 自适应刷新",
                                    "Transparent PiP restores up to 120 Hz adaptive refresh"))
            case "page.wallpaperStudio":
                (LilaCopy.localized("壁纸与视频壁纸", "Wallpapers & Video Wallpaper"),
                 LilaCopy.localized("视频壁纸生成、壁纸制作与导入管理",
                                    "Video wallpaper generation, wallpaper creation and imports"))
            default: nil
            }
            return CoreEntry(id: id, title: override?.title ?? feature.displayName,
                             subtitle: override?.subtitle ?? feature.summary,
                             symbol: feature.systemImage)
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
        // The home card shows the current package's own
        // remaining signing time first and only. The
        // imported certificate and saved profiles have
        // their own expiries on the Signing page; neither
        // stands in for this package when its receipt
        // cannot be read (for example an externally signed
        // install), and that is said as-is.
        do {
            let overview = try await SigningWorker().overview()
            if let installed = overview.installed {
                certExpiryText = signingRemainingText(expiry: installed.expiry)
                    + LilaCopy.localized(" · 至 ", " · through ")
                    + installed.expiry.formatted(date: .abbreviated, time: .omitted)
            } else {
                certExpiryText = LilaCopy.localized(
                    "当前包到期未读取到 · 见签名页",
                    "Package expiry unread · see Signing")
            }
        } catch {
            certExpiryText = LilaCopy.localized(
                "读取失败 · 见签名页", "Read failed · see Signing")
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
    private var favoritesSection: some View {
        let favorites = LilaFeatureRegistry.features(
            ids: snapshotInputs?.favoriteIDs ?? LilaUsageStore.decode(favoritesRaw))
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
        let entries = section.entryIDs.compactMap(coreEntry)
        // Wide layouts show each row as its own card and those
        // stagger individually (coreRows); only the single
        // glass list panel rises as one block.
        let isCardGrid = horizontalSizeClass == .regular && !textSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                LilaSectionHeader(title: section.title)
                if let note = section.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("aurora-home-section.\(section.id)")
            .lilaEntrance(index: entranceIndex, key: "home.section.\(section.id)",
                          enabled: entranceEnabled && isCardGrid)
            coreRows(entries, entranceIndex: entranceIndex)
        }
        .lilaEntrance(index: entranceIndex, key: "home.category.\(section.id)",
                      enabled: entranceEnabled && !isCardGrid)
    }

    @ViewBuilder
    private func coreRows(_ entries: [CoreEntry], entranceIndex: Int) -> some View {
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
    private func coreCard(_ entry: CoreEntry, style: CoreCardStyle) -> some View {
        // Rows inside the shared glass panel wash on press;
        // standalone tiles and cards settle.
        let pressKind: LilaPressKind = style == .row ? .row : .card
        Group {
            if entry.id == AuroraHomeCore.signingID, signingDestination != nil,
               let feature = LilaFeatureRegistry.feature(id: entry.id) {
                AuroraFeatureLink(feature: feature, pressKind: pressKind) {
                    coreCardContent(entry, style: style)
                }
            } else if entry.id == AuroraHomeCore.signingID {
                // Snapshot hosts inject no signing destination; the
                // card still renders so the category order is visible.
                coreCardContent(entry, style: style)
            } else if entry.id == AuroraHomeCore.moreToolsID, let selectCategory {
                Button { selectCategory(.tools) } label: {
                    coreCardContent(entry, style: style)
                }
            } else if let feature = LilaFeatureRegistry.feature(
                id: entry.id == AuroraHomeCore.moreToolsID ? "dash.advanced" : entry.id) {
                AuroraFeatureLink(feature: feature, pressKind: pressKind) {
                    coreCardContent(entry, style: style)
                }
            } else {
                // Snapshot hosts inject no signing destination; the
                // card still renders so the category order is visible.
                coreCardContent(entry, style: style)
            }
        }
        .lilaPressStyle(pressKind)
        .accessibilityIdentifier("aurora-home-core.\(entry.id)")
    }

    @ViewBuilder
    private func coreCardContent(_ entry: CoreEntry, style: CoreCardStyle) -> some View {
        switch style {
        case .compact:
            LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) {
                VStack(alignment: .leading, spacing: LilaSpacing.small) {
                    HStack {
                        LilaFeatureGlyph(symbol: entry.symbol, size: 36)
                        Spacer(minLength: LilaSpacing.small)
                        coreChevron
                    }
                    Text(entry.title)
                        .font(LilaTypography.cardTitle)
                        .foregroundStyle(LilaColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(entry.subtitle)
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .topLeading)
                .contentShape(Rectangle())
            }
        case .row, .rowCard:
            let row = HStack(spacing: LilaSpacing.medium) {
                LilaFeatureGlyph(symbol: entry.symbol, size: 32)
                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                    Text(entry.title)
                        .font(LilaTypography.body.weight(.medium))
                        .foregroundStyle(LilaColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(entry.subtitle)
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                        .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                coreChevron
            }
            .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
            .padding(.vertical, LilaSpacing.small)
            .contentShape(Rectangle())
            if style == .rowCard {
                LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) { row }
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

    private var quickActionFeatures: [LilaFeature] {
        // De-duplication and fixed-entry exclusion happen in the
        // store before the four-slot count, so this list and the
        // customization count can never disagree.
        LilaUsageStore.shortcuts(shortcutIDs)
    }

    private var quickActionsSection: some View {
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
                                VStack(alignment: .leading, spacing: 5) {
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
                statusRow(.updates, label: AL("Software Update"), status: softwareUpdateStatus,
                          detail: softwareUpdateDetail)
                statusRow(.backups, label: LilaCopy.localized("配置备份", "Configuration backup"),
                          status: backupStatus, detail: backupDetail)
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

    private var recentFeatures: [LilaFeature] {
        let pinned = Set((gridEnabled ? quickActionFeatures : []).map(\.id))
        return Array(LilaFeatureRegistry.features(ids: snapshotInputs?.recentIDs ?? LilaUsageStore.decode(recentRaw))
            .filter {
                !pinned.contains($0.id)
                    && (!AuroraHomeCore.featureIDs.contains($0.id)
                        || $0.id == AuroraHomeCore.signingID)
            }
            .prefix(LilaUsageStore.maxRecentCount))
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recentFeatures.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                HStack {
                    LilaSectionHeader(title: AL("Recent"))
                    if let selectCategory {
                        Button(LilaCategory.tools.title) { selectCategory(.tools) }
                            .buttonStyle(LilaRowPressStyle())
                            .font(.subheadline)
                            .frame(minWidth: 44, minHeight: 44)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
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
