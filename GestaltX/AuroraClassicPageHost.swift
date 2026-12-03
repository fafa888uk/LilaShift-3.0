// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

// Link identity is separate from the legacy DashboardV3 section used by
// Classic. A catalog item resolves to its own leaf unless explicitly aliased.
enum AuroraDiagnosticPage: String, Equatable {
    case lilaIntelligence
    case healthScore
    case dependencyAnalyzer
    case faultDiagnosis
    case diagnosticsExpansion
    case deviceDiagnostics
    case structuredLog
    case networkProbe
    case reportLens
    case faultTranslator
    case egressProbe
}

enum AuroraDocumentPageID: String, Equatable {
    case safePatch
    case deviceFingerprint
    case acceptance
    case restoreIntelligence
    case modifiedValues
    case personalization
    case launchArtwork
    case fileBrowser
    case backups
}

enum AuroraOfficialPage: String, Equatable {
    case brightnessWrite
    case intelligenceReport
    case resourceMonitor
    case liveCharts
    case networkCheck
    case plistWorkspace
    case sessionLog
    case walletCardSkin
    case passcodeTheme
    case pairingFile
    case devicePairingGuide
    case notificationSoundCaptureGuide
}

enum AuroraCreativePage: String, Equatable {
    case wallpaperStudio
    case camloMorph
    case camloParallax
    case camloCutout
    case camloParticles
    case camloVideo
    case camloDayNight
    case camloPreview
    case camloInstalled
    case camloXray
}

enum AuroraDestination: Equatable {
    case dashboard(DashboardV3Destination)
    case diagnostic(AuroraDiagnosticPage)
    case document(AuroraDocumentPageID)
    case official(AuroraOfficialPage)
    case creative(AuroraCreativePage)
    case fields, about, networkHub, softwareUpdate, settings, ipaAudit, dvt

    static func resolve(_ id: String) -> Self? {
        let id = LilaFeatureRegistry.canonicalID(id)
        switch id {
        case "classic.fields": return .fields
        case "classic.about": return .about
        case "extra.networkHub": return .networkHub
        case "extra.otaUpdateCenter": return .softwareUpdate
        case "page.appearance": return .settings
        case "page.ipaAudit": return .ipaAudit
        case "page.dvtLocation": return .dvt
        default: break
        }
        if id.hasPrefix("dash."), let dashboard = DashboardV3Destination(rawValue: String(id.dropFirst(5))) {
            return .dashboard(dashboard)
        }
        guard id.hasPrefix("page.") else { return nil }
        let key = String(id.dropFirst(5))
        if let page = AuroraDiagnosticPage(rawValue: key) { return .diagnostic(page) }
        if let page = AuroraDocumentPageID(rawValue: key) { return .document(page) }
        if let page = AuroraOfficialPage(rawValue: key) { return .official(page) }
        if let page = AuroraCreativePage(rawValue: key) { return .creative(page) }
        return nil
    }

    var identifier: String {
        switch self {
        case .dashboard(let page): "overview.\(page.rawValue)"
        case .diagnostic(let page): "diagnostic.\(page.rawValue)"
        case .document(let page): "document.\(page.rawValue)"
        case .official(let page): "official.\(page.rawValue)"
        case .creative(let page): "creative.\(page.rawValue)"
        case .fields: "document.fields"
        case .about: "about"
        case .networkHub: "networkHub"
        case .softwareUpdate: "softwareUpdate"
        case .settings: "settings"
        case .ipaAudit: "ipaAudit"
        case .dvt: "dvt"
        }
    }
}

extension LilaFeature {
    var auroraDestination: AuroraDestination? { AuroraDestination.resolve(id) }
}

/// The only destination renderer for Aurora entry points and detail pages.
struct AuroraFeatureRouteView: View {
    let feature: LilaFeature
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""

    var body: some View {
        if feature.status == .inDevelopment {
            AuroraFeatureDetailView(feature: feature)
        } else if let destination = feature.auroraDestination {
            page(destination)
                .accessibilityIdentifier("aurora-destination.\(destination.identifier)")
                .onAppear {
                    let updated = LilaUsageStore.recordingUse(of: feature.id, in: recentRaw)
                    if updated != recentRaw { recentRaw = updated }
                }
        } else {
            LilaEmptyState(title: AL("Not Available"), message: feature.summary,
                           systemImage: "rectangle.slash")
        }
    }

