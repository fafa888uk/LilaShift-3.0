// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 LilaShift
// LilaShift original: light-lavender Liquid Glass design system.
// Maintainer: @steam8871. Not derived from upstream GestaltX code.
// W11 (LilaShift 5.0.0 Wave 2): the lavender glass now adapts to
// dark mode — the tint, the page background and the opaque
// Reduce-Transparency fallback all read the current color scheme.
// The 4.2.0 "forced light" decision this file used to encode is
// superseded by the task-book requirement (three appearance modes,
// default light); see records/wave2-w11-liquidglass.md.
import SwiftUI
import UIKit

/// Liquid Glass design system for the Tools home, preset groups and change
/// review pages. Presentation only: no preset, staging, backup or write
/// behavior lives here.
///
/// The system prefers the native iOS 26 glass APIs (`glassEffect`,
/// `GlassEffectContainer`). The deployment target is iOS 26, so the APIs
/// are available, but every glass surface still has an explicit fallback:
/// SwiftUI Material plus a hairline stroke and a soft shadow, used when
/// the SDK check fails or when the user turned on Reduce Transparency
/// (in which case the fallback is an opaque system background instead of
/// any blur — `Color.lilaOpaqueSurface`, which follows the appearance
/// mode). Reduce Motion disables press-scale and transition
/// animations; Dynamic Type is honored by the callers (adaptive grids
/// collapse to one column at accessibility sizes).
enum GlassTokens {
    static let cornerRadius: CGFloat = 20
    static let smallRadius: CGFloat = 14
    static let tileRadius: CGFloat = 18
    static let barRadius: CGFloat = 22
    static let borderOpacity: Double = 0.35
    static let shadowOpacity: Double = 0.12
    /// The corner radius of the main diagnostic cards on the home.
    /// Every full card uses this (not a per-card literal) so the
    /// radius stays uniform when the design is adjusted.
    static let cardRadius: CGFloat = 22
    /// The vertical spacing between sections inside a card.
    static let cardSpacing: CGFloat = 14
    /// The spacing between items in a horizontal row, and between
    /// blocks in a vertical stack that is not a card section (card
    /// sections use `cardSpacing`). One source of truth so row
    /// spacing does not drift per card.
    static let rowSpacing: CGFloat = 12
    /// Light-purple glass tint for hero cards. W11 made the
    /// underlying lavenderGlass adaptive; DVT (5.1.0) stops
    /// deriving the hero tint from it: the dark variant is its
    /// own card colour (#402E66 at 65% opacity), one step
    /// brighter than the dark page bottom (#1A1429, 1.53:1) and
    /// darker than the accent, so hero cards stop melting into
    /// the page. The light variant is byte-identical to the old
    /// value (lavenderGlass light #EAE1FF at 65% opacity).
    /// Rendered glass is translucent, so the 1.53:1 figure is a
    /// colour-value step, not a measured pixel contrast; the
    /// screenshot is the final check.
    static let heroTint: Color = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.25, green: 0.18, blue: 0.40, alpha: 0.65)
            : UIColor(red: 0.92, green: 0.88, blue: 1.0, alpha: 0.65)
    })
    /// The inner padding of a card's content (the inset from the
    /// glass edge to the text). The cards apply this to their outer
    /// stack; the glass itself adds no padding, so the value lives
    /// here as the single source of truth.
    static let cardPadding: CGFloat = 16
    /// The icon pedestal sizes: full cards use `iconSize`, feature
    /// rows and progress cards use `iconSizeSmall`, compact apply
    /// steps use `iconSizeCompact`. One source of truth; callers
    /// read these, not literals.
    static let iconSize: CGFloat = 44
    static let iconSizeSmall: CGFloat = 40
    static let iconSizeCompact: CGFloat = 36
    /// Page and section layout: the outer page margin, the spacing
    /// between home sections, the grid spacing between tiles, and
    /// the minimum height of a destination tile.
    static let pageMargin: CGFloat = 16
    static let sectionSpacing: CGFloat = 20
    static let gridSpacing: CGFloat = 12
    static let tileMinHeight: CGFloat = 106
    /// The inner padding of a category tile's content.
    static let tilePadding: CGFloat = 12
    /// Title / subtitle / detail text styles for card headers, as
    /// one source of truth so card headers do not drift per card.
    static let cardTitleFont: Font = .headline
    static let cardSubtitleFont: Font = .subheadline
    static let cardDetailFont: Font = .caption
    /// Status colors, as one source of truth: success green,
    /// warning orange, danger red. A status text and its fill
    /// always use the same token. DVT (5.1.0): each is trait
    /// adaptive — the light variant is the system colour (the
    /// same value the old fixed `.green` / `.orange` / `.red`
    /// resolved to), the dark variant is brightened so status
    /// text stays readable on dark cards (dark contrasts vs
    /// #1A1429: success 10.25:1, warning 10.70:1, danger
    /// 6.46:1; the light variants keep their pre-existing
    /// contrast, which was never AA on a light card and is
    /// frozen by the light-value rule, not re-graded here).
    static let successColor: Color = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1.0)
            : .systemGreen
    })
    static let warningColor: Color = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1.0)
            : .systemOrange
    })
    static let dangerColor: Color = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.97, green: 0.44, blue: 0.44, alpha: 1.0)
            : .systemRed
    })
    /// Minimum tap height for text buttons in the catalog manager
    /// (44pt, the platform minimum). The primary glass button keeps
    /// its own padding-based height and is untouched.
    static let buttonMinHeight: CGFloat = 44
    /// Cards and sections are leading-aligned; the value lives here
    /// so a section that needs centered content says so explicitly.
    static let cardAlignment: HorizontalAlignment = .leading
}

