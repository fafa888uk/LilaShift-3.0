// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora: the five-tab root (task book §4) and the pages
// it hosts.
//
// Integration (see docs/AURORA.md): GestaltXApp renders this root
// when the Aurora switch is on (default) and the classic
// ContentView when it is off. Aurora pages are built from the
// registry, and a feature's detail page opens the real legacy
// page in place, hosted by AuroraClassicPageHost in the Aurora
// navigation stack. The only entries that still hand over to
// the classic interface are the three that route to the classic
// Tools tab body (.advanced), which is coupled to ContentView's
// tab-level state. The IPA Security Center is hosted directly
// here — it is self-contained, and hosting it directly (never
// inside a ScrollView) is exactly the 5.1.3 blank-page fix.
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

    private var theme: LilaTheme {
        LilaTheme(mode: LilaThemeMode.stored(themeModeRaw), customAccentHex: customAccentHex)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                AuroraHomeView()
            }
            .tabItem { Label(LilaCategory.home.title, systemImage: LilaCategory.home.systemImage) }
            .tag(LilaCategory.home)

            NavigationStack {
                AuroraCategoryView(category: .tools)
            }
            .tabItem { Label(LilaCategory.tools.title, systemImage: LilaCategory.tools.systemImage) }
            .tag(LilaCategory.tools)

            NavigationStack {
                AuroraCategoryView(category: .network)
            }
            .tabItem { Label(LilaCategory.network.title, systemImage: LilaCategory.network.systemImage) }
            .tag(LilaCategory.network)

            NavigationStack {
                AuroraCategoryView(category: .studio)
            }
            .tabItem { Label(LilaCategory.studio.title, systemImage: LilaCategory.studio.systemImage) }
            .tag(LilaCategory.studio)

            NavigationStack {
                AuroraProfileView()
            }
            .tabItem { Label(LilaCategory.profile.title, systemImage: LilaCategory.profile.systemImage) }
            .tag(LilaCategory.profile)
        }
        .environment(\.lilaTheme, theme)
        .preferredColorScheme(theme.mode.preferredScheme)
        .tint(theme.accent)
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

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                let results = filteredFeatures
                if results.isEmpty {
                    LilaEmptyState(title: AL("No Results"),
                                   message: AL("No feature matches your search."),
                                   systemImage: "magnifyingglass")
                } else {
                    ForEach(results) { feature in
                        AuroraFeatureLink(feature: feature) {
                            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                                LilaFeatureCard(feature: feature)
                                if professionalMode {
                                    Text(verbatim: feature.id + " · " + feature.routeID)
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
    }

    private var filteredFeatures: [LilaFeature] {
        let base = LilaFeatureRegistry.features(in: category)
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return base }
        return base.filter { $0.matches(needle) }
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
        LilaUsageStore.decode(favoritesRaw).contains(feature.id)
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

    @AppStorage(LilaAuroraSwitch.storageKey) private var auroraEnabled = true
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @State private var toast: LilaToast?

    private var isFavorite: Bool {
        LilaUsageStore.decode(favoritesRaw).contains(feature.id)
    }

    private var hostedDestination: DashboardV3Destination? { feature.auroraHostedDestination }

    private var hostedTabPage: AuroraClassicTabHost.Page? { feature.auroraHostedTabPage }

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
                } else if feature.id == "page.ipaAudit" {
                    NavigationLink {
                        IPAAuditView()
                    } label: {
                        Text(AL("Open IPA Security Center"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                } else if let destination = hostedDestination {
                    NavigationLink {
                        AuroraClassicPageHost(destination: destination)
                    } label: {
                        Text(AL("Open Feature"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                    Text(AL("Opens here, inside the Aurora interface."))
                        .font(LilaTypography.caption)
                        .foregroundStyle(.secondary)
                } else if let tabPage = hostedTabPage {
                    NavigationLink {
                        AuroraClassicTabHost(page: tabPage)
                    } label: {
                        Text(AL("Open Feature"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                    Text(AL("Opens here, inside the Aurora interface."))
                        .font(LilaTypography.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        LilaHaptics.selection()
                        auroraEnabled = false
                    } label: {
                        Text(AL("Open in Classic Interface"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LilaAuroraPrimaryButtonStyle())
                    Text(AL("The full feature page lives in the classic interface in this build. Switching keeps all of your data and settings."))
                        .font(LilaTypography.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    favoritesRaw = LilaUsageStore.togglingFavorite(feature.id, in: favoritesRaw)
                    toast = .success(isFavorite ? AL("Removed from Favorites") : AL("Added to Favorites"))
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
        .onAppear {
            recentRaw = LilaUsageStore.recordingUse(of: feature.id, in: recentRaw)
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

/// The Profile tab (task book §4.5): app info, theme management,
/// the Aurora/classic switch, mode switch, favorites and links.
/// Software Update is registered here as an in-development feature
/// (5.3.0, PR #31) — this page never claims an update exists
/// without a real check behind it.
struct AuroraProfileView: View {
    @AppStorage(LilaAuroraSwitch.storageKey) private var auroraEnabled = true
    @AppStorage(LilaThemeMode.storageKey) private var themeModeRaw = LilaThemeMode.defaultMode.rawValue
    @AppStorage(LilaThemeMode.customAccentStorageKey) private var customAccentHex = "#A78BFA"
    @AppStorage(LilaUsageStore.professionalModeKey) private var professionalMode = false
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""

    private var favoriteFeatures: [LilaFeature] {
        LilaUsageStore.decode(favoritesRaw).compactMap { LilaFeatureRegistry.feature(id: $0) }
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

            Section {
                ForEach(LilaFeatureRegistry.features(in: .profile).sorted { a, b in
                    a.id == "extra.otaUpdateCenter" && b.id != "extra.otaUpdateCenter"
                }) { feature in
                    AuroraFeatureLink(feature: feature) {
                        Label(feature.displayName, systemImage: feature.systemImage)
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
