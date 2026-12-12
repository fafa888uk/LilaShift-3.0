// SPDX-License-Identifier: GPL-3.0-only
// The first launch goes directly to the interactive introduction.
import SwiftUI

/// Storage keys for the first-launch flow. `acceptedKey` is the
/// pre-existing welcome-acceptance key: it keeps its meaning
/// (the safety notice was accepted) and its stored value.
enum LilaBrandIntro {
    static let splashKey = "LilaShift.brandIntro.splash.v2"
    static let pageKey = "LilaShift.brandIntro.page.v2"
    static let seenKey = "LilaShift.brandIntro.seen.v1"
    static let browseModeKey = "LilaShift.browseMode.active.v1"
    static let acceptedKey = "GestaltX.acceptedWelcome.v1"

    enum Step: Equatable {
        case splash, introduction(Int), decision, readOnly, accepted
    }

    static func step(accepted: Bool, browsing: Bool, played: Bool, legacySeen: Bool, page: Int) -> Step {
        if accepted { return .accepted }
        if browsing { return .readOnly }
        // 5.5.1 marked the intro seen after the splash alone.
        guard played || legacySeen else { return .splash }
        if page == 3 { return .decision }
        return .introduction((0...2).contains(page) ? page : 0)
    }

    /// Read-only browsing: every page is reachable, but the first
    /// write intent re-presents the safety notice (see
    /// `AuroraDocumentIntake` and `AuroraClassicPageHost`).
    static var isBrowsingReadOnly: Bool {
        UserDefaults.standard.bool(forKey: browseModeKey)
            && !UserDefaults.standard.bool(forKey: acceptedKey)
    }
}

/// A saved v5.5.2 splash state still advances the existing introduction.
/// Never block the first interaction on a timer or an animation.
struct BrandSplashView: View {
    let onFinish: () -> Void
    @State private var advanced = false

    var body: some View {
        LilaAuroraBackground().onAppear {
            guard !advanced else { return }
            advanced = true
            onFinish()
        }
    }
}

/// The intro pager: three content pages plus the safety notice
/// as page four. In review mode (About → Usage Guide) the safety
/// page's actions simply dismiss — nothing is re-accepted.
struct LilaIntroView: View {
    let onAccept: () -> Void
    let onBrowse: () -> Void
    var isReview = false

    @AppStorage(LilaBrandIntro.pageKey) private var savedPage = 0
    @State private var reviewPage = 0
    private var page: Int {
        get {
            let value = isReview ? reviewPage : savedPage
            return (0...3).contains(value) ? value : 0
        }
        nonmutating set {
            if isReview { reviewPage = newValue } else { savedPage = newValue }
        }
    }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TabView(selection: Binding(get: { page }, set: { page = $0 })) {
            brandPage.tag(0)
            capabilitiesPage.tag(1)
            safetyFirstPage.tag(2)
            noticePage.tag(3)
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .background(LilaAuroraBackground())
        .overlay(alignment: .topTrailing) {
            if page == 1 || page == 2 {
                Button(L("Skip")) { page = 3 }
                    .padding(LilaSpacing.large)
            }
        }
        .interactiveDismissDisabled(!isReview)
    }

    private var brandPage: some View {
        introPage {
            BrandMark(size: 96)
            Text(verbatim: GestaltBrand.productTitle)
                .font(LilaTypography.brandDisplay)
                .multilineTextAlignment(.center)
            Text(AL("Your iPhone, styled your way."))
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(LilaCopy.localized("查看设备信息，整理常用工具，创作自己的壁纸。", "Check your device, organize tools and create wallpapers."))
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var capabilitiesPage: some View {
        introPage {
            capabilityRow("sparkles", AL("Smart Unlock, Apple Intelligence, eSIM & region"))
            capabilityRow("paintpalette.fill", AL("Launch images, sounds, icons, and appearance"))
            capabilityRow("slider.horizontal.3", AL("System settings, tuned your way"))
        }
    }

    private func capabilityRow(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: LilaSpacing.medium) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(LilaColors.brand)
                .frame(width: 44, height: 44)
                .background(LilaColors.brand.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            Text(text)
                .font(LilaTypography.body)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 420)
    }

    private var safetyFirstPage: some View {
        introPage {
            Image(systemName: "arrow.counterclockwise.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(LilaColors.brand)
                .accessibilityHidden(true)
            Text(AL("Back up before editing"))
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(AL("A configuration backup covers the document you edit. Network settings and other customizations have separate restore options."))
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var noticePage: some View {
        WelcomeView(onContinue: isReview ? { dismiss() } : onAccept,
                    onBrowse: isReview ? nil : onBrowse)
    }

    private func introPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: LilaSpacing.xLarge) {
            Spacer()
            content()
            Spacer()
            Spacer()
        }
        .padding(LilaSpacing.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
