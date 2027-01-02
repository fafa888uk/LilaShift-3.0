// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora: the five-tab root (task book §4) and the pages
// it hosts.
//
// Aurora routes use one typed resolver for direct taps, detail actions and catalog links.
import SafariServices
import SigningEngine
import SwiftUI

@MainActor
struct AuroraRootView: View {
    private let session: AppDocumentSession
    // A passive share URL can relaunch the process; restoring the last
    // tab keeps that handoff from resetting the user's navigation.
    @AppStorage("LilaShift.aurora.selectedTab.v1") private var storedTab = LilaCategory.home.rawValue
    @AppStorage("LilaShift.NetworkHub.pendingRestore.v1") private var pendingNetworkRestore = false
    /// Favorites, decoded once here at the root and handed down
    /// as a set (PERF-AUDIT P2-2): every feature link used to
    /// re-decode and re-canonicalize the raw favorites string in
    /// its own body — a hundred-plus parses per page render.
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    private var favoriteIDSet: Set<String> {
        Set(LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(favoritesRaw)))
    }
    @AppStorage(LilaLanguage.storageKey) private var appLanguage = "system"
    @State private var languageToConfirm: String?
    @State private var bridgeRespringPresented = false
    /// 6.4 cloud backup: after a reinstall, the first launch that
    /// finds a bound device with cloud versions but an empty local
    /// backup library offers the restore once, here at the root.
    @State private var cloudRestoreResult: String?
    @State private var cloudRestoreCandidate: CloudBackupService.RemoteVersion?
    @State private var navigation: AuroraProductNavigation
    @ObservedObject private var document: GestaltManager
    @ObservedObject private var diagnostics: HomeDiagnosticsCache
    /// Per-feature support badges (item 16): computed once at
    /// launch from live device readings, recomputed when the
    /// signing material or channel state changes; every
    /// surface reads states from here and nowhere else.
    @StateObject private var supportCenter: FeatureSupportCenter

    init(session: AppDocumentSession) {
        let suggestion = Bundle.main.bundleIdentifier.flatMap { domain in
            SharedLocalization.migrateLanguage(in: .standard, domain: domain)
        }
        _languageToConfirm = State(initialValue: suggestion)
        self.session = session
        // Restore the network tab at first frame so a share relaunch does
        // not flash/reset navigation; other tabs start on Home.
        let restored = UserDefaults.standard.string(forKey: "LilaShift.aurora.selectedTab.v1")
            .flatMap(LilaCategory.init(rawValue:))
        _navigation = State(initialValue: AuroraProductNavigation(
            selectedTab: restored == .network ? .network : .home))
        _document = ObservedObject(wrappedValue: session.document)
        _diagnostics = ObservedObject(wrappedValue: session.diagnostics)
        _supportCenter = StateObject(wrappedValue: FeatureSupportCenter(
            document: session.document, diagnostics: session.diagnostics))
    }

    var body: some View {
        AuroraProductTabs(navigation: $navigation)
        .environmentObject(supportCenter)
        .environment(\.lilaFavoriteIDs, favoriteIDSet)
        .modifier(AuroraDocumentIntake(model: document, session: session,
                                        selectHome: { navigation.selectedTab = .home },
                                        selectNetwork: {
                                            navigation.openExternalNetwork(.init(featureID: ExternalNetworkRoute.featureID))
                                        },
                                        restoreNavigation: {
                                            // A passive share URL may relaunch the
                                            // process; restore where the user was.
                                            // Ordinary cold launches start on Home.
                                            let tab = LilaCategory(rawValue: storedTab) ?? .home
                                            if tab == .network { pendingNetworkRestore = true }
                                            navigation.selectedTab = tab
                                        }))
        .modifier(UpdateNavigation())
        .modifier(OTAUpdatePrompt())
        .modifier(OTAAnnouncementPopup())
        .modifier(LilaLanguageMigrationPrompt(candidate: $languageToConfirm, selection: $appLanguage))
        .modifier(ResolutionWatchdogPrompt())
        .environment(\.locale, LilaLanguage.locale(for: appLanguage))
        .id(appLanguage)
        .environment(\.sideloadDestination, AuroraToolDestination(id: .sideload) { AnyView(SideloadTrackingView()) })
        .environment(\.wifiDestination, AuroraToolDestination(id: .wifi) { AnyView(WiFiSharingView()) })
        .environment(\.doctorSection, AuroraToolDestination(id: .doctor) { AnyView(DoctorSection()) })
        .environment(\.signingDestination, AuroraToolDestination(id: .signing) { AnyView(SigningView()) })
        .task {
            // Fluency watchdog: observes main-runloop latency
            // only; records stay on this device.
            LilaHangWatchdog.shared.start()
            // A pending custom-resolution confirmation starts
            // its 90-second window on the first launch after the
            // respring; expiry restores the native size.
            ResolutionWatchdogCenter.shared.noteAppLaunched()
            SharedLocalization.mirrorSelection(appLanguage)
            // The due checks are scheduled past the first
            // frame instead of running inside the launch
            // window: the round — the source auto-update's
            // network pass first — used to compete with the
            // first screen for the main actor. One runloop
            // turn lets the frame commit before the round
            // starts; the coordinator's own spacing still
            // coalesces this trigger with the didBecomeActive
            // one below. The cloud-restore candidate check
            // rides along behind the round, as before.
            Task {
                await Task.yield()
                await ForegroundChecksCoordinator.shared.runDueChecks()
                if cloudRestoreCandidate == nil {
                    cloudRestoreCandidate = await CloudBackupAuto.availableRestore()
                }
            }
        }
        .alert(L("Cloud Backup"), isPresented: Binding(get: { cloudRestoreResult != nil },
                                                      set: { if !$0 { cloudRestoreResult = nil } })) {
            Button(L("OK")) { cloudRestoreResult = nil }
        } message: { Text(cloudRestoreResult ?? "") }
        .alert(L("Restore cloud backup?"),
               isPresented: Binding(get: { cloudRestoreCandidate != nil },
                                    set: { if !$0 { cloudRestoreCandidate = nil } }),
               presenting: cloudRestoreCandidate) { candidate in
            Button(L("Restore now")) {
                cloudRestoreCandidate = nil
                Task {
                    do {
                        let report = try await CloudBackupService.restore(version: candidate)
                        cloudRestoreResult = CloudBackupView.restoreMessage(report)
                    } catch { cloudRestoreResult = CloudBackupError.failureReason(for: error) }
                }
            }
            Button(L("Not now"), role: .cancel) { cloudRestoreCandidate = nil }
        } message: { candidate in
            Text(String(format: LilaCopy.localized("找到 %@ 的云备份。恢复将合并备份记录，并恢复包内偏好设置。", "Backup from %@. Restore merges records and restores included preferences."),
                        candidate.date.formatted(date: .abbreviated, time: .shortened)))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            SharedLocalization.invalidateSystemLanguage()
            // Any tab returning to the foreground continues
            // an unfinished auto-restore session; the engine
            // coalesces duplicate triggers.
            AutoRestoreEngine.shared.appBecameActive()
            Task { await ForegroundChecksCoordinator.shared.runDueChecks() }
            // A respring requested from a Control Center control
            // or a Shortcut while this process was not running:
            // the intent left a timestamped flag in the shared
            // App Group defaults (RespringBridge); consume it
            // exactly once and present NeoSpring from the root,
            // since no Facet tool page needs to be open for the
            // request to land.
            if RespringBridge.consumePending() {
                bridgeRespringPresented = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .facetTriggerRespring)) { _ in
            // Same request, delivered in-process: a Shortcut ran
            // the respring intent inside this app process.
            if RespringBridge.consumePending() {
                bridgeRespringPresented = true
            }
        }
        .fullScreenCover(isPresented: $bridgeRespringPresented) {
            NeoSpringView()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            AutoRestoreEngine.shared.scenePhaseChanged(active: false)
        }
        .environmentObject(document)
        .environment(\.appDocumentSession, session)
        .environment(\.homeDiagnosticsCache, diagnostics)
        .modifier(AuroraExternalNetworkIntake { route in
            navigation.openExternalNetwork(route)
        })
        .onChange(of: navigation.selectedTab) { _, tab in storedTab = tab.rawValue }
        .onChange(of: appLanguage) { _, code in SharedLocalization.mirrorSelection(code) }
        // Diagnostics refresh domains (P0-3): each trigger only
        // invalidates the domains its change can affect, and the
        // triggers are debounce-merged below, so a burst of
        // changes (a read finishing, backups reloading, staging
        // edits landing together) runs one pass for the union of
        // the affected domains instead of one full pass each.
        .onChange(of: document.snapshot?.data, initial: true) { _, _ in
            scheduleDiagnosticsRefresh(.all)
        }
        .onChange(of: document.backups) { _, _ in
            scheduleDiagnosticsRefresh([.backups, .simulationAndHealth])
        }
        .onChange(of: document.changeCount) { _, _ in
            scheduleDiagnosticsRefresh([.historyAndFingerprint, .simulationAndHealth])
        }
        .onChange(of: document.working != nil) { _, _ in
            scheduleDiagnosticsRefresh([.backups, .simulationAndHealth])
        }
    }

    /// Debounce window for diagnostics triggers: a new trigger
    /// restarts the window and unions its domains into the
    /// pending set; when the window closes, one refresh runs for
    /// the union. The cache's own latest-request coalescing stays
    /// as the second line of defence for slower passes.
    private static let diagnosticsDebounce: Duration = .milliseconds(250)
    @State private var diagnosticsDebounceTask: Task<Void, Never>?
    @State private var pendingDiagnosticDomains: HomeDiagnosticsCache.RefreshDomains = []

    private func scheduleDiagnosticsRefresh(_ domains: HomeDiagnosticsCache.RefreshDomains) {
        pendingDiagnosticDomains.formUnion(domains)
        diagnosticsDebounceTask?.cancel()
        diagnosticsDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: Self.diagnosticsDebounce)
            guard !Task.isCancelled else { return }
            let domains = pendingDiagnosticDomains
            pendingDiagnosticDomains = []
            refreshDiagnostics(domains: domains)
        }
    }

    private func refreshDiagnostics(domains: HomeDiagnosticsCache.RefreshDomains = .all) {
        diagnostics.refresh(
            snapshot: document.snapshot, working: document.working, backups: document.backups,
            monitorRows: document.monitorRows, monitorSentinel: document.monitorSentinel,
            readAt: document.lastReadAt ?? document.monitorReadAt,
            domains: domains)
    }
}

