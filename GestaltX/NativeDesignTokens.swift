// SPDX-License-Identifier: GPL-3.0-only
// Native design tokens (see DESIGN.md at the repository root).
// One source of truth for the mobile interface: warm-white canvas,
// cool mist + one warm glow at the top, floating frosted-glass
// panels (24/26/28 continuous corners), the system font, and
// one adaptive violet tint. Legacy token names in
// AuroraDesignSystem / LiquidGlass / LilaUnifiedStyles map onto
// these values so every existing screen adopts Native without
// changing features, navigation or data.
import SwiftUI
import UIKit

enum NativeDesign {
    // MARK: Colors (light / dark per DESIGN.md §2)

    static func adaptive(light: UInt32, dark: UInt32, alpha: CGFloat = 1,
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
    static let tint = adaptive(light: 0x6544CA, dark: 0xBCA7FF)
    static let onTint = adaptive(light: 0xFFFFFF, dark: 0x1A1232)
    /// UIKit prominent controls supply a white label; unlike a selected
    /// glyph, their fill must stay saturated even in dark appearance.
    static let prominentFill = adaptive(light: 0x6544CA, dark: 0x7B59D8)
    /// Tint as light only: glows, area fills, the primary button.
    static let glow = adaptive(light: 0xCFB8FF, dark: 0xBBA0FF)
    static let mist = adaptive(light: 0xDDDFFF, dark: 0x202247)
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
    /// Violet deepened for small text on canvas/glass/well;
    /// the tint itself stays reserved for marks and icons.
    static let tintInk = adaptive(light: 0x5134B0, dark: 0xC3B3FF)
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
    @Environment(\.liveStyle) private var live
    @Environment(\.lilaLightweightEffects) private var light
    @Environment(\.accessibilityReduceTransparency) private var solid
    private var glow: Color {
        switch live.accent {
        case .lavender: return NativeDesign.adaptive(light: 0xD6C3FA, dark: 0xA990DA)
        case .lilac: return NativeDesign.adaptive(light: 0xE2CEF8, dark: 0xC3A4D8)
        case .iris: return NativeDesign.adaptive(light: 0xC4C1FA, dark: 0xA29AE0)
        case nil: return NativeDesign.glow
        }
    }
    // Restored to the device-accepted 58000050 backdrop in
    // 60000009 (audit M2): canvas + one mist wash + one warm
    // glow. The 65-line run had grown the stack to six layers
    // (three-stop mist, diagonal sheen, cool pool, warm wash,
    // three-stop glow, vignette), which changed the page's
    // light distribution away from the accepted appearance.
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if live.canvas == .mist {
                    NativeDesign.adaptive(light: 0xF7F5FC, dark: 0x100E15)
                } else { NativeDesign.canvas }
                if !solid && !light {
                LinearGradient(colors: [NativeDesign.mist.opacity(0.9), NativeDesign.mist.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 330)
                    .frame(maxHeight: .infinity, alignment: .top)
                RadialGradient(colors: [glow.opacity(0.34), glow.opacity(0)],
                               center: .center, startRadius: 0, endRadius: 250)
                    .frame(width: 500, height: 500)
                    .position(x: proxy.size.width * 0.92, y: 85)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Whether glass panels render inside a scrolling container.
/// Scrolling surfaces set this once on the container; panels
/// inside then use the list shadow (below) instead of the wide
/// standing shadow, because a soft shadow on a translucent card
/// forces an offscreen alpha pass per card per frame — with
/// 15–25 cards on the scroll path that is the linear cost
/// behind scroll hitches (PERF-AUDIT P1-2). Standing surfaces
/// (heroes, single cards, sheets) keep the wide shadow.
private struct LilaScrollingCardsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var lilaScrollingCards: Bool {
        get { self[LilaScrollingCardsKey.self] }
        set { self[LilaScrollingCardsKey.self] = newValue }
    }
}

extension View {
    /// Marks a scrolling container's content so its glass
    /// panels use the cheap list shadow. Apply on the scroll
    /// content, not per card.
    func lilaScrollingCards() -> some View {
        environment(\.lilaScrollingCards, true)
    }
}

/// Floating frosted-glass panel: translucent fill over blur, a
/// half-point top-lit rim, and the one soft wide shadow.
/// `shadowed: false` renders the backdrop form — same fill and
/// rim, no shadow at all — for very tall grouped surfaces whose
/// shadow would rasterize as one giant offscreen pass when the
/// group scrolls in (PERF-AUDIT P1-3).
private struct NativeGlassPanel: ViewModifier {
    @Environment(\.liveStyle) private var live
    let cornerRadius: CGFloat
    var shadowed: Bool = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight
    @Environment(\.lilaScrollingCards) private var scrollingCards

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let opaque = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency,
                                                      lightweight: lightweight)
        // Baseline fill, verified against the shipped 58000050
        // code (commit d988c26, CURRENT_PROJECT_VERSION 58000050):
        // a pre-composited translucent gradient — glass 0.72 at
        // the top edge settling to glassClear 0.50 at the bottom.
        // The gradient was introduced in 58000005 in place of
        // ultraThinMaterial (the backdrop is smooth gradients
        // with no detail to blur, so the frosted look is the
        // same while scrolling no longer samples a backdrop
        // blur for every card on screen) and was still the
        // shipped form in the device-accepted 58000050 build.
        // The 60000009 audit (M1) worked from a 58000002
        // approximate snapshot, misread the material form as
        // the baseline and "restored" it; that restoration is
        // the deviation, reverted here. The 58000050 panel's
        // sheen / inner-bevel overlays and per-card
        // compositingGroup are deliberately not restored:
        // compositing every card cost scroll frames on device
        // (5.7.0 feedback), and the accepted look does not
        // depend on them.
        return content
            .background {
                if opaque || live.material == .solid {
                    shape.fill(NativeDesign.glassOpaque)
                } else {
                    shape.fill(LinearGradient(
                        colors: [NativeDesign.glass, NativeDesign.glassClear],
                        startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay(shape.stroke(
                LinearGradient(colors: [NativeDesign.rim, NativeDesign.rim.opacity(Double(live.rimPercent ?? 35) / 100)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.5).allowsHitTesting(false))
            // Small radius: a 30pt shadow on every card caused
            // scroll frame drops on device (5.7.0 feedback).
            // Inside a scrolling container the shadow drops to
            // the list grade (radius 3, y 1): the depth read
            // survives at a fraction of the offscreen cost
            // (PERF-AUDIT P1-2). Standing panels keep radius 12.
            // Backdrop-form panels skip the shadow entirely.
            .shadow(color: Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255)
                        .opacity(opaque || !shadowed ? 0 : 0.07),
                    radius: scrollingCards ? 3 : 12, y: scrollingCards ? 1 : 5)
    }
}

extension View {
    func nativeGlassPanel(cornerRadius: CGFloat = NativeDesign.radiusPanel) -> some View {
        modifier(NativeGlassPanel(cornerRadius: cornerRadius))
    }

    /// The backdrop form of the glass panel: identical fill and
    /// rim, no shadow. For tall grouped surfaces (tool-directory
    /// group panels) where a shadow would rasterize as one giant
    /// offscreen pass at the group boundary (PERF-AUDIT P1-3).
    func nativeGlassBackdrop(cornerRadius: CGFloat = NativeDesign.radiusPanel) -> some View {
        modifier(NativeGlassPanel(cornerRadius: cornerRadius, shadowed: false))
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
                newValue && !lightweight && MotionPreferences.feedback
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
                pressed && !lightweight && MotionPreferences.feedback
            }
    }
}