extension Color {
    /// Primary lavender accent. DVT (5.1.0): trait adaptive.
    /// Light is the W11 value #8652DC darkened by one green
    /// step (0.32 -> 0.31, fix11): the frozen value measured
    /// 4.4785:1 on the real light page (0.96, 0.95, 1.0), not
    /// the 4.51:1 the comment claimed (that figure used the
    /// exact #F6F3FF hex, which the app never renders). The
    /// nudge keeps the hue and reaches 4.56:1 on the page and
    /// 5.03:1 on a white card. Dark is brightened to #9B6BF0 —
    /// same hue, 4.89:1 on the dark page #1A1429 and 4.65:1 on
    /// the dark card #1C1C21, so purple text and icons pass AA
    /// in dark mode. White button text on the dark accent is
    /// 3.65:1 (headline semibold counts as large text, 3:1 bar);
    /// the button gradient's dark end (#8A6CFF) is 3.70:1.
    static let gestaltAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.61, green: 0.42, blue: 0.94, alpha: 1.0)
            : UIColor(red: 0.53, green: 0.31, blue: 0.86, alpha: 1.0)
    })

    /// Soft periwinkle for the two blue-ish category/preset tints, so
    /// icons keep a slight colour distinction without system blue.
    /// DVT (5.1.0): trait adaptive. Light keeps #7370E0; dark is
    /// brightened to #8B8CF5 (6.09:1 on #1A1429).
    static let lavenderBlue = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.55, green: 0.55, blue: 0.96, alpha: 1.0)
            : UIColor(red: 0.45, green: 0.42, blue: 0.88, alpha: 1.0)
    })

    /// Light-purple glass tint (#EAE1FF in light mode). W11:
    /// adaptive — a deep purple in dark mode, so hero cards and
    /// the home-wallpaper gradient stay readable instead of
    /// glowing light lavender on a dark page.
    static let lavenderGlass = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.13, blue: 0.26, alpha: 1.0)
            : UIColor(red: 0.92, green: 0.88, blue: 1.0, alpha: 1.0)
    })

    /// Opaque surface for the places glass cannot go (the Reduce
    /// Transparency fallback in `GlassCard` and `GlassBackground`).
    /// W11: white in light mode, dark gray in dark mode — the old
    /// fixed white made those surfaces glare in dark mode.
    static let lilaOpaqueSurface = Color(uiColor: UIColor { traits in
        // Design plan 3.3: converged with `LilaColors.surface` —
        // dark #1B1A28, light #FFFFFF. One opaque surface token
        // for both design systems.
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.106, green: 0.102, blue: 0.157, alpha: 1.0)
            : UIColor.white
    })

    /// Deep purple end of the primary-button gradient. DVT
    /// (5.1.0): trait adaptive. Light keeps #643ACB; dark is
    /// brightened to #8A6CFF (4.82:1 on #1A1429, white text on
    /// it 3.70:1), so the button keeps an edge against the dark
    /// page instead of melting into it.
    static let lavenderDeep = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.54, green: 0.42, blue: 1.0, alpha: 1.0)
            : UIColor(red: 0.39, green: 0.23, blue: 0.80, alpha: 1.0)
    })
}

