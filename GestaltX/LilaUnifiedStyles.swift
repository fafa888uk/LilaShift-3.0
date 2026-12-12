// SPDX-License-Identifier: GPL-3.0-only
// W11 Liquid Glass UI (LilaShift 5.0.0 Wave 2): the unified button,
// alert and settings-row styles. Before W11 the glass primary
// button lived in LiquidGlass.swift and every other button was
// hand-styled per view (ad-hoc capsule fills, ad-hoc fonts, no
// shared minimum height, no shared haptic). New and touched views
// use these; the primary glass style stays where it is and now
// reads the same motion tokens.
//
// Callers pass already-localized strings to `LilaAlert` (via
// `L()`): the alert builders take `String`, and `Text(String)` /
// `Button(String)` do not localize a second time.
import SwiftUI

/// Secondary action button: accent-tinted capsule on a translucent
/// fill. Used for non-primary actions such as Export; the primary
/// glass gradient (`GlassPrimaryButtonStyle`) stays reserved for
/// the one-tap unlock / apply actions.
struct LilaSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.gestaltAccent)
            .frame(minHeight: GlassTokens.buttonMinHeight)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.gestaltAccent.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(Color.gestaltAccent.opacity(0.35), lineWidth: 0.5))
            .scaleEffect(configuration.isPressed && !reduceMotion ? LilaMotion.pressScale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : LilaMotion.quick, value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, newValue in newValue }
    }
}

/// Plain text button for list rows (Show / Hide, row actions):
/// accent text, the platform 44pt minimum height, no fill.
struct LilaTextButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.gestaltAccent)
            .frame(minHeight: GlassTokens.buttonMinHeight)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(reduceMotion ? nil : LilaMotion.quick, value: configuration.isPressed)
    }
}

/// The standard alert / confirmation-dialog buttons, so every
/// alert in the app says Cancel / OK the same way. `title` must
/// already be localized (pass `L(…)`); the builders do not
/// localize it again.
enum LilaAlert {
    /// The single acknowledge button for a failure alert ("OK",
    /// cancel role, no action).
    static func acknowledgeButton(action: @escaping () -> Void = {}) -> Button<Text> {
        Button(L("OK"), role: .cancel, action: action)
    }

    /// The standard cancel button for alerts and confirmation
    /// dialogs ("Cancel", cancel role, no action).
    static func cancelButton(action: @escaping () -> Void = {}) -> Button<Text> {
        Button(L("Cancel"), role: .cancel, action: action)
    }

    /// A destructive action button. `title` must already be
    /// localized (pass `L(…)`).
    static func destructiveButton(_ title: String, action: @escaping () -> Void) -> Button<Text> {
        Button(title, role: .destructive, action: action)
    }

    /// A default (non-destructive, non-cancel) action button.
    /// `title` must already be localized (pass `L(…)`).
    static func defaultButton(_ title: String, action: @escaping () -> Void) -> Button<Text> {
        Button(title, action: action)
    }
}

/// One settings row: glass icon pedestal, title, optional
/// subtitle, and the control below (a picker, toggle or stepper).
/// The control sits full-width under the header so segmented
/// pickers and toggles are not squeezed into a trailing slot.
/// Used by the appearance row; other settings rows should adopt
/// it instead of hand-building the same header.
struct LilaSettingsRow<Content: View>: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let tint: Color
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        tint: Color = .gestaltAccent,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                GlassIconPedestal(systemImage: systemImage, tint: tint, size: GlassTokens.iconSizeSmall)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LilaColors.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
            }
            content
        }
    }
}