struct AuroraCatalogRoute: Hashable {
    let featureID: String
    var presetQuery: String = ""
}

/// Pass feedback through TabView, then present it INSIDE the selected
/// tab's native safe area. A root overlay sees only the home indicator.
struct AuroraTabFeedback {
    let message: Binding<String?>
    let blocked: Bool
    let cancelRead: (() -> Void)?
}

private struct AuroraTabFeedbackKey: EnvironmentKey {
    static let defaultValue: AuroraTabFeedback? = nil
}

extension EnvironmentValues {
    var auroraTabFeedback: AuroraTabFeedback? {
        get { self[AuroraTabFeedbackKey.self] }
        set { self[AuroraTabFeedbackKey.self] = newValue }
    }
}

private struct AuroraTabInsets: ViewModifier {
    let selected: Bool
    @Environment(\.auroraTabFeedback) private var feedback

    func body(content: Content) -> some View {
        content
            .lilaMessageToast(message: feedback?.message ?? .constant(nil),
                              blocked: !selected || feedback?.blocked != false || feedback?.cancelRead != nil)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selected, feedback?.blocked == false, let cancel = feedback?.cancelRead {
                    HStack {
                        ProgressView()
                        Text(AL("Cache Read In Progress")).font(.subheadline)
                        Spacer()
                        Button(AL("Cancel"), action: cancel)
                            .frame(minHeight: LilaSpacing.minTapTarget)
                    }
                    .padding(.horizontal)
                    .background(.regularMaterial)
                }
            }
    }
}