/// Light-lavender page background (#F6F3FF family) with a few soft,
/// static lavender light spots. W11: in dark mode the gradient is a
/// deep purple-black with the same spots dimmed, so the page stays
/// dark instead of glowing light. When Reduce Transparency is on,
/// the spots disappear and the background is the opaque adaptive
/// surface (`Color.lilaOpaqueSurface`).
struct GlassBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight
    @Environment(\.colorScheme) private var colorScheme

    private var gradientColors: [Color] {
        if colorScheme == .dark {
            return [Color(red: 0.10, green: 0.08, blue: 0.16),
                    Color(red: 0.13, green: 0.10, blue: 0.22),
                    Color(red: 0.08, green: 0.07, blue: 0.14)]
        }
        return [Color(red: 0.96, green: 0.95, blue: 1.0),
                Color(red: 0.94, green: 0.91, blue: 1.0),
                Color(red: 0.92, green: 0.88, blue: 1.0)]
    }

    var body: some View {
        if LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight) {
            Color.lilaOpaqueSurface.ignoresSafeArea()
        } else {
            ZStack {
                LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                // DVT (5.1.0): the light spots keep their W11
                // opacities; the dark spots get their own, higher
                // opacities, so the deep page keeps some depth
                // instead of reading as flat purple-black.
                // 5.1.3: the spots were previously three Circles with
                // blur radii of 80-90pt. A live blur on a full-screen
                // background is re-composited while scrolling and was
                // a prime suspect in the 5.1.2 scroll frame drops.
                // A radial gradient reaches the same soft falloff with
                // a static raster: same centers, same peak opacities,
                // frames widened by the old blur diameter so the
                // falloff still reaches zero at the edge.
                Circle()
                    .fill(RadialGradient(
                        colors: [Color.purple.opacity(colorScheme == .dark ? 0.20 : 0.10),
                                 Color.purple.opacity(0)],
                        center: .center, startRadius: 0, endRadius: 250))
                    .frame(width: 500, height: 500)
                    .offset(x: -140, y: -260)
                Circle()
                    .fill(RadialGradient(
                        colors: [Color.gestaltAccent.opacity(colorScheme == .dark ? 0.18 : 0.08),
                                 Color.gestaltAccent.opacity(0)],
                        center: .center, startRadius: 0, endRadius: 230))
                    .frame(width: 460, height: 460)
                    .offset(x: 150, y: 180)
                Circle()
                    .fill(RadialGradient(
                        colors: [Color.purple.opacity(colorScheme == .dark ? 0.12 : 0.05),
                                 Color.purple.opacity(0)],
                        center: .center, startRadius: 0, endRadius: 190))
                    .frame(width: 380, height: 380)
                    .offset(x: 120, y: -80)
            }
            .ignoresSafeArea()
        }
    }
}

/// A content-layer card. Design plan 3.3: no longer glass — it
/// renders the shared opaque surface token with a hairline stroke,
/// converged with the Aurora `LilaGlassCard`. (The type name is
/// kept: dozens of call sites wrap content in `GlassCard`, and the
/// rename is not worth the churn.)
struct GlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let tint: Color?
    let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(cornerRadius: CGFloat = GlassTokens.cornerRadius, tint: Color? = nil,
         @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint,
                                        reduceTransparency: reduceTransparency))
    }
}

private struct GlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let reduceTransparency: Bool

    @Environment(\.lilaLightweightEffects) private var lightweight

    func body(content: Content) -> some View {
        // Design plan 3.3 (High fix): content-layer cards are NOT
        // glass. `GlassCard` and the Aurora `LilaGlassCard` converge
        // on the one opaque surface token (dark #1B1A28 / light
        // #FFFFFF) with a hairline separator stroke. Glass remains
        // only on the functional layer — tab bar, toolbars, bottom
        // action bars (`GlassBottomBar`), sheets / popovers /
        // alerts, and clear glass over media. The `tint` parameter
        // is kept for source compatibility; it no longer tints a
        // glass surface. Reduce Transparency needs no special case
        // here any more: the surface is always opaque.
        _ = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(Color.lilaOpaqueSurface, in: shape)
            .overlay(shape.stroke(Color(uiColor: .separator), lineWidth: 1))
    }
}

