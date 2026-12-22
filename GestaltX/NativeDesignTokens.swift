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
    static let glass = adaptive(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.94)
    static let glassClear = adaptive(light: 0xFFFFFF, dark: 0x2C2C30, alpha: 0.90)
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
    /// Extra bottom clearance for scroll content that lives under
    /// the floating iOS 26 search capsule (Home's `.searchable`
    /// docks at the bottom and overlays the last cards when the
    /// content only carries `panelGap` of bottom padding, as seen
    /// in the 58000065 #27 home render).
    static let searchCapsuleClearance: CGFloat = 64
    static let primaryButtonHeight: CGFloat = 50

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

/// The atmosphere behind every screen (DESIGN.md §4): canvas,
/// a cool mist fading over the top third, one soft warm glow
/// at the top-right, a faint cool pool low on the left and a
/// diagonal sheen, so the page reads as light in a room
/// rather than a flat sheet. Every layer is a static gradient
/// — no blur filters, no per-frame work — and lightweight
/// mode (low power / thermal pressure) drops to mist + glow.
/// `parallax` drifts the light layers a few points as the
/// page scrolls (bucketed by the caller, never per frame);
/// the canvas itself never moves, so no edge can show.
/// Never flat, never a photo.
struct NativeBackdrop: View {
    @Environment(\.lilaLightweightEffects) private var lightweight
    // 58000005: every 58000003 layer stays, but the stack is
    // fully static (no parallax drift, no animation) and
    // rasterized once via drawingGroup below, so scrolling
    // composites a single texture instead of re-shading six
    // full-screen gradients per frame.
    private var drift: CGFloat { 0 }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                NativeDesign.canvas
                // Cool mist, three stops so the fade has no
                // visible terminator where it meets the canvas.
                LinearGradient(stops: [
                    .init(color: NativeDesign.mist.opacity(0.95), location: 0),
                    .init(color: NativeDesign.mist.opacity(0.45), location: 0.55),
                    .init(color: NativeDesign.mist.opacity(0), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                    .frame(height: 380)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(y: drift)
                if !lightweight {
                    // Diagonal daylight from the upper-left,
                    // counterweight to the warm pool on the right.
                    LinearGradient(stops: [
                        .init(color: NativeDesign.sheen, location: 0),
                        .init(color: NativeDesign.sheen.opacity(0), location: 0.55),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .offset(y: drift)
                    // Faint cool pool low on the left: the far
                    // layer, so it drifts at half the parallax.
                    RadialGradient(stops: [
                        .init(color: NativeDesign.mist.opacity(0.5), location: 0),
                        .init(color: NativeDesign.mist.opacity(0), location: 1),
                    ], center: .center, startRadius: 0, endRadius: 300)
                        .frame(width: 600, height: 600)
                        .position(x: proxy.size.width * 0.02,
                                  y: proxy.size.height * 0.92 + drift * 0.5)
                    // Warm wash rising from the bottom edge,
                    // the glow's reflection rather than a fill.
                    LinearGradient(stops: [
                        .init(color: NativeDesign.glow.opacity(0), location: 0.62),
                        .init(color: NativeDesign.glow.opacity(0.13), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
                // The one warm glow, three-stop falloff with a
                // bright core, clear of where titles sit.
                RadialGradient(stops: [
                    .init(color: NativeDesign.glow.opacity(0.42), location: 0),
                    .init(color: NativeDesign.glow.opacity(0.18), location: 0.42),
                    .init(color: NativeDesign.glow.opacity(0), location: 1),
                ], center: .center, startRadius: 0, endRadius: 260)
                    .frame(width: 520, height: 520)
                    .position(x: proxy.size.width * 0.92, y: 85 + drift)
                if !lightweight {
                    // Vignette: corners settle a shade darker so
                    // glass panels in the middle carry the light.
                    RadialGradient(stops: [
                        .init(color: NativeDesign.shade.opacity(0), location: 0.55),
                        .init(color: NativeDesign.shade, location: 1),
                    ], center: .center, startRadius: 0,
                       endRadius: max(proxy.size.width, proxy.size.height) * 0.85)
                }
            }
            .drawingGroup(opaque: true)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Floating frosted-glass panel: translucent fill over blur,
/// a top-light sheen inside the glass, a half-point top-lit
/// rim with a finer inner edge, and a two-step shadow
/// (tight contact + soft ambient). Depth comes from these
/// static gradients and strokes, not from larger blur: the
/// ambient shadow stays at the 12pt radius the 5.7.0 scroll
/// feedback settled on, and opaque surfaces (Reduce
/// Transparency / lightweight) keep only a whisper of
/// contact shadow so panels still separate from the canvas.
private struct NativeGlassPanel: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let opaque = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency,
                                                      lightweight: lightweight)
        let shadowInk = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255)
        return content
            .background {
                if opaque {
                    shape.fill(NativeDesign.glassOpaque)
                } else {
                    // Glass lit from above: denser at the top
                    // edge, clearer toward the bottom.
                    // 58000005: pre-composited gradient instead
                    // of ultraThinMaterial — the backdrop is
                    // smooth gradients with no detail to blur,
                    // so the frosted look is identical while
                    // scrolling no longer samples a backdrop
                    // blur for every card on screen.
                    shape.fill(LinearGradient(
                        colors: [NativeDesign.glass, NativeDesign.glassClear],
                        startPoint: .top, endPoint: .bottom))
                }
            }
            // Sheen inside the top third, clipped to the panel:
            // the highlight a real glass edge catches.
            .overlay {
                shape.fill(LinearGradient(stops: [
                    .init(color: NativeDesign.sheen.opacity(opaque ? 0.45 : 0.8), location: 0),
                    .init(color: NativeDesign.sheen.opacity(0), location: 0.38),
                ], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            // Outer rim, brightest where the light hits.
            .overlay(shape.stroke(
                LinearGradient(colors: [NativeDesign.rim, NativeDesign.rim.opacity(0.25)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.5).allowsHitTesting(false))
            // Inner edge: a second, finer line just inside the
            // rim, white at the top settling to shade at the
            // bottom — the bevel that makes the panel read as
            // a slab of glass rather than a tinted rectangle.
            .overlay(shape.inset(by: 0.75).stroke(
                LinearGradient(colors: [NativeDesign.rim.opacity(0.4),
                                        NativeDesign.shade.opacity(0.55)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.5).allowsHitTesting(false))
            // One shadow, composited first so the panel's
            // sheen/bevel/rim stack rasterizes as a single
            // layer and the shadow is cast once. Radius 8:
            // 30pt (5.7.0) and the two-step 58000003 shadow
            // both dropped scroll frames on device.
            .compositingGroup()
            .shadow(color: shadowInk.opacity(opaque ? 0.03 : 0.06), radius: 8, y: 4)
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
            // Top-light sheen inside the capsule, same light
            // as the glass panels, so the one glow button
            // belongs to the same room.
            .overlay {
                Capsule().fill(LinearGradient(stops: [
                    .init(color: NativeDesign.sheen.opacity(isEnabled ? 0.9 : 0.4), location: 0),
                    .init(color: NativeDesign.sheen.opacity(0), location: 0.55),
                ], startPoint: .top, endPoint: .bottom))
                    .allowsHitTesting(false)
            }
            .overlay(Capsule().stroke(NativeDesign.rim, lineWidth: 0.5).allowsHitTesting(false))
            // The glow casts a little of itself; pressing
            // settles the button into its own light.
            .shadow(color: NativeDesign.glow.opacity(isEnabled && !lightweight
                        ? (configuration.isPressed ? 0.25 : 0.45) : 0),
                    radius: configuration.isPressed ? 4 : 8,
                    y: configuration.isPressed ? 1 : 3)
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