/// Navigation and UI state are independent of document-session lifetime.
/// The same tab tree can be hosted in the simulator with fixed readings.
struct AuroraProductTabs: View {
    @Binding var navigation: AuroraProductNavigation
    let homeInputs: AuroraHomeSnapshotInputs?
    @AppStorage(LilaThemeMode.storageKey) private var savedTheme = LilaThemeMode.defaultMode.rawValue
    @AppStorage(LilaThemeMode.customAccentStorageKey) private var savedAccent = ""
    private var theme: LilaTheme {
        LilaTheme(mode: .stored(savedTheme), customAccentHex: savedAccent)
    }

    init(navigation: Binding<AuroraProductNavigation>, homeInputs: AuroraHomeSnapshotInputs? = nil) {
        _navigation = navigation
        self.homeInputs = homeInputs
    }

    var body: some View {
        // Native floating glass capsule tab bar (iOS 26 system
        // chrome): tinted selected glyph + label over the glass,
        // content scrolls beneath it. A custom bar would have to
        // re-create selection, badges and accessibility.
        TabView(selection: $navigation.selectedTab) {
            stack(tab: .home) {
                AuroraHomeView(snapshotInputs: homeInputs, selectCategory: { category in
                    if category == .tools { navigation.openAllTools() }
                    else { navigation.selectCategory(category) }
                })
            }
            .tabItem { Label(LilaCategory.home.title, systemImage: LilaCategory.home.systemImage) }
            .tag(LilaCategory.home)

            stack(tab: .tools) { AuroraToolsView().accessibilityIdentifier("aurora-screen-tools") }
                .id(navigation.toolsRootRequest)
            .tabItem { Label(LilaCategory.tools.title, systemImage: LilaCategory.tools.systemImage) }
            .tag(LilaCategory.tools)

            NetworkHubProtectedRoot(rootRequest: navigation.networkRootRequest,
                                    isSelected: navigation.selectedTab == .network)
                .environment(\.usesAuroraCatalogRoutes, false)
                .modifier(AuroraTabInsets(selected: navigation.selectedTab == .network))
            .tabItem { Label(LilaCategory.network.title, systemImage: LilaCategory.network.systemImage) }
            .tag(LilaCategory.network)

            stack(tab: .studio) { LilaCreationStudioView().accessibilityIdentifier("aurora-screen-studio") }
            .tabItem { Label(LilaCategory.studio.title, systemImage: LilaCategory.studio.systemImage) }
            .tag(LilaCategory.studio)

            stack(tab: .profile) { AuroraProfileView().accessibilityIdentifier("aurora-screen-profile") }
            .tabItem { Label(LilaCategory.profile.title, systemImage: LilaCategory.profile.systemImage) }
            .tag(LilaCategory.profile)
        }
        .tabBarMinimizeBehavior(.never)
        .onChange(of: navigation.selectedTab) { _, _ in LilaHaptics.selection() }
        .environment(\.usesAuroraCatalogRoutes, true)
        .environment(\.auroraOpenNetworkHub, {
            navigation.openExternalNetwork(.init(featureID: ExternalNetworkRoute.featureID))
        })
        .environment(\.auroraSelectCategory, { category in
            navigation.selectCategory(category)
        })
        .environment(\.lilaTheme, theme)
        .background(NativeDesign.canvas)
        .scrollContentBackground(.hidden)
        .tint(theme.accent)
        // Set the window preference (not just a SwiftUI environment value)
        // so navigation, presentations and UIKit colors all follow suit.
        .preferredColorScheme(theme.mode.preferredScheme)
    }

