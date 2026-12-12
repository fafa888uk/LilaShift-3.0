// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora: the five-tab root (task book §4) and the pages
// it hosts.
//
// Aurora routes use one typed resolver for direct taps, detail actions and catalog links.
import SwiftUI

@MainActor
struct AuroraRootView: View {
    private let session: AppDocumentSession
    @AppStorage(LilaThemeMode.storageKey) private var themeModeRaw = LilaThemeMode.defaultMode.rawValue
    @AppStorage(LilaThemeMode.customAccentStorageKey) private var customAccentHex = "#A78BFA"
    @State private var navigation = AuroraProductNavigation()
    @ObservedObject private var document: GestaltManager
    @ObservedObject private var diagnostics: HomeDiagnosticsCache

    init(session: AppDocumentSession) {
        self.session = session
        _document = ObservedObject(wrappedValue: session.document)
        _diagnostics = ObservedObject(wrappedValue: session.diagnostics)
    }

    private var theme: LilaTheme {
        LilaTheme(mode: LilaThemeMode.stored(themeModeRaw), customAccentHex: customAccentHex)
    }

    var body: some View {
        TabView(selection: $navigation.selectedTab) {
            stack(tab: .home) {
                AuroraHomeView(selectCategory: { navigation.selectCategory($0) })
                    .accessibilityIdentifier("aurora-screen-home")
            }
            .tabItem { Label(LilaCategory.home.title, systemImage: LilaCategory.home.systemImage) }
            .tag(LilaCategory.home)

            stack(tab: .tools) { AuroraCategoryView(category: .tools).accessibilityIdentifier("aurora-screen-tools") }
            .tabItem { Label(LilaCategory.tools.title, systemImage: LilaCategory.tools.systemImage) }
            .tag(LilaCategory.tools)

            NetworkHubProtectedRoot(rootRequest: navigation.networkRootRequest,
                                    isSelected: navigation.selectedTab == .network)
                .environment(\.usesAuroraCatalogRoutes, false)
            .tabItem { Label(LilaCategory.network.title, systemImage: LilaCategory.network.systemImage) }
            .tag(LilaCategory.network)

            stack(tab: .studio) { AuroraCategoryView(category: .studio).accessibilityIdentifier("aurora-screen-studio") }
            .tabItem { Label(LilaCategory.studio.title, systemImage: LilaCategory.studio.systemImage) }
            .tag(LilaCategory.studio)

            stack(tab: .profile) { AuroraProfileView().accessibilityIdentifier("aurora-screen-profile") }
            .tabItem { Label(LilaCategory.profile.title, systemImage: LilaCategory.profile.systemImage) }
            .tag(LilaCategory.profile)
        }
        .tabBarMinimizeBehavior(.never)
        .modifier(AuroraDocumentIntake(model: document, session: session,
                                        selectHome: { navigation.selectedTab = .home },
                                        selectNetwork: {
                                            navigation.openExternalNetwork(.init(featureID: ExternalNetworkRoute.featureID))
                                        }))
        .environmentObject(document)
        .environment(\.appDocumentSession, session)
        .environment(\.homeDiagnosticsCache, diagnostics)
        .environment(\.usesAuroraCatalogRoutes, true)
        .environment(\.auroraOpenNetworkHub, {
            navigation.openExternalNetwork(.init(featureID: ExternalNetworkRoute.featureID))
        })
        .environment(\.lilaTheme, theme)
        .preferredColorScheme(theme.mode.preferredScheme)
        .tint(theme.accent)
        .modifier(AuroraExternalNetworkIntake { route in
            navigation.openExternalNetwork(route)
        })
        .onChange(of: document.snapshot?.data, initial: true) { _, _ in refreshDiagnostics() }
        .onChange(of: document.backups) { _, _ in refreshDiagnostics() }
        .onChange(of: document.changeCount) { _, _ in refreshDiagnostics() }
        .onChange(of: document.working != nil) { _, _ in refreshDiagnostics() }
    }

    private func refreshDiagnostics() {
        diagnostics.refresh(
            snapshot: document.snapshot, working: document.working, backups: document.backups,
            monitorRows: document.monitorRows, monitorSentinel: document.monitorSentinel,
            readAt: document.lastReadAt ?? document.monitorReadAt)
    }

    private func stack<Content: View>(tab: LilaCategory, @ViewBuilder content: () -> Content) -> some View {
        let path = Binding(
            get: { navigation.trail(for: tab) },
            set: { navigation.replaceTrail($0, for: tab) }
        )
        return NavigationStack(path: path) {
            content().navigationDestination(for: AuroraCatalogRoute.self) { route in
                destination(for: route)
            }
        }
        .contentMargins(.bottom, LilaSpacing.large, for: .scrollContent)
    }

    @ViewBuilder
    private func destination(for route: AuroraCatalogRoute) -> some View {
        if let feature = LilaFeatureRegistry.feature(id: route.featureID) {
            AuroraFeatureRouteView(feature: feature)
        } else {
            ContentUnavailableView(L("Not Available"), systemImage: "rectangle.slash")
        }
    }
}

