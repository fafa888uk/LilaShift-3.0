// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

private struct AutomaticallyReadsAuroraDocumentKey: EnvironmentKey {
    static let defaultValue = true
}

private extension EnvironmentValues {
    var automaticallyReadsAuroraDocument: Bool {
        get { self[AutomaticallyReadsAuroraDocumentKey.self] }
        set { self[AutomaticallyReadsAuroraDocumentKey.self] = newValue }
    }
}

/// Canonical renderer for named tools in the classic and Aurora entry points.
struct AuroraFeatureRouteView: View {
    let feature: LilaFeature
    let presentation: DashboardRoutePresentation
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @State private var recordedFeatureID: String?

    init(feature: LilaFeature, presentation: DashboardRoutePresentation = .aurora) {
        self.feature = feature
        self.presentation = presentation
    }

    var body: some View {
        if feature.status == .inDevelopment {
            AuroraFeatureDetailView(feature: feature)
        } else if let destination = feature.auroraDestination {
            page(destination)
                .environment(\.automaticallyReadsAuroraDocument, presentation == .aurora)
                .accessibilityIdentifier("aurora-destination.\(destination.identifier)")
                .onAppear {
                    guard recordedFeatureID != feature.id else { return }
                    recordedFeatureID = feature.id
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
            if presentation == .aurora {
                AuroraSettingsView()
            } else {
                List {
                    Section { W11AppearanceSettingsRow() } header: { Text("appearance.heading") }
                    Section { LilaAppLanguageSettingsRow() }
                }
                .navigationTitle(String(localized: "App Appearance", table: "W11Appearance"))
            }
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
    @Environment(\.appDocumentSession) private var appSession
    @Environment(\.automaticallyReadsAuroraDocument) private var automaticallyReads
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
            if automaticallyReads && !attemptedRead {
                attemptedRead = true
                if let appSession, appSession.document === model {
                    await appSession.readAutomaticallyIfNeeded()
                } else {
                    await model.connectForAuroraIfNeeded()
                }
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

    private func page(_ actions: AuroraDocumentActions) -> some View {
        SharedDashboardDestination(destination: destination, presentation: .aurora, review: actions.review) {
            AuroraAdvancedToolsView(share: actions.share)
        }
    }
}
