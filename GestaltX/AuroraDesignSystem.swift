// SPDX-License-Identifier: GPL-3.0-only
// Shared colors, typography, spacing and controls for the five tabs.
// All values map onto the Native tokens in NativeDesignTokens.swift
// (see DESIGN.md): warm-white canvas, mist + glow atmosphere,
// floating frosted-glass panels, one soft amber tint.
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
/// Every mode renders the Native palette; the mode only picks the
/// appearance family, and `.custom` keeps the user's accent.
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
    var customAccentHex: String = "#B4791F"

    static let storageKey = LilaThemeMode.storageKey

    /// The accent color in force: the custom accent in custom mode,
    /// the Native amber tint otherwise.
    var accent: Color {
        guard mode == .custom, !customAccentRejected,
              let color = Color(lilaHex: customAccentHex) else { return LilaColors.brand }
        return color
    }

    /// Contrast guardrail for the custom accent (design plan 3.6 /
    /// P3, landed with the P0 palette): a custom hex whose contrast
    /// against either page background (light canvas #F6F6F4, dark #0B0B0D)
    /// falls below 3:1 is rejected and the accent falls back to the
    /// brand color. The settings page surfaces this state so the
    /// rejection is never silent.
    var customAccentRejected: Bool {
        guard mode == .custom, let rgb = LilaColors.parseHex(customAccentHex) else { return false }
        let luminance = LilaColors.relativeLuminance(red: rgb.red, green: rgb.green, blue: rgb.blue)
        let light = LilaColors.contrastRatio(luminance, LilaColors.relativeLuminance(red: 246.0/255, green: 246.0/255, blue: 244.0/255))
        let dark = LilaColors.contrastRatio(luminance, LilaColors.relativeLuminance(red: 11.0/255, green: 11.0/255, blue: 13.0/255))
        return min(light, dark) < 3.0
    }

    func background(for scheme: ColorScheme) -> Color {
        NativeDesign.canvas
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

/// Legacy color names mapped onto the Native tokens. Small
/// amber text uses the deepened tintInk, never the tint itself.
enum LilaColors {
    /// Native amber tint (#B4791F / #E9B45C): selected tab, the
    /// current row, small marks. Never body text.
    static let brand = NativeDesign.tint
    static let brandLarge = NativeDesign.tint
    /// Amber deepened for small text (#8A5A12 light: 5.46:1 on
    /// canvas, 4.99:1 on well; #E9B45C dark: 10.44:1 on canvas).
    static let selectedInk = NativeDesign.tintInk
    static let ink = NativeDesign.ink
    static let muted = NativeDesign.ink2
    static let secondarySurface = NativeDesign.glassOpaque
    /// Selected-tab / segmented pill fill.
    static let selection = NativeDesign.well
    static let divider = NativeDesign.hairline
    /// Legacy decorative names, remapped to Native light tokens.
    static let lavender = NativeDesign.glow
    static let indigo = NativeDesign.tint
    static let auroraPink = NativeDesign.glow
    static let night = Color(red: 11.0 / 255, green: 11.0 / 255, blue: 13.0 / 255)
    /// Page canvas (name kept for existing call sites).
    static let lightBackground = NativeDesign.canvas
    static let success = NativeDesign.success
    static let warning = NativeDesign.tintInk
    static let error = NativeDesign.error
    /// Opaque glass stand-in (glass pre-composited over canvas).
    static let surface = NativeDesign.glassOpaque

    /// Primary fill is glow with ink text (DESIGN.md §4); the
    /// gradient names stay for source compatibility.
    static let primaryGradientStart = NativeDesign.glow
    static let primaryGradientMid = NativeDesign.glow
    static let primaryGradientEnd = NativeDesign.glow
    static let auroraGradient = LinearGradient(
        colors: [NativeDesign.glow, NativeDesign.glow],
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
    static let sectionTitle: Font = .subheadline.weight(.semibold)
    /// Feature-card titles step UP one rung to .headline (design
    /// plan 3.1; was .subheadline).
    static let cardTitle: Font = .headline.weight(.semibold)
    /// Primary reading text is .body (design plan 3.1; was
    /// .subheadline, one rung smaller than system apps).
    static let body: Font = .body
    static let caption: Font = .caption
    /// Data numbers: system font, tabular digits, medium weight.
    static let metric: Font = .title3.weight(.medium).monospacedDigit()
}

/// The single spacing scale for Aurora surfaces.
enum LilaSpacing {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 20
    static let cardRadius: CGFloat = NativeDesign.radiusPanel
    static let tileRadius: CGFloat = NativeDesign.radiusTile
    static let badgeRadius: CGFloat = 999
    static let minTapTarget: CGFloat = 44
}

/// Adaptive content width. Compact width (ordinary iPhone, Duo outer
/// display) keeps the phone column; regular width (Duo inner display,
/// iPad) uses the extra space instead of centering a phone-width
/// column with empty margins. Layout decisions key off size class,
/// never interface orientation: the Duo inner display does not honor
/// the supported-orientations list.
enum LilaLayout {
    /// SwiftUI reports the occupied edge of the current tab (or sheet),
    /// including the keyboard when present. Do not add a tab height again.
    static func noticeHeight(container: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        let available = max(0, container - max(0, top) - max(0, bottom))
        return min(available, max(LilaSpacing.minTapTarget, available * 0.4))
    }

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

/// The Aurora card: a floating frosted-glass panel (Native).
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
        content
            .padding(NativeDesign.panelPadding)
            .nativeGlassPanel(cornerRadius: cornerRadius)
    }
}

struct LilaAuroraBackground: View {
    var body: some View {
        NativeBackdrop()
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

/// The primary action: glow capsule, ink text (Native).
typealias LilaAuroraPrimaryButtonStyle = NativePrimaryButtonStyle

/// Secondary action: glass capsule, ink text (Native).
typealias LilaAuroraSecondaryButtonStyle = NativeSecondaryButtonStyle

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
        case .needsVerification: return "minus.circle"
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
            .background(LilaColors.selection, in: Capsule())
            .overlay {
                if colorSchemeContrast == .increased {
                    Capsule().stroke(status.color, lineWidth: 1)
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

/// A durable, in-page error. Only a caller's allowlisted diagnostic fields
/// are copied; never the message, file path or an underlying error.
struct LilaDiagnosticCard: View {
    let message: String
    let details: String
    let retry: (() -> Void)?
    @State private var copied = false
    @State private var expanded = false

    init(message: String, details: String, retry: (() -> Void)? = nil) {
        self.message = message
        self.details = details
        self.retry = retry
    }

    var body: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(LilaColors.error)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup(LilaCopy.localized("查看详情", "Details"), isExpanded: $expanded) {
                    Text(verbatim: details)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(minHeight: LilaSpacing.minTapTarget)
                Button {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": details]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                    copied = true
                } label: {
                    Label(copied ? LilaCopy.localized("已复制", "Copied")
                                 : LilaCopy.localized("复制脱敏诊断", "Copy Redacted Details"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: LilaSpacing.minTapTarget)
                }
                if let retry {
                    Button(LilaCopy.localized("重新尝试", "Retry"), action: retry)
                        .frame(minHeight: LilaSpacing.minTapTarget)
                }
            }
            .buttonStyle(.borderless)
            .font(LilaTypography.body)
            .lineLimit(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: details) { _, _ in copied = false }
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
                .foregroundStyle(NativeDesign.ink2)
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
        .nativeGlassPanel(cornerRadius: LilaSpacing.minTapTarget / 2)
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

/// Auto-dismiss timing for the message toast. A short result gets the
/// base delay; longer copy earns reading time at roughly 16 characters
/// per second, capped so a message never lingers. Pure and pinned by
/// tests so the toast cannot quietly become permanent again.
enum LilaToastTiming {
    static let minimumDismissDelay: TimeInterval = 3.5
    static let maximumDismissDelay: TimeInterval = 10
    static let swipeDismissThreshold: CGFloat = 48

    static func dismissDelay(characterCount: Int) -> TimeInterval {
        let extraCharacters = max(0, characterCount - 30)
        return min(maximumDismissDelay,
                   minimumDismissDelay + Double(extraCharacters) * 0.06)
    }
}

/// Document messages are untyped and can include failures. They float
/// as a solid bar over the bottom safe area — never as a translucent
/// panel parked over the content they describe (2026-12-27 device
/// report: the old glass banner sat on top of the Modified Values
/// rows, both layers unreadable, until manually dismissed). The bar
/// dismisses itself on `LilaToastTiming`, can be closed with a 44pt
/// target or a downward swipe, and is an overlay, so showing or
/// hiding it never shifts the page layout. Write outcomes that must
/// outlive the toast are also kept as a static line by the caller
/// (see `ModifiedValuesCard`). A blocked or hidden host must never
/// consume another host's message: while blocked the message stays
/// set and its dismiss timer does not run.
struct LilaMessageToastModifier: ViewModifier {
    @Binding var message: String?
    var blocked = false
    @State private var maximumHeight = LilaSpacing.minTapTarget
    @State private var dragOffset: CGFloat = 0

    private var isVisible: Bool { message != nil && !blocked }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if isVisible, let message {
                    toastBar(message)
                        .padding(.horizontal, LilaSpacing.medium)
                        .safeAreaPadding(.bottom, LilaSpacing.small)
                        .lilaContentWidth()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(LilaAnimation.standard, value: isVisible)
            // Observe only the outer container, not row frames or scroll offset.
            .onGeometryChange(for: CGFloat.self) { proxy in
                LilaLayout.noticeHeight(container: proxy.size.height, top: proxy.safeAreaInsets.top,
                                        bottom: proxy.safeAreaInsets.bottom)
            } action: { maximumHeight = $0 }
            .task(id: isVisible ? message : nil) {
                guard isVisible, let current = message else { return }
                do {
                    try await Task.sleep(for: .seconds(
                        LilaToastTiming.dismissDelay(characterCount: current.count)))
                } catch { return }
                guard !Task.isCancelled, message == current else { return }
                dismiss()
            }
            .onChange(of: message) { _, _ in dragOffset = 0 }
    }

    private func toastBar(_ message: String) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.small) {
            ViewThatFits(in: .vertical) {
                noticeText(message)
                ScrollView { noticeText(message) }
                    .id(message)
            }
            .frame(maxHeight: maximumHeight)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(LilaColors.ink)
                    .frame(width: 28, height: 28)
                    .background(NativeDesign.well, in: Circle())
                    .frame(width: LilaSpacing.minTapTarget, height: LilaSpacing.minTapTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(LilaCopy.localized("关闭提示", "Dismiss message"))
        }
        .padding(.leading, LilaSpacing.medium)
        .padding(.trailing, LilaSpacing.xSmall)
        .foregroundStyle(LilaColors.ink)
        // Solid surface, not the translucent glass panel: the bar
        // floats over scrolling content, so the text beneath must
        // never bleed through and compete with the message.
        .background {
            RoundedRectangle(cornerRadius: NativeDesign.radiusPanel, style: .continuous)
                .fill(NativeDesign.glassOpaque)
        }
        .overlay {
            RoundedRectangle(cornerRadius: NativeDesign.radiusPanel, style: .continuous)
                .stroke(NativeDesign.rim, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255).opacity(0.20),
                radius: 16, y: 8)
        .offset(y: dragOffset)
        .opacity(1 - min(Double(dragOffset) / 160, 0.6))
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { dragOffset = max(0, $0.translation.height) }
                .onEnded { value in
                    if value.translation.height > LilaToastTiming.swipeDismissThreshold {
                        dismiss()
                    } else {
                        withAnimation(LilaAnimation.standard) { dragOffset = 0 }
                    }
                })
    }

    private func dismiss() {
        withAnimation(LilaAnimation.standard) { message = nil }
    }

    private func noticeText(_ value: String) -> some View {
        Text(verbatim: value)
            .font(LilaTypography.body)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, LilaSpacing.medium)
    }
}

extension View {
    func lilaMessageToast(message: Binding<String?>, blocked: Bool = false) -> some View {
        modifier(LilaMessageToastModifier(message: message, blocked: blocked))
    }
}

struct LilaToastView: View {
    let toast: LilaToast

    var body: some View {
        Label(toast.message, systemImage: toast.systemImage)
            .font(LilaTypography.cardTitle)
            .padding(.horizontal, NativeDesign.panelPadding)
            .padding(.vertical, LilaSpacing.medium)
            .foregroundStyle(LilaColors.ink)
            .nativeGlassPanel(cornerRadius: NativeDesign.radiusPanel)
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
            .frame(width: NativeDesign.iconColumn, height: 24)
            .accessibilityLabel(status.title)
    }
}

struct LilaFeatureGlyph: View {
    let symbol: String
    var size: CGFloat = NativeDesign.iconColumn

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundStyle(NativeDesign.ink2)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A catalog registration alone cannot establish device eligibility.
/// Reserve checkmarks and success badges for measured results.
/// Home-only card (quick actions / recent / search): icon, name and
/// the honest status label — no summary line (58000063).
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
                    // Icon + name only: the one-line summary no
                    // longer renders on Home cards; it survives as
                    // the VoiceOver hint below.
                    if !compact { FeatureResultLabel(feature: feature) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !stacked { disclosure }
            }
            .frame(maxWidth: .infinity, minHeight: NativeDesign.rowHeight, alignment: .topLeading)
            .accessibilityElement(children: .combine)
            .accessibilityHint(feature.summary != feature.displayName ? feature.summary : "")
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
            .foregroundStyle(NativeDesign.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}
