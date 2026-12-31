// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora (5.4.0 draft line): the unified design system.
//
// One source of truth for Aurora's brand colors, typography,
// spacing, low-cost glass cards, buttons, badges, empty / error
// states, search bar, toast and feature cards. Legacy pages keep
// their existing styles (LiquidGlass.swift, LilaShiftUnifiedStyles.swift,
// LilaMotion.swift); Aurora surfaces must use these components
// instead of defining per-page colors, fonts, radii or animations.
//
// Performance rules baked in here:
// - Cards use regular (non-interactive) glass or a material — never
//   `.interactive()` glass, never a per-card blur, never nested glass.
// - Backgrounds use gradients only — no blurred circles.
// - Motion goes through LilaMotion and is disabled when the system
//   Reduce Motion setting is on; glass falls back to an opaque
//   surface when Reduce Transparency is on.
//
// All user-visible strings go through the Aurora string table
// (`AL(...)`, LilaShift/Aurora.xcstrings) — nothing is hard-coded
// per page.
import Foundation
import SwiftUI
import UIKit

/// Localized string from the Aurora table (en source, zh-Hans and
/// zh-Hant translations ship in LilaShift/Aurora.xcstrings; other
/// locales fall back to the English source, the same pattern as the
/// W11Appearance / W7Report / W9Studio tables).
func AL(_ key: String) -> String {
    String(localized: String.LocalizationValue(key), table: "Aurora")
}

// MARK: - Theme

/// The Aurora appearance modes. Instant switching: the mode is an
/// `@AppStorage` value read by `AuroraRootView`, which reapplies the
/// color scheme, background and accent environment immediately —
/// no restart, no relaunch.
enum LilaThemeMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark
    case oled
    case lavender
    case aurora
    case custom

    static let storageKey = "LilaShift.aurora.themeMode.v1"
    static let customAccentStorageKey = "LilaShift.aurora.customAccent.v1"
    static let defaultMode: Self = .system

    var id: Self { self }

    static func stored(_ rawValue: String) -> Self {
        Self(rawValue: rawValue) ?? defaultMode
    }

    /// Adopt an explicitly set older appearance once, without overwriting
    /// an existing Aurora theme (including user-defined tint or OLED).
    static func migratePreviousAppearance(in defaults: UserDefaults) {
        guard defaults.object(forKey: storageKey) == nil,
              let previous = defaults.string(forKey: W11AppearanceMode.storageKey),
              W11AppearanceMode(rawValue: previous) != nil else { return }
        defaults.set(previous, forKey: storageKey)
    }

    var title: String {
        switch self {
        case .system: return AL("Follow System")
        case .light: return AL("Light")
        case .dark: return AL("Dark")
        case .oled: return AL("OLED Pure Black")
        case .lavender: return AL("Lavender")
        case .aurora: return AL("Aurora Gradient")
        case .custom: return AL("Custom Accent")
        }
    }

    /// The color scheme forced by the mode, or nil to follow the
    /// system. OLED / Aurora are dark-family modes; Lavender is a
    /// light-family mode with the brand light background.
    var preferredScheme: ColorScheme? {
        switch self {
        case .system, .custom: return nil
        case .light, .lavender: return .light
        case .dark, .oled, .aurora: return .dark
        }
    }

    var isDarkFamily: Bool { preferredScheme == .dark }
}

/// The resolved Aurora theme handed down the environment: the mode
/// plus the user's custom accent (used only in `.custom` mode).
struct LilaTheme: Equatable, Sendable {
    var mode: LilaThemeMode = .system
    var customAccentHex: String = "#A78BFA"

    static let storageKey = LilaThemeMode.storageKey

    /// The accent color in force: the custom accent in custom mode,
    /// the brand purple otherwise.
    var accent: Color {
        mode == .custom ? Color(lilaHex: customAccentHex) ?? LilaColors.brand : LilaColors.brand
    }

    /// The page background for a scheme. OLED is true black; Aurora
    /// is the deep-night brand color; everything else uses the
    /// system grouped background so native lists keep their feel.
    func background(for scheme: ColorScheme) -> Color {
        switch mode {
        case .oled: return .black
        case .aurora: return LilaColors.night
        case .lavender: return scheme == .dark ? LilaColors.night : LilaColors.lightBackground
        case .light: return LilaColors.lightBackground
        case .dark: return LilaColors.night
        case .system, .custom:
            return scheme == .dark ? LilaColors.night : LilaColors.lightBackground
        }
    }
}

