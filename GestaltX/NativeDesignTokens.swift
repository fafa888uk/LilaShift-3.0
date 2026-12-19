// SPDX-License-Identifier: GPL-3.0-only
// Native design tokens (see DESIGN.md at the repository root).
// One source of truth for the mobile interface: warm-white canvas,
// cool mist + one warm glow at the top, floating frosted-glass
// panels (24/26/28 continuous corners), the system font, and
// exactly one soft amber tint. Legacy token names in
// AuroraDesignSystem / LiquidGlass / LilaUnifiedStyles map onto
// these values so every existing screen adopts Native without
// changing features, navigation or data.
import SwiftUI
import UIKit

enum NativeDesign {
    // MARK: Colors (light / dark per DESIGN.md §2)

    private static func adaptive(light: UInt32, dark: UInt32, alpha: CGFloat = 1,
                                 darkAlpha: CGFloat? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255,
                           alpha: isDark ? (darkAlpha ?? alpha) : alpha)
        })
    }

    static let canvas = adaptive(light: 0xF6F6F4, dark: 0x0B0B0D)
    static let well = adaptive(light: 0xECECE9, dark: 0x2A2A2E)
    static let hairline = adaptive(light: 0xDCDCD8, dark: 0x303034)
    static let ink = adaptive(light: 0x111113, dark: 0xF5F5F7)
    static let ink2 = adaptive(light: 0x6E6E73, dark: 0x98989F)
    static let ink3 = adaptive(light: 0xB4B4B9, dark: 0x4A4A50)
    /// The one tint: selected tab, the current row, small marks.
    static let tint = adaptive(light: 0xB4791F, dark: 0xE9B45C)
    /// Tint as light only: glows, area fills, the primary button.
    static let glow = adaptive(light: 0xF2C97A, dark: 0xF3CB84)
    static let mist = adaptive(light: 0xDCE5EB, dark: 0x141A20)
    static let glass = adaptive(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.72)
    static let glassClear = adaptive(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.50)
    /// Opaque stand-in for glass where translucency is unavailable
    /// (Reduce Transparency): glass over canvas, pre-composited.
    static let glassOpaque = adaptive(light: 0xFBFBFA, dark: 0x232326)
    static let rim = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, alpha: 0.65)
    /// Top-light sheen painted inside glass and across the
    /// backdrop's upper corner. Stronger in light appearance,
    /// where white on warm white needs help to read as light;
    /// a whisper in dark, where it would grey the canvas.
    static let sheen = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, alpha: 0.38, darkAlpha: 0.07)
    /// Neutral shade for the backdrop vignette and the glass
    /// panel's lower inner edge — depth without a second hue.
    static let shade = adaptive(light: 0x111113, dark: 0x000000, alpha: 0.05, darkAlpha: 0.32)
    /// Amber deepened for small text on canvas/glass/well so body
    /// text keeps AA contrast (5.46:1 / 5.71:1 / 4.99:1 light);
    /// the tint itself stays reserved for marks and icons.
    static let tintInk = adaptive(light: 0x8A5A12, dark: 0xE9B45C)
    static let error = adaptive(light: 0xC2452D, dark: 0xE08A76)
    static let success = adaptive(light: 0x3F7D58, dark: 0x7FBF9A)
    /// Label on a glow fill is ink in both appearances.
    static let onGlow = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255)

    // MARK: Metrics (DESIGN.md §4–§5)

    static let radiusTile: CGFloat = 24
    static let radiusPanel: CGFloat = 26
    static let radiusHero: CGFloat = 28
    static let pageMarginHero: CGFloat = 20
    static let pageMarginList: CGFloat = 16
    static let panelGap: CGFloat = 14
    static let panelPadding: CGFloat = 18
    static let rowHeight: CGFloat = 54
    static let rowHeightTwoLine: CGFloat = 66
    static let iconColumn: CGFloat = 30
    static let toolbarCircle: CGFloat = 44
    static let tabBarHeight: CGFloat = 62
    static let primaryButtonHeight: CGFloat = 50
    static let bottomContentPadding: CGFloat = 100

    // MARK: Type (system font only; figures medium, never bold)

    static let largeTitle: Font = .largeTitle.weight(.bold)
    static let statement: Font = .title3.weight(.semibold)
    static let rowTitle: Font = .body
    static let rowTitleCurrent: Font = .body.weight(.semibold)
    static let subLine: Font = .subheadline
    static let label: Font = .subheadline.weight(.semibold)
    static let caption: Font = .caption
    static func figure(_ size: CGFloat) -> Font {
        .system(size: size, weight: .medium)
    }
}