    @ViewBuilder
    private func page(_ destination: AuroraDestination) -> some View {
        switch destination {
        case .dashboard(let page):
            AuroraClassicPageHost(destination: page)
        case .diagnostic(let tool):
            diagnostic(tool)
        case .document(let tool):
            document(tool)
        case .official(let tool):
            official(tool)
        case .creative(let tool):
            creative(tool)
        case .fields:
            AuroraDocumentSessionPage { _ in FieldsView() }
        case .about:
            AboutView()
        case .networkHub:
            // Keep the protected stack intact: relock must also hide
            // pages pushed inside the network hub.
            NetworkHubProtectedRoot()
        case .softwareUpdate:
            OTAUpdateView()
        case .settings:
            AuroraSettingsView()
        case .ipaAudit:
            // Keep IPA audit standalone, without a wrapping ScrollView.
            IPAAuditView()
        case .dvt:
            DVTLocationPage()
        }
    }

    @ViewBuilder
    private func diagnostic(_ tool: AuroraDiagnosticPage) -> some View {
        switch tool {
        case .deviceDiagnostics: card { DeviceDiagnosticsCard() }
        case .structuredLog: card { StructuredLogView() }
        case .networkProbe: card { NetworkProbeCard() }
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
                    default: EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func document(_ tool: AuroraDocumentPageID) -> some View {
        switch tool {
        case .backups:
            AuroraDocumentSessionPage { actions in BackupsView(share: actions.share) }
        case .fileBrowser:
            AuroraDocumentSessionPage(requiresDocument: true) { _ in
                W6FileBrowserHomeView(osBuild: SystemDeviceIdentitySource().osBuild)
            }
            .navigationTitle(feature.displayName)
        case .launchArtwork:
            AuroraLaunchArtworkPage()
        default:
            AuroraDocumentSessionPage(usesDiagnostics: true) { _ in
                card {
                    switch tool {
                    case .safePatch: SafePatchCard()
                    case .deviceFingerprint: DeviceFingerprintCard()
                    case .acceptance: PostModificationAcceptanceCard()
                    case .restoreIntelligence: RestoreIntelligenceCard()
                    case .modifiedValues: ModifiedValuesCard()
                    case .personalization: PersonalizationCenterCard()
                    default: EmptyView()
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
        case .notificationSoundCaptureGuide: W12PairingGuideView(guide: W12PairingGuide.capture)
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

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content().padding()
        }
        .background(GlassBackground())
        .navigationTitle(feature.displayName)
    }
}

private struct AuroraLaunchArtworkPage: View {
    @StateObject private var customizations = CustomizationModel()
    @StateObject private var catalog = LaunchArtworkCatalogModel()

    var body: some View {
        LaunchArtworkApplicationsView(customizations: customizations, catalog: catalog)
    }
}

private struct AuroraAdvancedToolsView: View {
    let share: (TemporaryExport) -> Void
    @StateObject private var systemSettings = SystemSettingsModel()
    @StateObject private var customizations = CustomizationModel()
    @StateObject private var wallpaperLibrary = WallpaperLibraryModel()
    @StateObject private var launchCatalog = LaunchArtworkCatalogModel()

    var body: some View {
        ToolGroupView(group: .advancedDiagnostics, systemSettings: systemSettings,
                      customizations: customizations, wallpaperLibrary: wallpaperLibrary,
                      launchCatalog: launchCatalog, share: share)
    }
}

private struct AuroraDocumentActions {
    let review: () -> Void
    let share: (TemporaryExport) -> Void
}

/// Per-screen presentations, but a root-owned document and cache. Never
/// re-read on return when a document is already loaded.
private struct AuroraDocumentSessionPage<Content: View>: View {
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics
    @State private var showsChanges = false
    @State private var sharesFile: TemporaryExport?
    @State private var activeExport: TemporaryExport?
    @State private var attemptedRead = false
    let requiresDocument: Bool
    let usesDiagnostics: Bool
    let content: (AuroraDocumentActions) -> Content

    init(requiresDocument: Bool = false, usesDiagnostics: Bool = false,
         @ViewBuilder content: @escaping (AuroraDocumentActions) -> Content) {
        self.requiresDocument = requiresDocument
        self.usesDiagnostics = usesDiagnostics
        self.content = content
    }

    var body: some View {
        Group {
            if requiresDocument && !model.hasDocument {
                ContentUnavailableView(L("No Document Open"), systemImage: "doc.text.magnifyingglass")
            } else {
                content(AuroraDocumentActions(review: { showsChanges = true }, share: presentShare))
            }
        }
        .safeAreaInset(edge: .top) {
            if !model.hasDocument {
                HStack {
                    if model.isBusy {
                        ProgressView().accessibilityLabel(L("Reading device data…"))
                        Text(L("Reading device data…"))
                    } else {
                        Text(L("No Document Open"))
                        Spacer()
                        Button(L("Read MobileGestalt")) {
                            Task { await model.connectForAuroraIfNeeded(showErrorAlert: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .font(.subheadline)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
        .sheet(item: $sharesFile, onDismiss: {
            activeExport?.cleanUp()
            activeExport = nil
        }) { ShareSheet(export: $0) }
        .sheet(isPresented: $showsChanges) {
            ChangeReviewView().environmentObject(model)
        }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.message != nil && !showsChanges },
            set: { if !$0 { model.message = nil } })
        ) {
            Button(L("OK"), role: .cancel) { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
        .task {
            if !attemptedRead {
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
        guard usesDiagnostics else { return }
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
private struct AuroraClassicPageHost: View {
    let destination: DashboardV3Destination

    var body: some View {
        switch destination {
        case .officialTools, .dvtLocation:
            page(AuroraDocumentActions(review: {}, share: { $0.cleanUp() }))
        default:
            AuroraDocumentSessionPage(requiresDocument: destination == .advanced,
                                      usesDiagnostics: true) { actions in
                page(actions)
            }
            .navigationTitle(destination.title)
        }
    }

    // The compositions mirror ContentView.dashboardDestination.
    @ViewBuilder
    private func page(_ actions: AuroraDocumentActions) -> some View {
        switch destination {
        case .unlock:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaUnlockCard { actions.review() }
                    ModifiedValuesCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .aiOnly:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaAIOnlyCard { actions.review() }
                    AppleIntelligenceCheckupCard { actions.review() }
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .siriAIMode:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaSiriAIModeCard { actions.review() }
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .esimRegion:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ChinaESIMRegionCard { actions.review() }
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .diagnostics:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    LilaIntelligenceCard()
                    SmartFaultDiagnosisCard()
                    SystemHealthScoreCard()
                    DependencyAnalyzerCard()
                    DiagnosticsExpansionCard()
                    DeviceDiagnosticsCard()
                    StructuredLogView()
                    NavigationLink {
                        HomeDiagnosticsSectionID.ipaAudit.detailContent
                            .background(GlassBackground())
                            .navigationTitle(HomeDiagnosticsSectionID.ipaAudit.title)
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        GlassCard(cornerRadius: GlassTokens.tileRadius) {
                            GlassCategoryTile(
                                title: HomeDiagnosticsSectionID.ipaAudit.title,
                                detail: HomeDiagnosticsSectionID.ipaAudit.subtitle,
                                symbol: HomeDiagnosticsSectionID.ipaAudit.symbol,
                                tint: .gestaltAccent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                    NetworkProbeCard()
                    W7AppleLensCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .restore:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    RestoreIntelligenceCard()
                    DeviceFingerprintCard()
                    PostModificationAcceptanceCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .presets:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    FeatureCatalogView()
                    PresetCatalogCard()
                    PersonalizationCenterCard()
                    SafePatchCard()
                }
                .padding()
            }
            .background(GlassBackground())
            .navigationTitle(destination.title)
        case .advanced:
            AuroraAdvancedToolsView(share: actions.share)
        case .officialTools:
            OfficialToolsPage()
        case .dvtLocation:
            DVTLocationPage()
        }
    }
}