private struct LilaThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue = LilaTheme()
}

extension EnvironmentValues {
    var lilaTheme: LilaTheme {
        get { self[LilaThemeEnvironmentKey.self] }
        set { self[LilaThemeEnvironmentKey.self] = newValue }
    }
}

// MARK: - Colors

/// The Aurora brand palette (task book §3.1). Values are the exact
/// brand hexes; trait-adaptive variants are only used where contrast
/// requires it (the accent on dark surfaces).
enum LilaColors {
    /// Brand purple #A78BFA.
    static let brand = Color(red: 0.655, green: 0.545, blue: 0.980)
    /// Lavender #C4B5FD.
    static let lavender = Color(red: 0.769, green: 0.710, blue: 0.992)
    /// Tech indigo #6366F1.
    static let indigo = Color(red: 0.388, green: 0.400, blue: 0.945)
    /// Aurora pink #EC4899.
    static let auroraPink = Color(red: 0.925, green: 0.282, blue: 0.600)
    /// Deep night #101018.
    static let night = Color(red: 0.063, green: 0.063, blue: 0.094)
    /// Light background #F7F5FF.
    static let lightBackground = Color(red: 0.969, green: 0.961, blue: 1.000)
    /// Success #34D399.
    static let success = Color(red: 0.204, green: 0.827, blue: 0.600)
    /// Warning #FBBF24.
    static let warning = Color(red: 0.984, green: 0.749, blue: 0.141)
    /// Error #FB7185.
    static let error = Color(red: 0.984, green: 0.443, blue: 0.522)

    /// The Aurora gradient (indigo → brand → pink), used sparingly:
    /// the home brand header and the Aurora theme background wash.
    static let auroraGradient = LinearGradient(
        colors: [indigo, brand, auroraPink],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    /// Parses "#RRGGBB" (the stored custom-accent format). Returns
    /// nil for anything else so a corrupt stored value falls back
    /// to the brand color instead of rendering garbage.
    static func parseHex(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("#") else { return nil }
        text.removeFirst()
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255,
                Double((value >> 8) & 0xFF) / 255,
                Double(value & 0xFF) / 255)
    }
}

extension Color {
    /// Failable hex initializer backed by `LilaColors.parseHex`.
    init?(lilaHex: String) {
        guard let rgb = LilaColors.parseHex(lilaHex) else { return nil }
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

// MARK: - Typography & spacing

/// Semantic fonts for Aurora surfaces. Everything is a Dynamic Type
/// style so large-text accessibility settings keep working.
enum LilaTypography {
    static let brandTitle: Font = .title2.weight(.bold)
    static let sectionTitle: Font = .headline
    static let cardTitle: Font = .subheadline.weight(.semibold)
    static let body: Font = .subheadline
    static let caption: Font = .caption
    static let metric: Font = .title3.weight(.semibold).monospacedDigit()
}

/// The single spacing scale for Aurora surfaces.
enum LilaSpacing {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 24
    static let cardRadius: CGFloat = 18
    static let tileRadius: CGFloat = 14
    static let badgeRadius: CGFloat = 8
    static let minTapTarget: CGFloat = 44
}

// MARK: - Animation

/// Aurora animation tokens. Built on LilaMotion's durations (the
/// app-wide source of truth) with spring variants for card-level
/// interactions. Callers must pass nil when Reduce Motion is on —
/// the Aurora components below already do.
enum LilaAnimation {
    static var cardExpand: Animation { .spring(response: 0.35, dampingFraction: 0.85) }
    static var standard: Animation { LilaMotion.standard }
    static var quick: Animation { LilaMotion.quick }
    static let fade: AnyTransition = LilaTransition.fade
}

// MARK: - Glass card (low cost)

/// The Aurora card: regular glass on iOS 26 (never `.interactive()`),
/// ultra-thin material semantics via the glass tint, an opaque
/// surface under Reduce Transparency. No shadow stacking, no blur,
/// no nested glass containers.
struct LilaGlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let tint: Color?
    let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    init(cornerRadius: CGFloat = LilaSpacing.cardRadius, tint: Color? = nil,
         @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let opaque = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight)
        content
            .padding(LilaSpacing.large)
            .background(opaque ? Color.lilaOpaqueSurface : .clear, in: shape)
            .glassEffect(opaque ? .identity : glass, in: shape)
    }