struct AuroraCatalogRoute: Hashable {
    let featureID: String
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

/// Search and feature cards for a top-level Aurora category.
struct AuroraCategoryView: View {
    let category: LilaCategory

    @AppStorage(LilaUsageStore.professionalModeKey) private var professionalMode = false
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @State private var searchText = ""
    @StateObject private var searchDebouncer = SearchDebouncer()
    @State private var appliedSearch = ""
    @State private var searchMatches: [LilaFeature] = []

    /// Stable recent-use float (design plan 3.2): recently used
    /// features surface to the front of their category; unused
    /// features keep their relative order.
    private func floatingRecent(_ features: [LilaFeature]) -> [LilaFeature] {
        let recentIDs = LilaUsageStore.decode(recentRaw)
        guard !recentIDs.isEmpty else { return features }
        let rank = Dictionary(uniqueKeysWithValues: recentIDs.enumerated().map { ($0.element, $0.offset) })
        return features.enumerated()
            .sorted { left, right in
                let leftRank = rank[left.element.id] ?? Int.max
                let rightRank = rank[right.element.id] ?? Int.max
                if leftRank != rightRank { return leftRank < rightRank }
                return left.offset < right.offset
            }
            .map(\.element)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                let key = LilaFeatureRegistry.searchKey(searchText)
                let results = key.isEmpty ? floatingRecent(LilaFeatureRegistry.features(in: category)) : searchMatches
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
                        .accessibilityIdentifier("aurora-catalog-feature.\(feature.id)")
                    }
                }
            }
            .padding(LilaSpacing.large)
        }
        .background(LilaAuroraBackground())
        .navigationTitle(category.title)
        // System search (design plan 3.2): `.searchable` replaces
        // the custom LilaSearchBar — native behavior, and the
        // clear button gets the full system hit area (the custom
        // bar's was ~17-20pt).
        .searchable(text: $searchText, prompt: AL("Search Features"))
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

    @Environment(\.usesAuroraCatalogRoutes) private var usesAuroraRoutes
    @Environment(\.auroraOpenNetworkHub) private var openNetworkHub
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""

    private var isFavorite: Bool {
        LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(favoritesRaw)).contains(feature.id)
    }

    var body: some View {
        Group {
            if feature.auroraDestination == .networkHub, let openNetworkHub {
                Button(action: { openNetworkHub() }, label: label)
            } else if usesAuroraRoutes {
                NavigationLink(value: AuroraCatalogRoute(featureID: feature.id)) { label() }
            } else {
                NavigationLink { AuroraFeatureRouteView(feature: feature) } label: { label() }
            }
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
    @Environment(\.auroraOpenNetworkHub) private var openNetworkHub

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
                } else if feature.auroraDestination == .networkHub, let openNetworkHub {
                    Button {
                        openNetworkHub()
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
                    BrandMark(size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: GestaltBrand.displayName)
                            .font(LilaTypography.sectionTitle)
                            .accessibilityIdentifier("aurora-profile-brand")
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
                    .accessibilityIdentifier("aurora-profile-link.\(feature.id)")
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
                Link(destination: GestaltBrand.updates) {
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
                    if LilaTheme(mode: .custom, customAccentHex: customAccentHex).customAccentRejected {
                        // Contrast guardrail (design plan 3.6): the
                        // entered accent is below 3:1 against a page
                        // background, so the brand color stays in
                        // force — say so instead of failing silently.
                        Text(AL("That accent is too low in contrast against the page background, so the brand color is used instead."))
                            .font(LilaTypography.caption)
                            .foregroundStyle(.secondary)
                    }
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
                LilaAppLanguageSettingsRow()
            }
        }
        .background(LilaAuroraBackground())
        .scrollContentBackground(.hidden)
        .navigationTitle(AL("Settings"))
    }
}

private struct AuroraHomeCustomization: View {
    @AppStorage(LilaUsageStore.gridKey) private var enabled = false
    @AppStorage(LilaUsageStore.shortcutsKey) private var raw = LilaUsageStore.recommended
    @AppStorage(LilaUsageStore.recentKey) private var recent = ""
    @State private var query = ""

    private var chosen: [LilaFeature] { LilaUsageStore.shortcuts(raw) }
    private var ids: [String] { chosen.map(\.id) }
    private var available: [LilaFeature] {
        let selected = Set(ids)
        return LilaFeatureRegistry.search(query).filter {
            !selected.contains($0.id) && $0.status != .inDevelopment && $0.auroraDestination != nil
        }
    }

    var body: some View {
        List {
            Section {
                Toggle(AL("Use Quick Actions Grid"), isOn: $enabled)
                Button(AL("Reset Quick Actions")) {
                    enabled = true
                    raw = LilaUsageStore.recommended
                }
                Button(AL("Clear Recent Items"), role: .destructive) { recent = "" }.disabled(recent.isEmpty)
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
                        ForEach(available) { feature in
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