    private func stack<Content: View>(tab: LilaCategory, @ViewBuilder content: () -> Content) -> some View {
        let request = navigation.toolsRootRequest
        let path = Binding(
            get: { navigation.trail(for: tab) },
            set: { navigation.replaceVisibleTrail($0, for: tab, toolsRequest: request) }
        )
        return NavigationStack(path: path) {
            content()
                .background {
                    // Home and Tools paint their own opaque brand canvas.
                    if tab != .home && tab != .tools { LilaAuroraBackground() }
                }
                .navigationDestination(for: AuroraCatalogRoute.self) { route in
                    destination(for: route)
                        .lilaPageBackground()
                }
        }
        .contentMargins(.bottom, NativeDesign.panelGap, for: .scrollContent)
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .modifier(AuroraTabInsets(selected: navigation.selectedTab == tab))
    }

    @Environment(\.signingDestination) private var signingDestination
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""

    @ViewBuilder
    private func destination(for route: AuroraCatalogRoute) -> some View {
        if route.featureID == AuroraHomeCore.signingID, let signingDestination {
            signingDestination()
                .accessibilityIdentifier("aurora-destination.signing")
                .onAppear {
                    // Deferred past the push transition, same
                    // as AuroraFeatureRouteView: a synchronous
                    // @AppStorage write here republishes to all
                    // observers mid-transition and hitches the
                    // edge-swipe back animation.
                    Task { @MainActor in
                        await Task.yield()
                        let updated = LilaUsageStore.recordingUse(
                            of: AuroraHomeCore.signingID, in: recentRaw)
                        if updated != recentRaw { recentRaw = updated }
                    }
                }
        } else if let feature = LilaFeatureRegistry.feature(id: route.featureID) {
            AuroraFeatureRouteView(feature: feature)
                .environment(\.initialPresetQuery, route.presetQuery)
        } else {
            ContentUnavailableView(L("Not Available"), systemImage: "rectangle.slash")
        }
    }
}

private struct AuroraOpenNetworkHubKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    var auroraOpenNetworkHub: (@MainActor () -> Void)? {
        get { self[AuroraOpenNetworkHubKey.self] }
        set { self[AuroraOpenNetworkHubKey.self] = newValue }
    }
}

/// Cross-tab jump offered to pushed pages (for example the
/// Beautify Centre's wallpaper row, whose destination is the
/// Create tab itself, not a page inside the current stack).
/// Provided by `AuroraProductTabs`; nil outside it, where
/// callers fall back to an in-stack route.
private struct AuroraSelectCategoryKey: EnvironmentKey {
    static let defaultValue: (@MainActor (LilaCategory) -> Void)? = nil
}