    private var glass: Glass {
        if let tint { return .regular.tint(tint.opacity(0.25)) }
        return .regular
    }
}

/// The Aurora page background: a flat brand-aware color, or — only
/// in Aurora theme mode — one static gradient layer. No blurred
/// circles, no animation, nothing recomposited per frame.
struct LilaAuroraBackground: View {
    @Environment(\.lilaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    var body: some View {
        if reduceTransparency {
            Color.lilaOpaqueSurface.ignoresSafeArea()
        } else if theme.mode == .aurora && !lightweight {
            LinearGradient(
                colors: [LilaColors.night, LilaColors.indigo.opacity(0.35), LilaColors.night],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        } else {
            theme.background(for: colorScheme).ignoresSafeArea()
        }
    }
}

// MARK: - Buttons

/// Primary Aurora action: brand gradient capsule, one per screen.
struct LilaAuroraPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        let provideFeedback = !lightweight
        return configuration.label
            .font(LilaTypography.cardTitle)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
            .background(LilaColors.auroraGradient, in: Capsule())
            .scaleEffect(configuration.isPressed && animate ? LilaMotion.pressScale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(animate ? LilaAnimation.quick : nil, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, newValue in
                newValue && provideFeedback
            }
    }
}

/// Secondary Aurora action: accent-tinted capsule (the Aurora twin
/// of the legacy LilaSecondaryButtonStyle, on Aurora tokens).
struct LilaAuroraSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight
    @Environment(\.lilaTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        return configuration.label
            .font(LilaTypography.cardTitle)
            .foregroundStyle(theme.accent)
            .frame(minHeight: LilaSpacing.minTapTarget)
            .padding(.horizontal, LilaSpacing.large)
            .background(theme.accent.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(theme.accent.opacity(0.35), lineWidth: 0.5))
            .scaleEffect(configuration.isPressed && animate ? LilaMotion.pressScale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(animate ? LilaAnimation.quick : nil, value: configuration.isPressed)
    }
}

// MARK: - Status badge

/// Feature / connection status, one vocabulary app-wide (task book
/// §10): never invent a status — `.notChecked` is the honest default.
enum LilaFeatureStatus: String, CaseIterable, Sendable {
    case available
    case enabled
    case notEnabled
    case incompatible
    case needsVerification
    case needsPairing
    case failed
    case notChecked
    case updateAvailable
    case inDevelopment

    var title: String {
        switch self {
        case .available: return AL("Available")
        case .enabled: return AL("Enabled")
        case .notEnabled: return AL("Not Enabled")
        case .incompatible: return AL("Incompatible")
        case .needsVerification: return AL("Needs Verification")
        case .needsPairing: return AL("Needs Pairing")
        case .failed: return AL("Failed")
        case .notChecked: return AL("Not Checked")
        case .updateAvailable: return AL("Update Available")
        case .inDevelopment: return AL("In Development")
        }
    }

    var color: Color {
        switch self {
        case .available, .enabled: return LilaColors.success
        case .notEnabled, .notChecked: return .secondary
        case .needsVerification, .needsPairing, .updateAvailable: return LilaColors.warning
        case .failed, .incompatible: return LilaColors.error
        case .inDevelopment: return LilaColors.indigo
        }
    }

    var systemImage: String {
        switch self {
        case .available: return "checkmark.circle"
        case .enabled: return "checkmark.circle.fill"
        case .notEnabled: return "circle"
        case .incompatible: return "xmark.circle"
        case .needsVerification: return "questionmark.circle"
        case .needsPairing: return "link.circle"
        case .failed: return "exclamationmark.circle"
        case .notChecked: return "minus.circle"
        case .updateAvailable: return "arrow.down.circle"
        case .inDevelopment: return "hammer.circle"
        }
    }
}

struct LilaStatusBadge: View {
    let status: LilaFeatureStatus

    var body: some View {
        Label(status.title, systemImage: status.systemImage)
            .font(LilaTypography.caption.weight(.semibold))
            .foregroundStyle(status.color)
            .padding(.horizontal, LilaSpacing.small)
            .padding(.vertical, LilaSpacing.xSmall)
            .background(status.color.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: LilaSpacing.badgeRadius, style: .continuous))
            .accessibilityLabel(status.title)
    }
}

