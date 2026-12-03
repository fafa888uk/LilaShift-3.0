// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora: the five-tab root (task book §4) and the pages
// it hosts.
//
// Aurora routes use one typed resolver for direct taps, detail actions and catalog links.
import SwiftUI

/// The Aurora on/off switch shared by GestaltXApp, the Aurora
/// profile page and the classic About page.
enum LilaAuroraSwitch {
    static let storageKey = "LilaShift.aurora.enabled.v1"
}

struct AuroraRootView: View {
    @AppStorage(LilaThemeMode.storageKey) private var themeModeRaw = LilaThemeMode.defaultMode.rawValue
    @AppStorage(LilaThemeMode.customAccentStorageKey) private var customAccentHex = "#A78BFA"
    @State private var selectedTab: LilaCategory = .home
    @StateObject private var localDocument = GestaltManager()
    @StateObject private var localDiagnostics = HomeDiagnosticsCache()
    @Environment(\.appDocumentSession) private var session
    @State private var networkPath = NavigationPath()
    @State private var lastIntakeRoute: AuroraCatalogRoute?
    @State private var lastIntakePathCount = 0

    /// The session's instances when the app provides one; otherwise
    /// this root's own local instances (tests, previews, and any
    /// host without GestaltXApp). Both roots see the same session
    /// in production, so staged documents survive interface switches.
    private var document: GestaltManager { session?.document ?? localDocument }
    private var diagnostics: HomeDiagnosticsCache { session?.diagnostics ?? localDiagnostics }

