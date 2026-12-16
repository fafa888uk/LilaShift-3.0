// SPDX-License-Identifier: GPL-3.0-only
// Shared colors, typography, spacing and controls for the five tabs.
// Content surfaces are opaque. Native navigation and presentation
// controls provide the glass treatment.
import Foundation
import Observation
import SwiftUI
import UIKit

/// Localized string from the Aurora table (en source; zh-Hans,
/// zh-Hant, zh-Hant-TW and zh-Hant-HK ship in
/// GestaltX/Aurora.xcstrings; other locales fall back to the English
/// source). Resolution walks candidate bundles per table via
/// `LilaLanguage.localized` — looking the key up in one pinned
/// bundle is what left tab titles and home sections in English on
/// Traditional devices.
func AL(_ key: String) -> String {
    LilaLanguage.localized(key, table: "Aurora")
}

// MARK: - Theme

/// Keep the full v5.5.2 vocabulary for migration and backup import.
/// The app always renders the new lavender palette.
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
    static let defaultMode: Self = .lavender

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
    var mode: LilaThemeMode = .lavender
    var customAccentHex: String = "#A78BFA"

    static let storageKey = LilaThemeMode.storageKey

    /// The accent color in force: the custom accent in custom mode,
    /// the brand purple otherwise.
    var accent: Color {
        guard mode == .custom, !customAccentRejected,
              let color = Color(lilaHex: customAccentHex) else { return LilaColors.brand }
        return color
    }

    /// Contrast guardrail for the custom accent (design plan 3.6 /
    /// P3, landed with the P0 palette): a custom hex whose contrast
    /// against either page background (light #F7F5FF, dark #101018)
    /// falls below 3:1 is rejected and the accent falls back to the
    /// brand color. The settings page surfaces this state so the
    /// rejection is never silent.
    var customAccentRejected: Bool {
        guard mode == .custom, let rgb = LilaColors.parseHex(customAccentHex) else { return false }
        let luminance = LilaColors.relativeLuminance(red: rgb.red, green: rgb.green, blue: rgb.blue)
        let light = LilaColors.contrastRatio(luminance, LilaColors.relativeLuminance(red: 0.969, green: 0.961, blue: 1.000))
        let dark = LilaColors.contrastRatio(luminance, LilaColors.relativeLuminance(red: 0.063, green: 0.063, blue: 0.094))
        return min(light, dark) < 3.0
    }

    func background(for scheme: ColorScheme) -> Color {
        LilaColors.lightBackground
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

/// The regular-contrast palette uses sRGB. Keep small text on
/// selection fills darker than the accent used for symbols.
enum LilaColors {
    /// Trait-adaptive color factory (design plan 3.6): every token
    /// below resolves per user-interface style and per the system
    /// Increased Contrast setting. RULE (restored from the legacy
    /// LiquidGlass discipline — the root fix for the 3.6 Critical):
    /// any hex change MUST carry its measured WCAG contrast ratio
    /// in the comment, against the page background it sits on
    /// (light #F7F5FF, dark #101018).
    private static func adaptive(dark: (Double, Double, Double), light: (Double, Double, Double),
                                 darkHighContrast: (Double, Double, Double)? = nil,
                                 lightHighContrast: (Double, Double, Double)? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let highContrast = traits.accessibilityContrast == .high
            let rgb: (Double, Double, Double)
            if traits.userInterfaceStyle == .dark {
                rgb = highContrast ? (darkHighContrast ?? dark) : dark
            } else {
                rgb = highContrast ? (lightHighContrast ?? light) : light
            }
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    private static func rgb(_ hex: UInt32) -> (Double, Double, Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    /// #8652DC gives 4.57:1 on lavender and 4.94:1 on white.
    static let brand = adaptive(dark: rgb(0xA78BFA), light: rgb(0x8652DC),
                                darkHighContrast: rgb(0xC4B5FD), lightHighContrast: rgb(0x6D28D9))
    static let brandLarge = brand
    /// #7241C0 gives 5.34:1 against #EDE5FF, including on small controls.
    static let selectedInk = adaptive(dark: rgb(0xC4B5FD), light: rgb(0x7241C0),
                                      lightHighContrast: rgb(0x562594))
    /// 15.12:1 and 5.20:1 on lavender, 13.40:1 and 4.61:1 on selection.
    static let ink = adaptive(dark: rgb(0xF7F5FF), light: rgb(0x241C32),
                              lightHighContrast: rgb(0x130F1B))
    static let muted = adaptive(dark: rgb(0xD0CADA), light: rgb(0x6E637D),
                                lightHighContrast: rgb(0x4D435B))
    static let secondarySurface = adaptive(dark: rgb(0x242337), light: rgb(0xFBF9FF))
    static let selection = adaptive(dark: rgb(0x332849), light: rgb(0xEDE5FF))
    static let divider = adaptive(dark: rgb(0x433C52), light: rgb(0xE9E2F5),
                                  lightHighContrast: rgb(0x9B90AC))
    /// Lavender #C4B5FD (decorative tint, unchanged).
    static let lavender = Color(red: 0.769, green: 0.710, blue: 0.992)
    /// Indigo (the in-development status color). Dark #818CF8 =
    /// 6.35:1 on #101018; light #4F46E5 = 5.83:1 on #F7F5FF (was
    /// #6366F1, only 4.14:1 in light mode). Increased Contrast:
    /// light #4338CA = 7.32:1, dark #A5B4FC = 9.50:1.
    static let indigo = adaptive(dark: rgb(0x818CF8), light: rgb(0x4F46E5),
                                 darkHighContrast: rgb(0xA5B4FC), lightHighContrast: rgb(0x4338CA))
    /// Aurora pink #EC4899 (decorative gradient accent, unchanged).
    static let auroraPink = Color(red: 0.925, green: 0.282, blue: 0.600)
    /// Deep night #101018.
    static let night = Color(red: 0.063, green: 0.063, blue: 0.094)
    /// Light background #F7F5FF.
    static let lightBackground = Color(.sRGB, red: 247.0 / 255, green: 245.0 / 255, blue: 1)
    /// Success. Dark #34D399 = 9.85:1 on #101018; light #0E7A34 =
    /// 5.05:1 on #F7F5FF (was #34D399, only 1.78:1 in light mode).
    /// Increased Contrast: light #0A5C26 = 7.57:1, dark #6EE7B7 = 12.42:1.
    static let success = adaptive(dark: rgb(0x34D399), light: rgb(0x0E7A34),
                                  darkHighContrast: rgb(0x6EE7B7), lightHighContrast: rgb(0x0A5C26))
    /// Warning. Dark #FBBF24 = 11.34:1 on #101018; light #B45309 =
    /// 4.65:1 on #F7F5FF (was #FBBF24, only 1.55:1 in light mode).
    /// Increased Contrast: light #92400E = 6.57:1, dark #FCD34D = 13.13:1.
    static let warning = adaptive(dark: rgb(0xFBBF24), light: rgb(0xB45309),
                                  darkHighContrast: rgb(0xFCD34D), lightHighContrast: rgb(0x92400E))
    /// Error. Dark #FB7185 = 7.03:1 on #101018; light #D70015 =
    /// 4.99:1 on #F7F5FF (was #FB7185, only 2.50:1 in light mode).
    /// Increased Contrast: light #A50011 = 7.46:1, dark #FDA4AF = 10.01:1.
    static let error = adaptive(dark: rgb(0xFB7185), light: rgb(0xD70015),
                                darkHighContrast: rgb(0xFDA4AF), lightHighContrast: rgb(0xA50011))
    /// The opaque content surface (design plan 3.3): dark #1B1A28
    /// on the #101018 page, light #FFFFFF on the #F7F5FF page.
    /// `Color.lilaOpaqueSurface` in LiquidGlass.swift resolves to
    /// the same values — one surface token for both design systems.
    static let surface = adaptive(dark: rgb(0x1B1A28), light: rgb(0xFFFFFF))

    /// Deepened primary-button gradient stops (design plan 3.6,
    /// High fix): white label text measures 7.90 / 7.10 / 6.04:1
    /// across the three stops — every stop ≥ 4.5:1 (the old
    /// mid-stop measured only 2.72:1). The indigo → violet → pink
    /// aurora direction is unchanged.
    static let primaryGradientStart = Color(red: 0.263, green: 0.220, blue: 0.792) // #4338CA
    static let primaryGradientMid = Color(red: 0.427, green: 0.157, blue: 0.851)   // #6D28D9
    static let primaryGradientEnd = Color(red: 0.745, green: 0.094, blue: 0.365)   // #BE185D

    /// The Aurora gradient, used sparingly: the primary button,
    /// the home brand header and the Aurora theme background wash.
    /// Stops are the deepened primary-gradient stops above.
    static let auroraGradient = LinearGradient(
        colors: [primaryGradientStart, primaryGradientMid, primaryGradientEnd],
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

    /// WCAG relative luminance of an sRGB color.
    static func relativeLuminance(red: Double, green: Double, blue: Double) -> Double {
        func linearized(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearized(red) + 0.7152 * linearized(green) + 0.0722 * linearized(blue)
    }

    /// WCAG contrast ratio between two relative luminances.
    static func contrastRatio(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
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
    /// Brand moments only (first-launch brand page, About brand
    /// header): .largeTitle Bold per design plan 3.1.
    static let brandDisplay: Font = .largeTitle.weight(.bold)
    static let brandTitle: Font = .title2.weight(.bold)
    static let sectionTitle: Font = .headline
    /// Feature-card titles step UP one rung to .headline (design
    /// plan 3.1; was .subheadline).
    static let cardTitle: Font = .headline.weight(.semibold)
    /// Primary reading text is .body (design plan 3.1; was
    /// .subheadline, one rung smaller than system apps).
    static let body: Font = .body
    static let caption: Font = .caption
    /// Data numbers: SF Mono + monospaced digits.
    static let metric: Font = .system(.title3, design: .monospaced).weight(.semibold).monospacedDigit()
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

/// Adaptive content width. Compact width (ordinary iPhone, Duo outer
/// display) keeps the phone column; regular width (Duo inner display,
/// iPad) uses the extra space instead of centering a phone-width
/// column with empty margins. Layout decisions key off size class,
/// never interface orientation: the Duo inner display does not honor
/// the supported-orientations list.
enum LilaLayout {
    static func contentMaxWidth(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 1100 : 780
    }

    static func gridColumns(_ sizeClass: UserInterfaceSizeClass?,
                            accessibility: Bool) -> Int {
        if accessibility { return 1 }
        return sizeClass == .regular ? 4 : 2
    }

    /// Full-width card rows (Tools directory): one column on compact,
    /// two on regular so cards do not stretch across a Duo inner
    /// display or iPad. Accessibility text always stays one column.
    static func rowColumns(_ sizeClass: UserInterfaceSizeClass?,
                           accessibility: Bool) -> Int {
        if accessibility { return 1 }
        return sizeClass == .regular ? 2 : 1
    }
}

/// Centers page content in the adaptive column: 780pt on compact,
/// 1100pt on regular. Apply to the scroll/list content of a page,
/// never to the page background, so the background still fills the
/// display while content neither narrows to a phone column on
/// regular width nor stretches edge to edge.
private struct LilaContentWidth: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: LilaLayout.contentMaxWidth(horizontalSizeClass))
            .frame(maxWidth: .infinity)
    }
}

extension View {
    func lilaContentWidth() -> some View { modifier(LilaContentWidth()) }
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

/// The Aurora card: an opaque content surface (design plan 3.3 —
/// glass was removed from the content layer), converged with the
/// legacy `GlassCard` on the same surface token and hairline
/// stroke. No shadow stacking, no blur, no nested glass.
struct LilaGlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let tint: Color?
    let content: Content

    init(cornerRadius: CGFloat = LilaSpacing.cardRadius, tint: Color? = nil,
         @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(LilaSpacing.large)
            .background(LilaColors.surface, in: shape)
            .overlay(shape.stroke(LilaColors.divider, lineWidth: 1).allowsHitTesting(false))
    }
}

struct LilaAuroraBackground: View {
    var body: some View {
        LilaColors.lightBackground.ignoresSafeArea()
    }
}

extension View {
    /// Apply inside each navigation destination. A background on
    /// TabView alone is hidden by the navigation controller.
    func lilaPageBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
    }
}

// MARK: - Buttons

/// The primary action uses one opaque brand fill.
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
            .background(LilaColors.brand, in: Capsule())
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

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        return configuration.label
            .font(LilaTypography.cardTitle)
            .foregroundStyle(LilaColors.selectedInk)
            .frame(minHeight: LilaSpacing.minTapTarget)
            .padding(.horizontal, LilaSpacing.large)
            .background(LilaColors.selection, in: Capsule())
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
        case .notEnabled, .notChecked: return LilaColors.muted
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

/// A registry entry says where to navigate. Only an observed operation may
/// supply a live result. Readings are session-only and expire independently.
@MainActor @Observable
final class FeatureReadings {
    static let shared = FeatureReadings()

    struct Reading {
        let title: String
        let status: LilaFeatureStatus
        let date: Date
        let token: UUID
    }
    private(set) var results = [String: Reading]()
    @ObservationIgnored private var expiry = [String: Task<Void, Never>]()

    func record(_ id: String, _ title: String, _ status: LilaFeatureStatus, seconds: UInt64 = 300) {
        let reading = Reading(title: title, status: status, date: Date(), token: UUID())
        results[id] = reading
        expiry[id]?.cancel()
        expiry[id] = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            guard self?.results[id]?.token == reading.token else { return }
            self?.clear(id)
        }
    }

    func clear(_ id: String) {
        expiry.removeValue(forKey: id)?.cancel()
        results.removeValue(forKey: id)
    }
}

struct FeatureResultLabel: View {
    let feature: LilaFeature
    var showUnknown = false

    var body: some View {
        if let reading = FeatureReadings.shared.results[feature.id] {
            Label {
                Text(reading.title + " · " + reading.date.formatted(date: .omitted, time: .shortened))
            } icon: {
                Image(systemName: reading.status.systemImage.replacingOccurrences(of: ".fill", with: ""))
            }
            .foregroundStyle(reading.status.color)
            .font(.footnote)
        } else if feature.status != .available || showUnknown {
            LilaStatusBadge(status: feature.status == .available ? .notChecked : feature.status)
        }
    }
}

struct LilaStatusBadge: View {
    let status: LilaFeatureStatus

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        // Design plan 3.6: the status colors are trait-adaptive and
        // deepen again under Increased Contrast (see LilaColors);
        // the badge additionally gains a hairline border in that
        // mode so the pill edge survives on any surface.
        Label(status.title, systemImage: status.systemImage)
            .font(LilaTypography.caption.weight(.semibold))
            .foregroundStyle(status.color)
            .padding(.horizontal, LilaSpacing.small)
            .padding(.vertical, LilaSpacing.xSmall)
            .background(LilaColors.secondarySurface,
                        in: RoundedRectangle(cornerRadius: LilaSpacing.badgeRadius, style: .continuous))
            .overlay {
                if colorSchemeContrast == .increased {
                    RoundedRectangle(cornerRadius: LilaSpacing.badgeRadius, style: .continuous)
                        .stroke(status.color, lineWidth: 1)
                }
            }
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

/// Pure-notification presentation (design plan P3): a message
/// that needs no decision — the old single-OK `model.message`
/// alerts — is shown as an auto-dismissing toast instead of a
/// modal alert. Confirmation and destructive alerts keep their
/// alert presentation; only the message bindings routed through
/// this modifier changed. `blocked` suppresses the toast while a
/// real modal (sheet / confirmation alert) owns the screen, the
/// same gate the replaced alerts used.
struct LilaMessageToastModifier: ViewModifier {
    @Binding var message: String?
    var blocked = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message, !blocked {
                    LilaToastView(toast: LilaToast(message: message, systemImage: "info.circle.fill"))
                        .padding(.horizontal, LilaSpacing.medium)
                        .padding(.bottom, LilaSpacing.small)
                        .transition(LilaAnimation.fade)
                }
            }
            .task(id: message) {
                guard message != nil else { return }
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled else { return }
                message = nil
            }
    }
}

extension View {
    func lilaMessageToast(message: Binding<String?>, blocked: Bool = false) -> some View {
        modifier(LilaMessageToastModifier(message: message, blocked: blocked))
    }
}

struct LilaToastView: View {
    let toast: LilaToast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    var body: some View {
        let opaque = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight)
        let shape = RoundedRectangle(cornerRadius: LilaSpacing.cardRadius, style: .continuous)
        Label(toast.message, systemImage: toast.systemImage)
            .font(LilaTypography.cardTitle)
            .padding(.horizontal, LilaSpacing.large)
            .padding(.vertical, LilaSpacing.medium)
            .foregroundStyle(LilaColors.ink)
            .background {
                if opaque {
                    shape.fill(LilaColors.surface)
                } else {
                    shape.fill(.regularMaterial)
                }
            }
            .overlay(shape.stroke(LilaColors.divider, lineWidth: 1).allowsHitTesting(false))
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

struct LilaFeatureGlyph: View {
    let symbol: String
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundStyle(LilaColors.selectedInk)
            .frame(width: size, height: size)
            .background(LilaColors.selection, in: RoundedRectangle(cornerRadius: size * 0.30, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A catalog registration alone cannot establish device eligibility.
/// Reserve checkmarks and success badges for measured results.
struct LilaFeatureCard: View {
    let feature: LilaFeature
    var compact = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) {
            let stacked = compact || dynamicTypeSize.isAccessibilitySize
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.small))
                : AnyLayout(HStackLayout(spacing: LilaSpacing.medium))
            layout {
                HStack {
                    LilaFeatureGlyph(symbol: feature.systemImage, size: compact ? 36 : 40)
                    if stacked {
                        Spacer(minLength: LilaSpacing.small)
                        disclosure
                    }
                }
                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                    Text(feature.displayName)
                        .font(LilaTypography.cardTitle)
                        .foregroundStyle(LilaColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !feature.summary.isEmpty && feature.summary != feature.displayName {
                        Text(feature.summary)
                            .font(compact ? .footnote : .subheadline)
                            .foregroundStyle(LilaColors.muted)
                            .lineLimit(compact ? 2 : (stacked ? nil : 2))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !compact { FeatureResultLabel(feature: feature) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !stacked { disclosure }
            }
            .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .topLeading)
            .accessibilityElement(children: .combine)
        }
        .contentShape(Rectangle())
    }

    private var disclosure: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.medium))
            .foregroundStyle(LilaColors.muted)
            .accessibilityHidden(true)
    }
}

/// Section header in the Aurora type scale.
struct LilaSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(LilaTypography.sectionTitle)
            .foregroundStyle(LilaColors.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}