/// Risk level for feature cards (task book §10/§12).
enum LilaRiskLevel: String, CaseIterable, Sendable {
    case low
    case medium
    case high

    var title: String {
        switch self {
        case .low: return AL("Low Risk")
        case .medium: return AL("Medium Risk")
        case .high: return AL("High Risk")
        }
    }

    var color: Color {
        switch self {
        case .low: return LilaColors.success
        case .medium: return LilaColors.warning
        case .high: return LilaColors.error
        }
    }
}

// MARK: - Empty / error states

struct LilaEmptyState: View {
    let title: String
    let message: String
    let systemImage: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        }
    }
}

struct LilaErrorState: View {
    let message: String
    let retryTitle: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(AL("Something Went Wrong"), systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button(retryTitle) { retry() }
                .buttonStyle(LilaAuroraSecondaryButtonStyle())
        }
    }
}

// MARK: - Search bar

/// The Aurora search field: a plain rounded text field with a clear
/// button. Used instead of a second, divergent searchable style on
/// Aurora pages; keyboard-safe inside a scroll view header.
struct LilaSearchBar: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: LilaSpacing.small) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(AL("Clear Search"))
            }
        }
        .padding(.horizontal, LilaSpacing.medium)
        .frame(minHeight: LilaSpacing.minTapTarget)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: LilaSpacing.tileRadius, style: .continuous))
    }
}

// MARK: - Toast

struct LilaToast: Equatable, Sendable {
    let message: String
    let systemImage: String

    static func success(_ message: String) -> LilaToast {
        LilaToast(message: message, systemImage: "checkmark.circle.fill")
    }

    static func failure(_ message: String) -> LilaToast {
        LilaToast(message: message, systemImage: "exclamationmark.circle.fill")
    }
}

struct LilaToastView: View {
    let toast: LilaToast

    var body: some View {
        Label(toast.message, systemImage: toast.systemImage)
            .font(LilaTypography.cardTitle)
            .padding(.horizontal, LilaSpacing.large)
            .padding(.vertical, LilaSpacing.medium)
            .background(.ultraThinMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Feature card

/// One registry feature as a tappable card row: icon pedestal, name,
/// one-line summary and the honest status badge. Pure presentation —
/// navigation is the caller's NavigationLink.
/// Icon-only status marker for narrow tiles, where the full
/// badge pill would starve the text column.
struct LilaStatusDot: View {
    let status: LilaFeatureStatus

    var body: some View {
        Image(systemName: status.systemImage)
            .font(.caption2.weight(.bold))
            .foregroundStyle(status.color)
            .frame(width: 24, height: 24)
            .background(status.color.opacity(0.12), in: Circle())
            .accessibilityLabel(status.title)
    }
}

struct LilaFeatureCard: View {
    let feature: LilaFeature
    /// Compact tiles (the home quick-action grid) stack the
    /// icon row above full-width text; the horizontal row used
    /// in full-width lists left only a few characters of the
    /// title visible at grid width (real-device screenshot,
    /// 2026-12-02).
    var compact = false

    var body: some View {
        LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) {
            if compact {
                compactBody
            } else {
                rowBody
            }
        }
    }

    private var rowBody: some View {
        HStack(spacing: LilaSpacing.medium) {
            Image(systemName: feature.systemImage)
                .font(.title3)
                .foregroundStyle(LilaColors.brand)
                .frame(width: 40, height: 40)
                .background(LilaColors.brand.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.displayName)
                    .font(LilaTypography.cardTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(feature.summary)
                    .font(LilaTypography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: LilaSpacing.small)
            LilaStatusBadge(status: feature.status)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            HStack {
                Image(systemName: feature.systemImage)
                    .font(.body)
                    .foregroundStyle(LilaColors.brand)
                    .frame(width: 34, height: 34)
                    .background(LilaColors.brand.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Spacer()
                LilaStatusDot(status: feature.status)
            }
            Text(feature.displayName)
                .font(LilaTypography.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Text(feature.summary)
                .font(LilaTypography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Section header in the Aurora type scale.
struct LilaSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(LilaTypography.sectionTitle)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