extension EnvironmentValues {
    var auroraSelectCategory: (@MainActor (LilaCategory) -> Void)? {
        get { self[AuroraSelectCategoryKey.self] }
        set { self[AuroraSelectCategoryKey.self] = newValue }
    }
}

private struct AuroraCatalogRoutesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var usesAuroraCatalogRoutes: Bool {
        get { self[AuroraCatalogRoutesKey.self] }
        set { self[AuroraCatalogRoutesKey.self] = newValue }
    }
}

// MARK: - Feature detail

/// The page-level decoded favorites set (PERF-AUDIT P2-2),
/// provided by `AuroraRootView`; links only test membership.
private struct LilaFavoriteIDsKey: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

extension EnvironmentValues {
    var lilaFavoriteIDs: Set<String> {
        get { self[LilaFavoriteIDsKey.self] }
        set { self[LilaFavoriteIDsKey.self] = newValue }
    }
}

/// A feature link that opens the feature page directly (no detail step in
/// between). Long-press offers favorites and the detail page.
struct AuroraFeatureLink<Content: View>: View {
    let feature: LilaFeature
    /// Press feedback for the label: cards settle, rows inside
    /// a panel wash. Applied here, inside the link, because an
    /// outer `.buttonStyle` cannot reach the button this view
    /// builds.
    var pressKind: LilaPressKind = .card
    @ViewBuilder var label: () -> Content

    @Environment(\.usesAuroraCatalogRoutes) private var usesAuroraRoutes
    @Environment(\.auroraOpenNetworkHub) private var openNetworkHub
    @Environment(\.signingDestination) private var signingDestination
    @Environment(\.lilaFavoriteIDs) private var favoriteIDs
    /// Kept for the toggle action only; the displayed state
    /// reads the page-level set above.
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""

    private var isFavorite: Bool {
        favoriteIDs.contains(feature.id)
    }

    var body: some View { link }

