// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 LilaShift
// Legacy glass components, remapped onto the Native tokens
// (NativeDesignTokens.swift, DESIGN.md): floating frosted-glass
// panels, one amber tint, bare glyphs. Type names stay for the
// many existing call sites; no behavior lives here.
import SwiftUI
import UIKit

enum GlassTokens {
    static let cornerRadius: CGFloat = NativeDesign.radiusPanel
    static let smallRadius: CGFloat = NativeDesign.radiusTile
    static let tileRadius: CGFloat = NativeDesign.radiusTile
    static let barRadius: CGFloat = NativeDesign.radiusHero
    static let borderOpacity: Double = 0.5
    static let shadowOpacity: Double = 0.07
    /// The corner radius of the main diagnostic cards on the home.
    /// Every full card uses this (not a per-card literal) so the
    /// radius stays uniform when the design is adjusted.
    static let cardRadius: CGFloat = NativeDesign.radiusPanel
    /// The vertical spacing between sections inside a card.
    static let cardSpacing: CGFloat = NativeDesign.panelGap
    /// The spacing between items in a horizontal row, and between
    /// blocks in a vertical stack that is not a card section (card
    /// sections use `cardSpacing`). One source of truth so row
    /// spacing does not drift per card.
    static let rowSpacing: CGFloat = 12
    static let heroTint: Color = NativeDesign.glassClear
    /// The inner padding of a card's content (the inset from the
    /// glass edge to the text). The cards apply this to their outer
    /// stack; the glass itself adds no padding, so the value lives
    /// here as the single source of truth.
    static let cardPadding: CGFloat = NativeDesign.panelPadding
    /// The icon pedestal sizes: full cards use `iconSize`, feature
    /// rows and progress cards use `iconSizeSmall`, compact apply
    /// steps use `iconSizeCompact`. One source of truth; callers
    /// read these, not literals.
    static let iconSize: CGFloat = NativeDesign.iconColumn
    static let iconSizeSmall: CGFloat = NativeDesign.iconColumn
    static let iconSizeCompact: CGFloat = NativeDesign.iconColumn
    /// Page and section layout: the outer page margin, the spacing
    /// between home sections, the grid spacing between tiles, and
    /// the minimum height of a destination tile.
    static let pageMargin: CGFloat = NativeDesign.pageMarginList
    static let sectionSpacing: CGFloat = NativeDesign.panelGap
    static let gridSpacing: CGFloat = NativeDesign.panelGap
    static let tileMinHeight: CGFloat = 106
    /// The inner padding of a category tile's content.
    static let tilePadding: CGFloat = NativeDesign.panelPadding
    /// Title / subtitle / detail text styles for card headers, as
    /// one source of truth so card headers do not drift per card.
    static let cardTitleFont: Font = .headline
    static let cardSubtitleFont: Font = .subheadline
    static let cardDetailFont: Font = .caption
    static let successColor: Color = NativeDesign.success
    static let warningColor: Color = NativeDesign.tintInk
    static let dangerColor: Color = NativeDesign.error
    /// Minimum tap height for text buttons in the catalog manager
    /// (44pt, the platform minimum). The primary glass button keeps
    /// its own padding-based height and is untouched.
    static let buttonMinHeight: CGFloat = 44
    /// Cards and sections are leading-aligned; the value lives here
    /// so a section that needs centered content says so explicitly.
    static let cardAlignment: HorizontalAlignment = .leading
}

extension Color {
    static let gestaltAccent = NativeDesign.tint

    static let lavenderBlue = NativeDesign.ink2

    static let lavenderGlass = NativeDesign.glass

    static let lilaOpaqueSurface = NativeDesign.glassOpaque

    static let lavenderDeep = NativeDesign.tintInk
}

/// Existing destinations share the Native backdrop.
struct GlassBackground: View {
    var body: some View {
        LilaAuroraBackground()
    }
}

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
        // Cards always span the available column width; without
        // this, shrink-wrapped content centers in a ScrollView
        // with wide empty margins (acceptance page regression).
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint,
                                        reduceTransparency: reduceTransparency))
    }
}

private struct GlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        content.nativeGlassPanel(cornerRadius: cornerRadius)
    }
}

private struct FunctionalGlassModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content.nativeGlassPanel(cornerRadius: cornerRadius)
    }
}

/// Primary button: glow capsule, ink text (Native).
typealias GlassPrimaryButtonStyle = NativePrimaryButtonStyle

/// Secondary button: glass capsule, ink text (Native).
typealias GlassSecondaryButtonStyle = NativeSecondaryButtonStyle

/// A bare glyph in the icon column (Native: no coloured tile or
/// circle behind icons). The tint parameter stays for source
/// compatibility; glyphs render in Ink 2.
struct GlassIconPedestal: View {
    let systemImage: String
    let tint: Color
    var size: CGFloat = GlassTokens.iconSize

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.medium))
            .foregroundStyle(NativeDesign.ink2)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Status as plain text (Native: no pills in rows); semantic
/// colour only as 15pt text.
struct GlassStatusBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(tint)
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
                    .foregroundStyle(NativeDesign.ink)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(NativeDesign.ink2)
                    // No line limit: at large Dynamic Type sizes the
                    // description wraps instead of truncating (P1.8).
                    // The tile grows taller; the title stays short.
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NativeDesign.ink3)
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
                            .foregroundStyle(NativeDesign.error)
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
                        .foregroundStyle(actionEnabled ? NativeDesign.onGlow : NativeDesign.ink3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(actionEnabled ? NativeDesign.glow : NativeDesign.well,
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
                .foregroundStyle(NativeDesign.success)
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
                .foregroundStyle(NativeDesign.error)
        }
    }
}