/// The atmosphere behind every screen: canvas, a cool mist
/// fading over the top third, and one soft warm glow at the
/// top-right. 58000004 rollback: the 58000003 multi-layer
/// backdrop (sheen, cool pool, warm wash, vignette, parallax)
/// cost scroll frames on device, so this is back to the two
/// static gradients that held 120Hz. Never flat, never a photo.
struct NativeBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                NativeDesign.canvas
                LinearGradient(colors: [NativeDesign.mist.opacity(0.9), NativeDesign.mist.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 330)
                    .frame(maxHeight: .infinity, alignment: .top)
                RadialGradient(colors: [NativeDesign.glow.opacity(0.34), NativeDesign.glow.opacity(0)],
                               center: .center, startRadius: 0, endRadius: 250)
                    .frame(width: 500, height: 500)
                    .position(x: proxy.size.width * 0.92, y: 85)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Floating frosted-glass panel: translucent fill over blur, a
/// half-point top-lit rim, and one light shadow. 58000004
/// rollback: sheen/bevel overlays and the two-step shadow from
/// 58000003 are gone; shadow radius 12 -> 6 (30pt in 5.7.0 and
/// the layered 58000003 both dropped scroll frames).
private struct NativeGlassPanel: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let opaque = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency,
                                                      lightweight: lightweight)
        return content
            .background {
                if opaque {
                    shape.fill(NativeDesign.glassOpaque)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(NativeDesign.glass))
                }
            }
            .overlay(shape.stroke(
                LinearGradient(colors: [NativeDesign.rim, NativeDesign.rim.opacity(0.35)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.5).allowsHitTesting(false))
            .shadow(color: Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255)
                        .opacity(opaque ? 0 : 0.05),
                    radius: 6, y: 3)
    }
}

extension View {
    func nativeGlassPanel(cornerRadius: CGFloat = NativeDesign.radiusPanel) -> some View {
        modifier(NativeGlassPanel(cornerRadius: cornerRadius))
    }
}

/// The single primary action: a glow capsule with ink text.
struct NativePrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        return configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? NativeDesign.onGlow : NativeDesign.ink3)
            .frame(maxWidth: .infinity, minHeight: NativeDesign.primaryButtonHeight)
            .background(isEnabled ? NativeDesign.glow : NativeDesign.well, in: Capsule())
            .overlay(Capsule().stroke(NativeDesign.rim, lineWidth: 0.5).allowsHitTesting(false))
            .scaleEffect(configuration.isPressed && animate ? LilaMotion.pressScale : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(animate ? LilaMotion.press : nil, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, newValue in
                newValue && !lightweight
            }
    }
}

/// Secondary action: a glass capsule with ink text.
struct NativeSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lilaLightweightEffects) private var lightweight

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        return configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(NativeDesign.ink)
            .frame(minHeight: NativeDesign.primaryButtonHeight)
            .padding(.horizontal, NativeDesign.panelPadding)
            .nativeGlassPanel(cornerRadius: NativeDesign.primaryButtonHeight / 2)
            .scaleEffect(configuration.isPressed && animate ? LilaMotion.pressScale : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(animate ? LilaMotion.press : nil, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in
                pressed && !lightweight
            }
    }
}