/// Functional-layer glass (design plan 3.3): the ONLY glass left in
/// the legacy system, for floating action bars. Reduce
/// Transparency (or the lightweight-effects policy) falls back to
/// the opaque surface token, so every retained glass surface is
/// covered by `LilaEffectsPolicy`.
private struct FunctionalGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    @ViewBuilder
    func body(content: Content) -> some View {
        let opaque = LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            content
                .background(opaque ? Color.lilaOpaqueSurface : .clear, in: shape)
                .glassEffect(opaque ? .identity : .regular, in: shape)
        } else if opaque {
            content.background(Color.lilaOpaqueSurface, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

/// Primary button in a purple glass gradient (#8652DC → #643ACB).
/// Used for the one-tap unlock / apply actions. Press feedback scales
/// slightly and dims; Reduce Motion turns the scale off.
struct GlassPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        let provideFeedback = !lightweight
        return configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background { glassBackground }
            .clipShape(RoundedRectangle(cornerRadius: GlassTokens.smallRadius))
            .overlay(RoundedRectangle(cornerRadius: GlassTokens.smallRadius)
                .stroke(.white.opacity(0.4), lineWidth: 0.5))
            .shadow(color: lightweight ? .clear : Color.gestaltAccent.opacity(0.35),
                    radius: lightweight ? 0 : 10, y: lightweight ? 0 : 4)
            .scaleEffect(configuration.isPressed && animate ? LilaMotion.pressScale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(animate ? LilaMotion.quick : nil, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, newValue in
                newValue && provideFeedback
            }
    }

    private var glassBackground: some View {
        Group {
            if LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight) {
                Color.lavenderDeep
            } else {
                LinearGradient(colors: [Color.gestaltAccent, Color.lavenderDeep],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
    }
}

/// Secondary glass button (DVT 5.1.0): translucent card-tinted
/// fill with token text, no accent fill — for "recheck / later
/// / forget / export" actions next to a primary button. Same
/// shape language as `GlassPrimaryButtonStyle`, token colours
/// only so it follows the dark-mode token layer.
struct GlassSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.lilaLightweightEffects) private var lightweight

    func makeBody(configuration: Configuration) -> some View {
        let animate = LilaEffectsPolicy.animateControls(reduceMotion: reduceMotion, lightweight: lightweight)
        let provideFeedback = !lightweight
        return configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background { glassBackground }
            .clipShape(RoundedRectangle(cornerRadius: GlassTokens.smallRadius))
            .overlay(RoundedRectangle(cornerRadius: GlassTokens.smallRadius)
                .stroke(.primary.opacity(0.18), lineWidth: 0.5))
            .scaleEffect(configuration.isPressed && animate ? LilaMotion.pressScale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(animate ? LilaMotion.quick : nil, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, newValue in
                newValue && provideFeedback
            }
    }

    private var glassBackground: some View {
        Group {
            if LilaEffectsPolicy.opaqueSurfaces(reduceTransparency: reduceTransparency, lightweight: lightweight) {
                GlassTokens.heroTint
            } else {
                GlassTokens.heroTint.opacity(0.65)
            }
        }
    }
}

/// A feature icon on a translucent glass pedestal, tinted per category.
/// Used for preset rows and category tiles so every icon shares one look.
/// DVT (5.1.0, R5): the fill and stroke opacities split by mode —
/// 0.16 / 0.35 in light (frozen), 0.28 / 0.55 in dark, so the
/// pedestal stays visible on a dark card instead of washing out.
struct GlassIconPedestal: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = GlassTokens.iconSize

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(colorScheme == .dark ? 0.28 : 0.16), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(tint.opacity(colorScheme == .dark ? 0.55 : 0.35), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// Small status pill: Configured (green), Not Configured (gray),
/// Pending (orange), Unsupported (red), Enabled (blue). The text and the
/// translucent fill always come from the same tint so contrast is kept.
/// DVT (5.1.0, R6): the fill and stroke opacities split by mode —
/// 0.14 / 0.30 in light (frozen), 0.26 / 0.50 in dark, so the pill
/// keeps its colour on a dark card instead of washing to a hairline.
struct GlassStatusBadge: View {
    let text: String
    let tint: Color

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(colorScheme == .dark ? 0.26 : 0.14), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(colorScheme == .dark ? 0.50 : 0.3), lineWidth: 0.5))
    }
}

/// A two-column category tile for the Tools home: glass pedestal icon,
/// title, one-line example, and a chevron. The whole tile is the link.
struct GlassCategoryTile: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: GlassTokens.rowSpacing) {
            GlassIconPedestal(systemImage: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // No line limit: at large Dynamic Type sizes the
                    // description wraps instead of truncating (P1.8).
                    // The tile grows taller; the title stays short.
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(GlassTokens.tilePadding)
    }
}

