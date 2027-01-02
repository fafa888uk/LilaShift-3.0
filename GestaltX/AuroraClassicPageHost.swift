// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

/// The single production renderer for canonical Aurora tool routes.
struct AuroraFeatureRouteView: View {
    let feature: LilaFeature
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @State private var recordedFeatureID: String?
    @Environment(\.auroraOpenNetworkHub) private var openNetworkHub

    var body: some View {
        if feature.status == .inDevelopment {
            AuroraFeatureDetailView(feature: feature)
        } else if let destination = feature.auroraDestination {
            page(destination)
                // The feature-page header strip: the same
                // computed support badge the home cards and
                // the tool directory render, so a feature
                // reads identically on every surface.
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack {
                        FeatureSupportBadgeView(featureID: feature.id)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, LilaSpacing.large)
                    .padding(.vertical, LilaSpacing.xSmall)
                    .background(.ultraThinMaterial)
                }
                .accessibilityIdentifier("aurora-destination.\(destination.identifier)")
                .onAppear {
                    guard recordedFeatureID != feature.id else { return }
                    recordedFeatureID = feature.id
                    // Deferred past the push transition: writing
                    // the @AppStorage recent list here, mid-
                    // transition, republishes to every observer
                    // (home recents, tab stacks) and re-renders
                    // during the edge-swipe back animation —
                    // a visible hitch on return (device report).
                    // The record itself is identical, just landed
                    // one runloop later when the transition is
                    // no longer compositing both pages.
                    let id = feature.id
                    Task { @MainActor in
                        await Task.yield()
                        let updated = LilaUsageStore.recordingUse(of: id, in: recentRaw)
                        if updated != recentRaw { recentRaw = updated }
                    }
                }
        } else {
            LilaEmptyState(title: L("Not Available"), message: feature.summary,
                           systemImage: "rectangle.slash")
        }
    }

    @ViewBuilder
    private func page(_ destination: AuroraDestination) -> some View {
        switch destination {
        case .dashboard(let page):
            AuroraDashboardPage(destination: page)
        case .diagnostic(let tool):
            diagnostic(tool)
        case .document(let tool):
            document(tool)
        case .official(let tool):
            official(tool)
        case .creative(let tool):
            creative(tool)
        case .fields:
            AuroraDocumentSessionPage { actions in AuroraMGControlPage(actions: actions) }
        case .about:
            AboutView()
        case .networkHub:
            // Links normally select the protected tab before creating a
            // destination. A legacy direct view link must never nest a stack.
            if let openNetworkHub {
                Button {
                    openNetworkHub()
                } label: {
                    Label(AL("Network Hub"), systemImage: "network")
                }
                .buttonStyle(.borderedProminent)
                .navigationTitle(AL("Network Hub"))
            } else {
                NetworkHubProtectedRoot(showsCatalog: false)
            }
        case .softwareUpdate:
            OTAUpdateView()
        case .cloudBackup:
            CloudBackupView()
        case .modelSpoof:
            // The spoof cards live on the Apple Intelligence
            // page; this route opens exactly that page.
            AuroraDashboardPage(destination: .aiOnly)
        case .settings:
            AuroraSettingsView()
        case .ipaAudit:
            // Keep IPA audit standalone, without a wrapping ScrollView.
            IPAAuditView()
        case .dvt:
            DVTLocationPage()
        case .signing:
            SigningView()
        case .beautify:
            AuroraBeautifyView()
        }
    }

    @ViewBuilder
    private func diagnostic(_ tool: AuroraDiagnosticPage) -> some View {
        switch tool {
        case .deviceDiagnostics: card { DeviceDiagnosticsCard() }
        case .structuredLog: card { StructuredLogView() }
        case .networkProbe: card { NetworkProbeCard() }
        case .accessProbe: card { AccessProbeCard() }
        case .reportLens: card { W7AppleLensCard(tool: .report) }
        case .faultTranslator: card { W7AppleLensCard(tool: .translator) }
        case .egressProbe: card { W7AppleLensCard(tool: .probe) }
        default:
            AuroraDocumentSessionPage(usesDiagnostics: true) { _ in
                card {
                    switch tool {
                    case .lilaIntelligence: LilaIntelligenceCard()
                    case .healthScore: SystemHealthScoreCard()
                    case .dependencyAnalyzer: DependencyAnalyzerCard()
                    case .faultDiagnosis: SmartFaultDiagnosisCard()
                    case .diagnosticsExpansion: DiagnosticsExpansionCard()
                    default:
                        ContentUnavailableView(
                            LilaCopy.localized("此页暂无内容", "Nothing here yet"),
                            systemImage: "tray",
                            description: Text(LilaCopy.localized("这个工具页还没有接入内容，后续版本补齐。", "This tool page has no content wired up yet; it lands in a later build.")))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func document(_ tool: AuroraDocumentPageID) -> some View {
        switch tool {
        case .backups:
            AuroraDocumentSessionPage(usesDiagnostics: true) { actions in BackupsView(share: actions.share) }
        case .fileBrowser:
            AuroraDocumentSessionPage(requiresDocument: true) { _ in
                W6FileBrowserHomeView(osBuild: SystemDeviceIdentitySource().osBuild)
            }
            .navigationTitle(feature.displayName)
        case .keyCatalog:
            // No card{} wrapper: KeyCatalogView's root is a
            // List, and a List inside card's ScrollView gets
            // zero height — the page rendered as a blank screen
            // under an "available" badge. Mount it directly,
            // like the file browser route does.
            AuroraDocumentSessionPage(usesDiagnostics: true) { _ in
                KeyCatalogView()
            }
            .navigationTitle(feature.displayName)
        case .keyCatalogSettingsPhone:
            AuroraDocumentSessionPage(usesDiagnostics: true) { _ in
                KeyCatalogView(presetGroups: ["Settings", "Phone"])
            }
            .navigationTitle(feature.displayName)
        case .launchArtwork:
            AuroraLaunchArtworkPage()
        case .personalization:
            // Ordering the Aurora directory does not need a document.
            // Preserve the legacy preferences in their original session.
            AuroraToolsCustomization {
                AuroraDocumentSessionPage(usesDiagnostics: true) { _ in
                    card(title: LilaToolDirectory.presetPreferencesTitle) { PersonalizationCenterCard() }
                }
            }
        default:
            AuroraDocumentSessionPage(usesDiagnostics: true) { _ in
                card {
                    switch tool {
                    case .safePatch: SafePatchCard()
                    case .deviceFingerprint: DeviceFingerprintCard()
                    case .acceptance: PostModificationAcceptanceCard()
                    case .restoreIntelligence: RestoreIntelligenceCard()
                    case .modifiedValues: ModifiedValuesCard()
                    default:
                        ContentUnavailableView(
                            LilaCopy.localized("此页暂无内容", "Nothing here yet"),
                            systemImage: "tray",
                            description: Text(LilaCopy.localized("这个工具页还没有接入内容，后续版本补齐。", "This tool page has no content wired up yet; it lands in a later build.")))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func official(_ tool: AuroraOfficialPage) -> some View {
        switch tool {
        case .brightnessWrite: BrightnessWriteView()
        case .intelligenceReport: W7IntelligenceReportView()
        case .resourceMonitor: W8ResourceMonitorView()
        case .liveCharts: W8LiveChartsView()
        case .networkCheck: NetworkCheckView()
        case .plistWorkspace: LocalPlistWorkspaceView()
        case .sessionLog: UnifiedOperationLogView()
        case .walletCardSkin: W10WalletCardView()
        case .passcodeTheme: W10PasscodeThemeView()
        case .pairingFile: W10PairingFileView()
        case .devicePairingGuide: W12PairingGuideView(guide: W12PairingGuide.pairing)
        case .notificationSoundCaptureGuide: NotificationAudioPage()
        case .facetStatusBar: FacetToolHost(title: L("Status Bar")) { StatusBarTool() }
        case .facetIconTheme: FacetToolHost(title: L("Custom App Icons")) { IconThemeTool() }
        case .facetBadges: FacetToolHost(title: L("App Badges"), probePath: "/private/var/mobile/Library/FrontBoard") { BadgeTool() }
        case .facetWalletCard: FacetToolHost(title: L("Wallet Card Face"), probePath: "/private/var/mobile/Library/Passes") { WalletCardTool() }
        case .adLock: AdLockView(osBuild: SystemDeviceIdentitySource().osBuild)
        case .kernelLab: KernelChannelLabView()
        case .esimWizard: ESIMWizardView()
        case .customResolution: ResolutionView(osBuild: SystemDeviceIdentitySource().osBuild)
        case .facetRespring: FacetToolHost(title: L("Refresh SpringBoard")) { RespringTool() }
        case .facetBackups: FacetToolHost(title: L("Personalization Backups")) { FacetBackupsView() }
        case .oneClickRestore: OneClickRestoreView()
        case .appGlass: FacetToolHost(title: LilaCopy.localized("应用液态玻璃", "App Liquid Glass")) { AppGlassView() }
        case .liquidGlassCustom: FacetToolHost(title: LilaCopy.localized("液态玻璃定制", "Liquid Glass Customization")) { LiquidGlassCustomView() }
        case .wechatLab: FacetToolHost(title: LilaCopy.localized("微信实验室", "WeChat Lab")) { WeChatLabView() }
        case .batteryPower: BatteryPowerView()
        case .wallpaperCatalog: WallpaperCatalogView()
        case .funRingtone: FacetToolHost(title: L("System Ringtone Import")) { FunRingtoneView() }
        case .funContainers: FacetToolHost(title: L("App Container Manager")) { FunContainersView() }
        case .funCacheClean: FacetToolHost(title: L("True Cache Cleaner")) { FunCacheCleanView() }
        case .funCameraPro: FacetToolHost(title: LilaCopy.localized("相机调整", "Camera Adjust")) { FunCameraProView() }
        case .funMetalHUD: FacetToolHost(title: L("Metal Performance HUD")) { FunMetalHUDView() }
        case .funClockFreeze: FacetToolHost(title: L("Freeze Clock Second Hand")) { FunClockFreezeView() }
        case .funDataMigration: FacetToolHost(title: L("App Data Migration")) { FunMigrationView() }
        case .funDuplicates: FunDuplicatesView()
        case .funWiFiShare: FunWiFiShareView()
        case .funCallTone: FacetToolHost(title: L("Call Recording Tone")) { FunCallToneView() }
        case .funSpringBoard: FacetToolHost(title: L("SpringBoard Tweaks"), probePath: "/private/var/mobile/Library/Preferences") { FunSpringBoardView() }
        case .funHomeLayout: FacetToolHost(title: L("Home Screen Layout Backup")) { FunHomeLayoutView() }
        case .barkPush: BarkPushView()
        case .funFontInstaller: FunFontInstallerView()
        case .systemOverwrite: SystemOverwriteView()
        case .duoAdaptation: FacetToolHost(title: L("Duo Full-Screen Adaptation"), probePath: "/private/var/containers/Data/System/com.apple.lsd/Library/Caches") { DuoAdaptationView() }
        case .carrier5G: FacetToolHost(title: LilaCopy.localized("独立 5G", "Standalone 5G"), probePath: "/private/var/mobile/Library/Carrier Bundles") { Carrier5GView() }
        case .probeMode: FacetToolHost(title: LilaCopy.localized("探查模式", "Probe Mode")) { ProbeModeView() }
        case .posterBoard: FacetToolHost(title: LilaCopy.localized("系统壁纸库", "System Wallpaper Store")) { PosterBoardView() }
        case .controlCenterLayout: FacetToolHost(title: LilaCopy.localized("控制中心布局", "Control Center Layout")) { ControlCenterLayoutView() }
        case .installedWallpapers: FacetToolHost(title: LilaCopy.localized("已装壁纸画廊", "Installed Wallpapers")) { InstalledWallpaperGalleryView() }
        case .globalRefresh: GlobalRefreshView()
        case .systemTweaks: SystemTweaksView()
        case .signingHealth: SigningHealthView()
        case .autoRestore: AutoRestoreView()
        case .healthCenter: HealthCenterView()
        case .systemAdjust: FacetToolHost(title: LilaCopy.localized("系统调整", "System Adjust")) { SystemAdjustView() }
        case .dialerTheme: DialerSkinView()
        case .homePreset: FacetToolHost(title: LilaCopy.localized("桌面整套预设", "Home Screen Presets")) { SamaeHomePresetView() }
        case .iconThemeRepo: SamaeIconThemeRepoView()
        case .pluginInject: PluginInjectView()
        case .appSourceStore: AppSourceView()
        case .shortcutsActions: ShortcutsActionsView()
        case .carPlayWallpaper: FacetToolHost(title: LilaCopy.localized("CarPlay 壁纸", "CarPlay Wallpaper")) { CarPlayWallpaperView() }
        case .sideloadUpdates: FacetToolHost(title: LilaCopy.localized("侧载更新追踪", "Sideload Updates")) { SideloadUpdateView() }
        case .profilesTool: FacetToolHost(title: LilaCopy.localized("描述文件开关", "Profile Switches")) { R2ProfilesView() }
        case .otaBlock: FacetToolHost(title: LilaCopy.localized("OTA 更新阻断", "OTA Update Block")) { R2OTABlockView() }
        case .screenTime: FacetToolHost(title: LilaCopy.localized("屏幕使用时间", "Screen Time")) { R2ScreenTimeView() }
        case .airDrop: FacetToolHost(title: LilaCopy.localized("隔空投送常开", "AirDrop Always On")) { R2AirDropView() }
        case .watchPairing:
            WatchGestaltView {
                FacetToolHost(title: LilaCopy.localized("手表跨版本配对", "Watch Cross-Version Pairing")) { R2WatchPairingView() }
            }
        case .uiKitKeys: FacetToolHost(title: LilaCopy.localized("UIKit 私有键", "UIKit Private Keys")) { R2UIKitKeysView() }
        case .systemApps: FacetToolHost(title: LilaCopy.localized("系统 App 入口", "System Apps")) { R2SystemAppsView() }
        case .xInAppGlass: FacetToolHost(title: LilaCopy.localized("X 应用内玻璃", "X In-App Glass")) { R2XInAppGlassView() }
        case .homeOrganizer: FacetToolHost(title: LilaCopy.localized("主屏幕整理", "Home Organizer")) { R2HomeOrganizerView() }
        case .appSounds: FacetToolHost(title: LilaCopy.localized("应用声音文件", "App Sound Files")) { AuroraAppSoundPage() }
        case .siriAISpoof: FacetToolHost(title: LilaCopy.localized("Siri AI 设备身份", "Siri AI Device Identity")) { R2SiriAISpoofView() }
        case .stageManager: StageManagerToolView()
        }
    }

    @ViewBuilder
    private func creative(_ tool: AuroraCreativePage) -> some View {
        switch tool {
        case .wallpaperStudio: W9WallpaperStudioView()
        case .camloMorph: CamloMorphView()
        case .camloParallax: CamloParallaxView()
        case .camloCutout: CamloCutoutView()
        case .camloParticles: CamloParticlesView()
        case .camloVideo: CamloVideoView()
        case .camloDayNight: CamloDayNightView()
        case .camloPreview: CamloPreviewView()
        case .camloInstalled: CamloInstalledView()
        case .camloXray: CamloXRayView()
        }
    }

    private func card<Content: View>(title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .lilaContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(GlassBackground())
        .lilaRefreshRateHint()
        .navigationTitle(title ?? feature.displayName)
    }
}

/// Checklist 190 audit: the app-sound tool already existed behind
/// the classic tools page; this wrapper gives it its own Aurora
/// catalog route without duplicating the feature.
private struct AuroraAppSoundPage: View {
    @StateObject private var customizations = CustomizationModel()

    var body: some View {
        AppSoundApplicationsView(customizations: customizations)
    }
}

private struct AuroraLaunchArtworkPage: View {
    @StateObject private var customizations = CustomizationModel()
    @StateObject private var catalog = LaunchArtworkCatalogModel()

    var body: some View {
        LaunchArtworkApplicationsView(customizations: customizations, catalog: catalog)
    }
}

/// The Aurora toolbox hosts the old category-specific controls that do not
/// have an individual catalog route. Each group constructs only its own tools.
/// This page is where the Preset Order & Cards switches land:
/// `visibleToolCards` filters the tool groups below and
/// `homeSectionOrder`/`hiddenHomeSections` order and filter the
/// diagnostics rows, so no personalization toggle is decorative.
private struct AuroraAdvancedToolsView: View {
    @State private var settings = PersonalizationSettings.defaults

    private var visibleGroups: [ToolGroup] {
        let visible = Set(PersonalizationCenter.visibleToolCardIDs(settings))
        return ToolGroup.categories.filter { visible.contains($0.rawValue) }
    }

    private var diagnosticsSections: [HomeDiagnosticsSectionID] {
        HomeDiagnosticsSectionID.orderedVisibleSections(settings)
    }

    var body: some View {
        List {
            Section {
                groupRow(.advancedDiagnostics)
                ForEach(visibleGroups) { group in
                    groupRow(group)
                }
                if visibleGroups.isEmpty {
                    Text(LilaCopy.localized("工具页卡片已全部隐藏。请前往「整理工具」→「预设排序与卡片显示」重新开启。",
                                            "All tool cards are hidden. Go to Organize Tools → Preset Order & Cards to show them."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Section(L("Diagnostics")) {
                if diagnosticsSections.isEmpty {
                    Text(LilaCopy.localized("诊断分区已全部隐藏。请前往「整理工具」→「预设排序与卡片显示」重新开启。",
                                            "All diagnostics sections are hidden. Go to Organize Tools → Preset Order & Cards to show them."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(diagnosticsSections) { section in
                    NavigationLink {
                        HomeDiagnosticsDetailPage(section: section)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                                Text(section.title)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(section.subtitle)
                                    .font(LilaTypography.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } icon: {
                            Image(systemName: section.symbol).foregroundStyle(LilaColors.brand)
                        }
                        .frame(minHeight: LilaSpacing.minTapTarget)
                    }
                    .accessibilityIdentifier("aurora-advanced-diagnostics.\(section.rawValue)")
                }
            }
        }
        // Same row surface as the other Aurora list pages; the
        // default system row fill clashes with the Aurora
        // background behind the hidden scroll background.
        .listRowBackground(LilaColors.surface)
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(DashboardV3Destination.advanced.title)
        .onAppear { settings = PersonalizationCenter.loadSettings() }
        .onReceive(NotificationCenter.default.publisher(for: .personalizationSettingsDidChange)) { _ in
            settings = PersonalizationCenter.loadSettings()
        }
    }

    private func groupRow(_ group: ToolGroup) -> some View {
        NavigationLink {
            AuroraDocumentSessionPage(requiresDocument: group.requiresDocument) { actions in
                AuroraToolGroupPage(group: group, share: actions.share)
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                    Text(group.title)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(group.subtitle)
                        .font(LilaTypography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: group.symbol).foregroundStyle(LilaColors.brand)
            }
            .frame(minHeight: LilaSpacing.minTapTarget)
        }
        .accessibilityIdentifier("aurora-advanced-group.\(group.rawValue)")
    }
}

private struct AuroraToolGroupPage: View {
    let group: ToolGroup
    let share: (TemporaryExport) -> Void
    @StateObject private var systemSettings = SystemSettingsModel()
    @StateObject private var customizations = CustomizationModel()
    @StateObject private var wallpaperLibrary = WallpaperLibraryModel()

    var body: some View {
        ToolGroupView(group: group, systemSettings: systemSettings,
                      customizations: customizations, wallpaperLibrary: wallpaperLibrary, share: share)
    }
}

private struct AuroraDocumentActions {
    let review: () -> Void
    let share: (TemporaryExport) -> Void
    var openPlist: () -> Void = {}
}

/// Per-screen presentations, but a root-owned document and cache. Never
/// re-read on return when a document is already loaded.
private struct AuroraDocumentSessionPage<Content: View>: View {
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics
    @Environment(\.appDocumentSession) private var appSession
    @State private var showsChanges = false
    @State private var showsBrowseNotice = false
    @AppStorage(LilaBrandIntro.acceptedKey) private var acceptedWelcome = false
    @AppStorage(LilaBrandIntro.browseModeKey) private var browseMode = false
    @State private var sharesFile: TemporaryExport?
    @State private var activeExport: TemporaryExport?
    @State private var attemptedRead = false
    @State private var showsFileImporter = false
    @State private var fileImportOffer: PlistImportOffer?
    let requiresDocument: Bool
    let usesDiagnostics: Bool
    let showsIntakeBanner: Bool
    let content: (AuroraDocumentActions) -> Content

    init(requiresDocument: Bool = false, usesDiagnostics: Bool = false, showsIntakeBanner: Bool = true,
         @ViewBuilder content: @escaping (AuroraDocumentActions) -> Content) {
        self.requiresDocument = requiresDocument
        self.usesDiagnostics = usesDiagnostics
        self.showsIntakeBanner = showsIntakeBanner
        self.content = content
    }

    var body: some View {
        Group {
            if requiresDocument && !model.hasDocument {
                ContentUnavailableView(L("No Document Open"), systemImage: "doc.text.magnifyingglass")
            } else {
                content(AuroraDocumentActions(review: { showsChanges = true }, share: presentShare,
                                              openPlist: { showsFileImporter = true }))
            }
        }
        .safeAreaInset(edge: .top) {
            if showsIntakeBanner && !model.hasDocument {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if model.isBusy {
                            ProgressView().accessibilityLabel(L("Reading device data…"))
                            Text(L("Reading device data…"))
                        } else {
                            Text(L("No Document Open"))
                            Spacer()
                            if !model.liveReadBlocked {
                                Button(L("Read MobileGestalt")) {
                                    Task { await model.connectForAuroraIfNeeded(showErrorAlert: true) }
                                }
                                .buttonStyle(.bordered)
                                .frame(minHeight: LilaSpacing.minTapTarget)
                            }
                        }
                    }
                    // The import route is the working way to open a
                    // document on installations where live reading is
                    // unavailable; it belongs next to the read button
                    // on every document page, not only on the AI page
                    // (5.5.0 acceptance).
                    if !model.isBusy {
                        if let note = model.deviceAccessNote {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button(L("Import MobileGestalt File")) {
                            showsFileImporter = true
                        }
                        .buttonStyle(.bordered)
                        .frame(minHeight: LilaSpacing.minTapTarget)
                    }
                }
                .font(.subheadline)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
        .sheet(isPresented: $showsFileImporter) {
            CopyDocumentPicker { url in
                Task {
                    if let offer = await model.prepareFileImport(url) { fileImportOffer = offer }
                }
            }
        }
        .alert(L("Import Plist"), isPresented: Binding(
            get: { fileImportOffer != nil },
            set: { if !$0 { fileImportOffer = nil } })) {
            Button(L("Cancel"), role: .cancel) { fileImportOffer = nil }
            Button(L("Import")) {
                guard let offer = fileImportOffer else { return }
                fileImportOffer = nil
                Task { await model.acceptImport(offer) }
            }
        } message: {
            Text(verbatim: (fileImportOffer?.name ?? "") + "\n\n" + (fileImportOffer?.verificationText ?? ""))
        }
        .sheet(item: $sharesFile, onDismiss: {
            activeExport?.cleanUp()
            activeExport = nil
        }) { ShareSheet(export: $0) }
        .sheet(isPresented: Binding(
            get: { showsChanges },
            set: { newValue in
                // Browse-mode write gate (apply side): in
                // read-only browsing the change-review (apply)
                // sheet is a write surface, so the safety notice
                // is presented first; accepting it lets the review
                // open on the next attempt.
                if newValue, browseMode, !acceptedWelcome {
                    showsBrowseNotice = true
                } else {
                    showsChanges = newValue
                }
            })) {
            ChangeReviewView().environmentObject(model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsBrowseNotice) {
            WelcomeView(onContinue: { acceptedWelcome = true; showsBrowseNotice = false },
                        onBrowse: { showsBrowseNotice = false })
        }
        .lilaMessageToast(message: $model.message,
                            blocked: appSession != nil || showsChanges || showsBrowseNotice
                                || showsFileImporter || fileImportOffer != nil || sharesFile != nil)
        .task {
            // The production root owns automatic reads; fixture hosts can
            // still load a standalone model if they don't inject a session.
            if appSession == nil && !attemptedRead {
                attemptedRead = true
                await model.connectForAuroraIfNeeded()
            }
            refreshDiagnostics()
        }
        .onChange(of: model.snapshot?.data) { _, _ in refreshDiagnostics() }
        .onChange(of: model.backups) { _, _ in refreshDiagnostics() }
        .onChange(of: model.changeCount) { _, _ in refreshDiagnostics() }
    }

    private func refreshDiagnostics() {
        guard usesDiagnostics, appSession == nil else { return }
        diagnostics?.refresh(
            snapshot: model.snapshot, working: model.working, backups: model.backups,
            monitorRows: model.monitorRows, monitorSentinel: model.monitorSentinel,
            readAt: model.lastReadAt ?? model.monitorReadAt)
    }

    private func presentShare(_ export: TemporaryExport) {
        guard sharesFile == nil, activeExport == nil else { export.cleanUp(); return }
        activeExport = export
        sharesFile = export
    }
}

/// Dashboard overview screens, never a fallback for a catalog leaf.
struct AuroraDashboardPage: View {
    let destination: DashboardV3Destination

    var body: some View {
        switch destination {
        case .advanced:
            AuroraAdvancedToolsView()
        case .officialTools, .dvtLocation:
            page(AuroraDocumentActions(review: {}, share: { $0.cleanUp() }))
        default:
            AuroraDocumentSessionPage(usesDiagnostics: true, showsIntakeBanner: destination != .esimRegion) { actions in
                page(actions)
            }
            .navigationTitle(destination.pageTitle)
        }
    }

    private func page(_ actions: AuroraDocumentActions) -> some View {
        SharedDashboardDestination(destination: destination, review: actions.review, openPlist: actions.openPlist) {
            AuroraAdvancedToolsView()
        }
    }
}

/// The former Tools-root document actions share the same guarded Aurora
/// document editor, review and export sheet instead of a second root.
private struct AuroraMGControlPage: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var offersExport = false
    @State private var asksImportedRestore = false
    @State private var importedPlan: (BackupRecord, GestaltManager.DeviceBackupPreview)?
    @State private var showsRestartHelp = false
    let actions: AuroraDocumentActions

    var body: some View {
        FieldsView()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(L("Apply Changes"), systemImage: "checkmark", action: actions.review)
                            .disabled(model.changeCount == 0 || model.isBusy)
                        Button(L("Discard Changes"), systemImage: "xmark") { model.clearStaged() }
                            .disabled(model.changeCount == 0 || model.isBusy)
                        Button(L("Create Backup"), systemImage: "externaldrive.badge.plus") {
                            Task { await model.backup() }
                        }.disabled(!model.hasDocument || model.isBusy)
                        Button(L("Export Plist"), systemImage: "square.and.arrow.up") { offersExport = true }
                            .disabled(!model.hasDocument || model.isBusy)
                        if model.snapshot?.source == .local && model.snapshot?.ownershipVerified == true {
                            Button(L("Restore Imported Plist"), systemImage: "arrow.uturn.backward") {
                                Task {
                                    importedPlan = await model.previewImportedPlist()
                                    asksImportedRestore = importedPlan != nil
                                }
                            }
                                .disabled(!model.canRestoreImportedPlist)
                        }
                        NavigationLink { SessionLogView() } label: { Label(L("Log"), systemImage: "text.alignleft") }
                        Button(L("Restart Device"), systemImage: "power") { showsRestartHelp = true }
                            .disabled(model.isBusy)
                    } label: {
                        Image(systemName: "ellipsis.circle").accessibilityLabel(L("Actions"))
                    }
                }
            }
            .alert(L("Export this plist?"), isPresented: $offersExport) {
                Button(L("Cancel"), role: .cancel) {}
                Button(L("Export De-identified")) {
                    if let export = model.exportDocumentDeidentified() { actions.share(export) }
                }
                Button(L("Export Full")) {
                    if let export = model.exportDocument() { actions.share(export) }
                }
            } message: {
                Text(L("The full file contains this device's UDID and serial number. Anyone with the file can identify this device. De-identified removes the UDID, serial number and chip ID; the de-identified file cannot be restored."))
            }
            .alert(L("Restore Imported Plist"), isPresented: $asksImportedRestore) {
                Button(L("Cancel"), role: .cancel) {}
                Button(L("Restore"), role: .destructive) {
                    if let (card, preview) = importedPlan {
                        Task { await model.restoreImportedPlist(card, preview: preview) }
                    }
                }
            } message: {
                Text((importedPlan?.1.summary ?? "") + "\n" + L("The current device file will be backed up before restoring. Restart the device afterward."))
            }
            .alert(L("Restart Your Device"), isPresented: $showsRestartHelp) {
                Button(L("OK"), role: .cancel) {}
            } message: {
                Text(L("Some changes need a device restart to take effect. LilaShift cannot restart SpringBoard itself. Please restart your device manually: hold the side button and a volume button, then slide to power off, or use Settings → General → Shut Down."))
            }
    }
}