    private var theme: LilaTheme {
        LilaTheme(mode: LilaThemeMode.stored(themeModeRaw), customAccentHex: customAccentHex)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            stack { AuroraHomeView() }
            .tabItem { Label(LilaCategory.home.title, systemImage: LilaCategory.home.systemImage) }
            .tag(LilaCategory.home)

            stack { AuroraCategoryView(category: .tools) }
            .tabItem { Label(LilaCategory.tools.title, systemImage: LilaCategory.tools.systemImage) }
            .tag(LilaCategory.tools)

            stack(path: $networkPath) { AuroraCategoryView(category: .network) }
            .tabItem { Label(LilaCategory.network.title, systemImage: LilaCategory.network.systemImage) }
            .tag(LilaCategory.network)

            stack { AuroraCategoryView(category: .studio) }
            .tabItem { Label(LilaCategory.studio.title, systemImage: LilaCategory.studio.systemImage) }
            .tag(LilaCategory.studio)

            stack { AuroraProfileView() }
            .tabItem { Label(LilaCategory.profile.title, systemImage: LilaCategory.profile.systemImage) }
            .tag(LilaCategory.profile)
        }
        .environmentObject(document)
        .environment(\.homeDiagnosticsCache, diagnostics)
        .environment(\.usesAuroraCatalogRoutes, true)
        .environment(\.lilaTheme, theme)
        .preferredColorScheme(theme.mode.preferredScheme)
        .tint(theme.accent)
        .modifier(AuroraExternalNetworkIntake { route in
            openExternalNetworkRoute(route)
        })
    }

    /// External intake (shortcut / share URL): select the network
    /// tab and push the protected hub route onto its existing
    /// stack. Never a second stack, never an unprotected page,
    /// and no duplicate push while that route is still on top.
    private func openExternalNetworkRoute(_ route: AuroraCatalogRoute) {
        selectedTab = .network
        if lastIntakeRoute == route, networkPath.count == lastIntakePathCount { return }
        networkPath.append(route)
        lastIntakeRoute = route
        lastIntakePathCount = networkPath.count
    }

    private func stack<Content: View>(path: Binding<NavigationPath>? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        Group {
            if let path {
                NavigationStack(path: path) {
                    content().navigationDestination(for: AuroraCatalogRoute.self) { route in
                        destination(for: route)
                    }
                }
            } else {
                NavigationStack {
                    content().navigationDestination(for: AuroraCatalogRoute.self) { route in
                        destination(for: route)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func destination(for route: AuroraCatalogRoute) -> some View {
        if let feature = LilaFeatureRegistry.feature(id: route.featureID) {
            AuroraFeatureRouteView(feature: feature)
        }
    }
}

struct AuroraCatalogRoute: Hashable {
    let featureID: String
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

// MARK: - Category page

/// One top-level category: its registered features as design-system
/// cards, with registry search. In professional mode the raw route
/// ids are shown under each feature (task book §13); both modes
/// share this one implementation and the same registry data.
struct AuroraCategoryView: View {
    let category: LilaCategory

    @AppStorage(LilaUsageStore.professionalModeKey) private var professionalMode = false
    @State private var searchText = ""
    @StateObject private var searchDebouncer = SearchDebouncer()
    @State private var appliedSearch = ""
    @State private var searchMatches: [LilaFeature] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                let key = LilaFeatureRegistry.searchKey(searchText)
                let results = key.isEmpty ? LilaFeatureRegistry.features(in: category) : searchMatches
                if !key.isEmpty && key != appliedSearch {
                    ProgressView().accessibilityLabel(AL("Search Features"))
                } else if results.isEmpty {
                    LilaEmptyState(title: AL("No Results"),
                                   message: AL("No feature matches your search."),
                                   systemImage: "magnifyingglass")
                } else {
                    ForEach(results) { feature in
                        AuroraFeatureLink(feature: feature) {
                            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                                LilaFeatureCard(feature: feature)
                                if professionalMode {
                                    Text(verbatim: feature.id + " · " + (feature.auroraDestination?.identifier ?? "—"))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .padding(.leading, LilaSpacing.small)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(LilaSpacing.large)
        }
        .background(LilaAuroraBackground())
        .navigationTitle(category.title)
        .safeAreaInset(edge: .top) {
            LilaSearchBar(text: $searchText, prompt: AL("Search Features"))
                .padding(.horizontal, LilaSpacing.large)
                .padding(.vertical, LilaSpacing.small)
        }
        .onChange(of: searchText) { _, value in
            searchDebouncer.submit(LilaFeatureRegistry.searchKey(value))
        }
        .onReceive(searchDebouncer.$debounced) { query in
            searchMatches = query.isEmpty ? [] : LilaFeatureRegistry.search(query, category: category)
            appliedSearch = query
        }
    }
}

// MARK: - Feature detail

/// A feature link that opens the feature page directly (no detail step in
/// between). Long-press offers favorites and the detail page.
struct AuroraFeatureLink<Content: View>: View {
    let feature: LilaFeature
    @ViewBuilder var label: () -> Content

    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""

    private var isFavorite: Bool {
        LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(favoritesRaw)).contains(feature.id)
    }

    var body: some View {
        NavigationLink {
            AuroraFeatureRouteView(feature: feature)
        } label: {
            label()
        }
        .buttonStyle(.plain)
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
    }
}


/// The registry detail page: what the feature is, its honest
/// status, risk and compatibility, and the way into the real page.
/// Opening a feature records it in Recent (task book §5).
struct AuroraFeatureDetailView: View {
    let feature: LilaFeature

    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @State private var toast: LilaToast?

    private var isFavorite: Bool {
        LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(favoritesRaw)).contains(feature.id)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                        HStack(spacing: LilaSpacing.medium) {
                            Image(systemName: feature.systemImage)
                                .font(.title2)
                                .foregroundStyle(LilaColors.brand)
                            Text(feature.displayName)
                                .font(LilaTypography.brandTitle)
                        }
                        Text(feature.summary)
                            .font(LilaTypography.body)
                            .foregroundStyle(.secondary)
                        HStack(spacing: LilaSpacing.small) {
                            LilaStatusBadge(status: feature.status)
                            Label(feature.risk.title, systemImage: "exclamationmark.shield")
                                .font(LilaTypography.caption.weight(.semibold))
                                .foregroundStyle(feature.risk.color)
                        }
                        if let compatibility = feature.compatibility {
                            Text(compatibility)
                                .font(LilaTypography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if feature.status == .inDevelopment {
                    LilaGlassCard {
                        Label(AL("This feature is in development and is not available in this build yet."),
                              systemImage: "hammer")
                            .font(LilaTypography.body)
                            .foregroundStyle(.secondary)
                    }
                } else if feature.auroraDestination != nil {
                    NavigationLink {
                        AuroraFeatureRouteView(feature: feature)
                    } label: {
                        Text(AL("Open Feature"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                } else {
                    LilaEmptyState(title: AL("Not Available"), message: feature.summary,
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
        }
        .background(LilaAuroraBackground())
        .navigationTitle(feature.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if let toast {
                LilaToastView(toast: toast)
                    .padding(.bottom, LilaSpacing.large)
                    .transition(LilaAnimation.fade)
            }
        }
        .onChange(of: toast) { _, newValue in
            guard newValue != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(2))
                toast = nil
            }
        }
    }
}

// MARK: - Profile

/// Profile catalog, favorites and links. The "Settings" row goes to
/// the same destination as the home gear, not to a second settings list.
struct AuroraProfileView: View {
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""

    private var favoriteFeatures: [LilaFeature] {
        LilaFeatureRegistry.features(ids: LilaUsageStore.decode(favoritesRaw))
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: LilaSpacing.medium) {
                    Image(systemName: "sparkles")
                        .font(.title)
                        .foregroundStyle(LilaColors.auroraGradient)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "LilaShift")
                            .font(LilaTypography.sectionTitle)
                        Text(AL("Version") + " \(GestaltBrand.version) (\(GestaltBrand.build))")
                            .font(LilaTypography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, LilaSpacing.xSmall)
            }

            Section {
                ForEach(LilaFeatureRegistry.features(in: .profile).sorted { a, b in
                    a.id == "extra.otaUpdateCenter" && b.id != "extra.otaUpdateCenter"
                }) { feature in
                    AuroraFeatureLink(feature: feature) {
                        if feature.id == "page.appearance" {
                            Label(AL("Settings"), systemImage: "gearshape")
                        } else {
                            Label(feature.displayName, systemImage: feature.systemImage)
                        }
                    }
                }
            } header: {
                Text(AL("Data & Updates"))
            }

            if !favoriteFeatures.isEmpty {
                Section {
                    ForEach(favoriteFeatures) { feature in
                        AuroraFeatureLink(feature: feature) {
                            Label(feature.displayName, systemImage: feature.systemImage)
                        }
                    }
                } header: {
                    Text(AL("Favorites"))
                }
            }

            Section {
                Link(destination: GestaltBrand.lilashift) {
                    Label(AL("GitHub Repository"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: URL(string: "https://t.me/LilaShiftUpdates")!) {
                    Label(AL("Telegram Updates Channel"), systemImage: "paperplane.fill")
                }
            } header: {
                Text(AL("Community"))
            }
        }
        .background(LilaAuroraBackground())
        .scrollContentBackground(.hidden)
        .navigationTitle(LilaCategory.profile.title)
    }
}

/// The one Aurora settings destination shared by Home, Profile and search.
struct AuroraSettingsView: View {
    @AppStorage(LilaAuroraSwitch.storageKey) private var auroraEnabled = true
    @AppStorage(LilaThemeMode.storageKey) private var themeModeRaw = LilaThemeMode.defaultMode.rawValue
    @AppStorage(LilaThemeMode.customAccentStorageKey) private var customAccentHex = "#A78BFA"
    @AppStorage(LilaUsageStore.professionalModeKey) private var professionalMode = false

    var body: some View {
        List {
            Section {
                Picker(AL("Theme"), selection: $themeModeRaw) {
                    ForEach(LilaThemeMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                if LilaThemeMode.stored(themeModeRaw) == .custom {
                    TextField(AL("Custom Accent Color"), text: $customAccentHex)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                Toggle(AL("Professional Mode"), isOn: $professionalMode)
                Toggle(AL("Aurora Interface"), isOn: $auroraEnabled)
            } header: {
                Text(AL("Appearance & Mode"))
            } footer: {
                Text(AL("Turning off the Aurora interface returns to the classic interface. Nothing is deleted."))
                    .font(LilaTypography.caption)
            }
        }
        .background(LilaAuroraBackground())
        .scrollContentBackground(.hidden)
        .navigationTitle(AL("Settings"))
    }
}