/// A floating glass bar pinned above the bottom safe area, used for the
/// pending-changes button on preset pages and the apply bar on the change
/// review page. Apply it with `.safeAreaInset(edge: .bottom)`.
struct GlassBottomBar<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        // Bottom action bars are functional-layer glass (design
        // plan 3.3) — they do NOT route through the de-glassed
        // content `GlassCard`; `FunctionalGlassModifier` keeps the
        // glass and the Reduce Transparency opaque fallback.
        content
            .padding(.horizontal, GlassTokens.pageMargin)
            .padding(.vertical, 12)
            .modifier(FunctionalGlassModifier(cornerRadius: GlassTokens.barRadius))
            .padding(.horizontal, GlassTokens.pageMargin)
            .padding(.bottom, 8)
    }
}

/// One preset row on a group page: glass icon pedestal, name, one-line
/// purpose, current-status badge, an Enable/Pending action, and the "⋯"
/// menu with conditions, compatibility notes and restore. The row itself
/// only presents state; all staging logic stays in the caller.
///
/// The menu is generic over its view type (Stage 9, TASKBOOK §8.2):
/// the row used to erase it to `AnyView`, the only `AnyView` in the
/// app, which defeats SwiftUI's view-identity diffing on every
/// rebuild of the row.
struct GlassFeatureRow<Menu: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let caution: Bool
    let effectHint: String?
    let statusText: String
    let statusTint: Color
    let actionTitle: String?
    let actionEnabled: Bool
    let onAction: () -> Void
    let menu: Menu

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: GlassTokens.rowSpacing) {
            GlassIconPedestal(systemImage: symbol, tint: tint, size: GlassTokens.iconSizeSmall)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if caution {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .accessibilityLabel(L("Experimental"))
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // No line limit: at large Dynamic Type sizes the
                    // purpose wraps instead of truncating (P1.8).
                    // The status badge below is a separate view.
                if let effectHint {
                    Text(effectHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                GlassStatusBadge(text: statusText, tint: statusTint)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 8) {
                if let actionTitle {
                    Button(actionTitle, action: onAction)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(actionEnabled ? .white : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(actionEnabled ? Color.gestaltAccent : Color.secondary.opacity(0.18),
                                    in: Capsule())
                        .disabled(!actionEnabled)
                        .opacity(actionEnabled ? 1 : 0.7)
                }
                menu
            }
        }
        .padding(.vertical, 6)
        .animation(reduceMotion ? nil : LilaMotion.standard, value: statusText)
    }
}

/// Progress card shown while the device is being read. The bar is
/// indeterminate on purpose: the upstream read path reports no numeric
/// progress, so no percentage is shown or invented. The card is only
/// visible while a read is actually in progress (driven by
/// `GestaltManager.isReading`).
struct GlassReadProgressCard: View {
    let title: String

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.smallRadius) {
            HStack(spacing: GlassTokens.rowSpacing) {
                GlassIconPedestal(systemImage: "clock.arrow.circlepath", tint: .gestaltAccent, size: GlassTokens.iconSizeSmall)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    ProgressView()
                        .tint(.gestaltAccent)
                }
                Spacer(minLength: 4)
            }
            .padding(GlassTokens.tilePadding)
        }
    }
}

/// One step of the apply-progress card.
enum ApplyStepState { case done, current, pending, failed }

struct GlassApplyStep {
    let title: String
    let state: ApplyStepState
}

/// Apply-progress card for the change review page. `progress` is the
/// fraction of steps actually observed as complete (0…1) and `title`
/// names the step currently in progress. Steps are driven by the real
/// write flow (backup → write → verify → done) as observed through the
/// session log; no step is shown as done before its event appears, and
/// a failed step is shown as failed instead of claiming success.
struct GlassApplyProgressCard: View {
    let title: String
    let progress: Double
    let steps: [GlassApplyStep]

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.smallRadius) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    GlassIconPedestal(systemImage: "checkmark.circle", tint: .gestaltAccent, size: GlassTokens.iconSizeCompact)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                ProgressView(value: progress)
                    .tint(.gestaltAccent)
                HStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        VStack(spacing: 4) {
                            stepIcon(step.state)
                            Text(step.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(step.state == .pending ? .tertiary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func stepIcon(_ state: ApplyStepState) -> some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
        case .current:
            Image(systemName: "arrow.right.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.gestaltAccent)
        case .pending:
            Image(systemName: "circle")
                .font(.title3)
                .foregroundStyle(.tertiary)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.red)
        }
    }
}