    private var link: some View {
        Group {
            if feature.auroraDestination == .networkHub, let openNetworkHub {
                Button(action: { openNetworkHub() }, label: label)
            } else if feature.id == AuroraHomeCore.signingID, !usesAuroraRoutes,
                      let signingDestination {
                NavigationLink { signingDestination() } label: { label() }
            } else if usesAuroraRoutes, let match = feature.presetMatch {
                NavigationLink(value: AuroraCatalogRoute(featureID: feature.id, presetQuery: match.query)) { label() }
            } else if usesAuroraRoutes {
                NavigationLink(value: AuroraCatalogRoute(featureID: feature.id)) { label() }
            } else {
                NavigationLink {
                    AuroraFeatureRouteView(feature: feature)
                        .environment(\.initialPresetQuery, feature.presetMatch?.query ?? "")
                } label: { label() }
            }
        }
        .lilaPressStyle(pressKind)
        .contextMenu {
            Button {
                favoritesRaw = LilaUsageStore.togglingFavorite(feature.id, in: favoritesRaw)
            } label: {
                Label(isFavorite ? AL("Remove from Favorites") : AL("Add to Favorites"),
                      systemImage: isFavorite ? "star.slash" : "star")
            }
            NavigationLink {
                AuroraFeatureDetailView(feature: feature)
            } label: {
                Label(AL("Details"), systemImage: "info.circle")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


/// The registry detail page: what the feature is, its honest
/// status, risk and compatibility, and the way into the real page.
/// Opening a feature records it in Recent (task book §5).
struct AuroraFeatureDetailView: View {
    let feature: LilaFeature

    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @State private var toast: LilaToast?
    @Environment(\.auroraOpenNetworkHub) private var openNetworkHub
    @Environment(\.signingDestination) private var signingDestination

    private var isFavorite: Bool {
        LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(favoritesRaw)).contains(feature.id)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        HStack(spacing: LilaSpacing.medium) {
                            LilaFeatureGlyph(symbol: feature.systemImage)
                            Text(feature.displayName)
                                .font(LilaTypography.brandTitle)
                        }
                        Text(feature.summary)
                            .font(LilaTypography.body)
                            .foregroundStyle(LilaColors.muted)
                        VStack(alignment: .leading, spacing: LilaSpacing.small) {
                            FeatureResultLabel(feature: feature, showUnknown: true)
                            Label(feature.risk.title, systemImage: "exclamationmark.shield")
                                .font(.subheadline)
                                .foregroundStyle(feature.risk.color)
                        }
                        Text(feature.compatibility ?? LilaCopy.localized(
                            "实际可用性取决于当前设备、系统版本和已授予的权限。打开后查看具体条件。",
                            "Availability depends on your device, system version and permissions. Open the tool to check its requirements."))
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                    }
                }

                if feature.status == .inDevelopment {
                    LilaGlassCard {
                        Label(AL("This feature is in development and is not available in this build yet."),
                              systemImage: "hammer")
                            .font(LilaTypography.body)
                            .foregroundStyle(LilaColors.muted)
                    }
                } else if feature.auroraDestination == .networkHub, let openNetworkHub {
                    Button {
                        openNetworkHub()
                    } label: {
                        Text(AL("Open Feature"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                } else if feature.id == AuroraHomeCore.signingID, let signingDestination {
                    NavigationLink {
                        signingDestination()
                    } label: {
                        Text(AL("Open Feature"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                } else if feature.auroraDestination != nil {
                    NavigationLink {
                        AuroraFeatureRouteView(feature: feature)
                    } label: {
                        Text(AL("Open Feature"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                } else {
                    LilaEmptyState(title: L("Not Available"), message: feature.summary,
                                   systemImage: "rectangle.slash")
                }

                Button {
                    let wasFavorite = isFavorite
                    favoritesRaw = LilaUsageStore.togglingFavorite(feature.id, in: favoritesRaw)
                    toast = .success(wasFavorite ? AL("Removed from Favorites") : AL("Added to Favorites"))
                } label: {
                    Label(isFavorite ? AL("Remove from Favorites") : AL("Add to Favorites"),
                          systemImage: isFavorite ? "star.fill" : "star")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LilaAuroraSecondaryButtonStyle())
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .background(LilaAuroraBackground())
        .navigationTitle(feature.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: LilaSpacing.small) {
            if let toast {
                LilaToastView(toast: toast)
                    .padding(.horizontal, LilaSpacing.medium)
                    .padding(.bottom, LilaSpacing.small)
                    .transition(LilaAnimation.fade)
            }
        }
        .task(id: toast?.message) {
            guard toast != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                toast = nil
            } catch { /* Navigation or a newer message cancels this timer. */ }
        }
        .onDisappear { toast = nil }
    }
}

// MARK: - Profile

/// All document and product routes still resolve through the registry.
struct AuroraToolDestination: Equatable, Sendable {
    enum ID: Sendable, Equatable { case sideload, wifi, doctor, signing }
    let id: ID
    let build: @MainActor @Sendable () -> AnyView
    static func == (left: Self, right: Self) -> Bool { left.id == right.id }
    @MainActor func callAsFunction() -> AnyView { build() }
}

extension EnvironmentValues {
    @Entry var sideloadDestination: AuroraToolDestination? = nil
    @Entry var wifiDestination: AuroraToolDestination? = nil
    @Entry var doctorSection: AuroraToolDestination? = nil
    @Entry var signingDestination: AuroraToolDestination? = nil
}

/// In-app browser for the one website tutorial (next-release
/// item 8): the app ships no bundled tutorials any more, and the
/// Profile row below presents the official tutorial page in a
/// Safari view controller instead of leaving the app. No existing
/// in-app web wrapper existed in the repo (external links use
/// `Link(destination:)`), so this is the minimal standard wrapper.
struct LilaSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController,
                                  context: Context) {}
}

struct AuroraProfileView: View {
    @Environment(\.signingDestination) private var signingDestination
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showingTutorial = false
    @ObservedObject private var signing = SigningCenter.shared

    private var versionLine: String {
        let version = AL("Version") + " " + GestaltBrand.versionLabel
        guard !signing.overviewStale, let variant = signing.overview.displayVariant else { return version }
        return version + (variant == .full ? " · Full" : " · Free")
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: LilaSpacing.medium) {
                    if !textSize.isAccessibilitySize {
                        BrandMark(size: 60).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                        Text(verbatim: GestaltBrand.productTitle)
                            .font(LilaTypography.brandTitle)
                            .foregroundStyle(LilaColors.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("aurora-profile-brand")
                        Text(versionLine)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, LilaSpacing.small)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                Button {
                    showingTutorial = true
                } label: {
                    Label(LilaCopy.localized("使用教程", "Tutorials"), systemImage: "book")
                }
                .accessibilityIdentifier("aurora-profile-tutorials")
                catalogRow("page.deviceDiagnostics", title: LilaCopy.localized("设备详情", "Device Details"))
                catalogRow("extra.otaUpdateCenter")
                if let signingDestination {
                    NavigationLink { signingDestination() } label: {
                        Label(LilaCopy.localized("应用签名与续签", "Signing & Renewal"), systemImage: "signature")
                    }
                    .accessibilityIdentifier("aurora-signing")
                }
                catalogRow("page.appearance", title: LilaCopy.localized("外观与偏好", "Appearance & Preferences"))
            } header: {
                Text(LilaCopy.localized("设备与应用", "Device & app"))
            }

            Section {
                NavigationLink {
                    LilaPreferencesBackupView()
                } label: {
                    Label(LilaCopy.localized("偏好备份与恢复", "Back Up & Restore Preferences"), systemImage: "tray.and.arrow.down")
                }
                .accessibilityIdentifier("aurora-profile-preferences-backup")
                catalogRow("page.backups", title: LilaCopy.localized("配置备份", "Configuration Backups"))
                catalogRow("page.modifiedValues")
                catalogRow("dash.presets")
            } header: {
                Text(LilaCopy.localized("备份与记录", "Backups & activity"))
            }

            Section {
                catalogRow("page.restoreIntelligence")
                catalogRow("dash.restore")
                if let feature = LilaFeatureRegistry.feature(id: "page.oneClickRestore") {
                    AuroraFeatureLink(feature: feature) {
                        Label(feature.displayName, systemImage: feature.systemImage)
                    }
                    .accessibilityIdentifier("aurora-profile-one-click-restore")
                }
            } header: {
                Text(LilaCopy.localized("恢复选项", "Restore options"))
            } footer: {
                Text(LilaCopy.localized("恢复前请核对备份与修改记录，可恢复的项目以检测结果为准。",
                                        "Review backups and changes first. Available items depend on the restore check."))
            }

            Section {
                NavigationLink { LilaShiftPrivacyView().lilaPageBackground() } label: {
                    Label(AL("Privacy Notice"), systemImage: "hand.raised")
                }
                catalogRow("classic.about")
                NavigationLink { OpenSourceLegalView().lilaPageBackground() } label: {
                    Label(LilaCopy.localized("开源许可", "Open Source Licenses"), systemImage: "doc.text")
                }
            }

            Section(AL("Community")) {
                Link(destination: GestaltBrand.lilashift) {
                    Label(AL("GitHub Repository"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: GestaltBrand.updates) {
                    Label(AL("Telegram Updates Channel"), systemImage: "paperplane.fill")
                }
            }
        }
        // Rows take the shared opaque glass surface, like the
        // sibling list pages one tap away (Preferences Backup uses
        // the same token); the default system row fill reads as a
        // foreign gray on the brand canvas. The brand header row
        // above keeps its explicit clear background.
        .listRowBackground(LilaColors.surface)
        .lilaContentWidth()
        .lilaRefreshRateHint()
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .navigationTitle(LilaCategory.profile.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingTutorial) {
            LilaSafariView(url: GestaltBrand.tutorial)
                .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func catalogRow(_ id: String, title: String? = nil) -> some View {
        if let feature = LilaFeatureRegistry.feature(id: id) {
            AuroraFeatureLink(feature: feature) {
                Label(title ?? feature.displayName, systemImage: feature.systemImage)
            }
            .accessibilityIdentifier("aurora-profile-link.\(feature.id)")
        } else {
            // A registry miss must not silently swallow the
            // row: the profile page would lose an entry with
            // no trace. Show the gap and log the id.
            Label(title ?? id, systemImage: "questionmark.square.dashed")
                .foregroundStyle(LilaColors.muted)
                .onAppear {
                    FacetLog.shared.append("[profile] catalogRow: no feature registered for id \(id)")
                }
        }
    }
}

/// The one Aurora settings destination shared by Home, Profile and search.
struct AuroraSettingsView: View {
    @AppStorage(LilaThemeMode.storageKey) private var savedTheme = LilaThemeMode.defaultMode.rawValue
    @Environment(\.dynamicTypeSize) private var typeSize

    private var appearancePicker: some View {
        Picker(AL("Theme"), selection: Binding(
            get: { LilaThemeMode.stored(savedTheme).appearanceChoice },
            set: { savedTheme = $0.rawValue }
        )) {
            ForEach(LilaThemeMode.appearanceChoices) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .accessibilityIdentifier("aurora-appearance")
    }

    @AppStorage(LilaUsageStore.professionalModeKey) private var professionalMode = false

    var body: some View {
        List {
            Section {
                if typeSize >= .xxLarge {
                    appearancePicker.pickerStyle(.menu)
                } else {
                    appearancePicker.pickerStyle(.segmented)
                }
                Toggle(AL("Professional Mode"), isOn: $professionalMode)
            } header: {
                Text(AL("Appearance & Mode"))
            }
            Section {
                NavigationLink {
                    AuroraHomeCustomization()
                } label: {
                    Label(AL("Customize Quick Actions"), systemImage: "square.grid.2x2")
                }
                if let feature = LilaFeatureRegistry.feature(id: "page.personalization") {
                    AuroraFeatureLink(feature: feature) {
                        Label(feature.displayName, systemImage: feature.systemImage)
                    }
                    .accessibilityIdentifier("aurora-settings-tool-sorting")
                }
                NavigationLink {
                    LilaPreferencesBackupView()
                } label: {
                    Label(LilaCopy.localized("偏好备份与恢复", "Back Up & Restore Preferences"), systemImage: "tray.and.arrow.down")
                }
                LilaAppLanguageSettingsRow()
            }
            LilaMotionSettings()
        }
        .background(LilaAuroraBackground())
        .scrollContentBackground(.hidden)
        .navigationTitle(AL("Settings"))
    }
}

struct AuroraHomeCustomization: View {
    @AppStorage(LilaUsageStore.gridKey) private var enabled = LilaUsageStore.defaultGridEnabled
    @AppStorage(LilaUsageStore.shortcutsKey) private var raw = LilaUsageStore.recommended
    @AppStorage(LilaUsageStore.toolsOrderKey) private var toolOrder = ""
    @AppStorage(LilaUsageStore.recentKey) private var recent = ""
    @State private var query = ""
    @State private var searchResults: [LilaFeature] = []
    @State private var completedRequest: LilaSearchRequest?
    @State private var confirmingClear = false
    @State private var confirmingReset = false

    private var chosen: [LilaFeature] { LilaUsageStore.shortcuts(raw) }
    private var ids: [String] { chosen.map(\.id) }
    private func available(_ request: LilaSearchRequest) -> [LilaFeature] {
        let selected = Set(ids)
        let candidates = request.query.isEmpty ? LilaToolDirectory.ordered(toolOrder) : searchResults
        return candidates.filter {
            !selected.contains($0.id) && $0.status != .inDevelopment
                && $0.auroraDestination != nil
                && !AuroraHomeCore.commonIDs.contains($0.id)
        }
    }

    var body: some View {
        let request = LilaSearchRequest(query, order: toolOrder)
        List {
            Section {
                Toggle(AL("Use Quick Actions Grid"), isOn: $enabled)
                Button(AL("Reset Quick Actions")) { confirmingReset = true }
                    .confirmationDialog(AL("Reset Quick Actions"), isPresented: $confirmingReset, titleVisibility: .visible) {
                        Button(AL("Reset Quick Actions"), role: .destructive) {
                            enabled = true
                            raw = LilaUsageStore.recommended
                        }
                    } message: {
                        Text(LilaCopy.localized("当前的排列将由默认的四个快捷入口替换。", "The four default shortcuts will replace this arrangement."))
                    }
                Button(AL("Clear Recent Items"), role: .destructive) { confirmingClear = true }
                    .disabled(recent.isEmpty)
                    .confirmationDialog(AL("Clear Recent Items"), isPresented: $confirmingClear, titleVisibility: .visible) {
                        Button(AL("Clear Recent Items"), role: .destructive) { recent = "" }
                    }
            }
            if enabled {
                Section(AL("Quick Actions") + " · \(chosen.count)/4") {
                    ForEach(chosen) { feature in
                        Label(feature.displayName, systemImage: feature.systemImage)
                    }
                    .onMove { source, target in
                        var list = ids
                        list.move(fromOffsets: source, toOffset: target)
                        raw = LilaUsageStore.encode(list)
                    }
                    .onDelete { offsets in
                        var list = ids
                        list.remove(atOffsets: offsets)
                        raw = LilaUsageStore.encode(list)
                    }
                }
                if chosen.count < 4 {
                    Section(AL("All Categories")) {
                        if !request.query.isEmpty && completedRequest != request {
                        ProgressView().accessibilityLabel(AL("Search Features"))
                    }
                    ForEach(request.query.isEmpty || completedRequest == request ? available(request) : []) { feature in
                            Button {
                                raw = LilaUsageStore.encode(Array((ids + [feature.id]).prefix(4)))
                            } label: {
                                Label(feature.displayName, systemImage: feature.systemImage)
                            }
                        }
                    }
                }
            }
        }
        .lilaPageBackground()
        .lilaRefreshRateHint()
        .task(id: request) {
            guard let matches = await request.matches({ query, order in
                LilaToolDirectory.search(query, order: order)
            }), !Task.isCancelled else { return }
            if searchResults != matches { searchResults = matches }
            completedRequest = request.query.isEmpty ? nil : request
        }
        .searchable(text: $query, prompt: AL("Search Features"))
        .navigationTitle(AL("Customize Quick Actions"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if enabled { EditButton() }
            }
        }
    }
}
