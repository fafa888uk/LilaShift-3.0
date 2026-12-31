// SPDX-License-Identifier: GPL-3.0-only
// Unified button, alert and settings-row styles, mapped onto
// the Native tokens (DESIGN.md).
//
// Callers pass already-localized strings to `LilaAlert` (via
// `L()`): the alert builders take `String`, and `Text(String)` /
// `Button(String)` do not localize a second time.
import SwiftUI

/// Secondary action: glass capsule, ink text (Native).
typealias LilaSecondaryButtonStyle = NativeSecondaryButtonStyle

/// Plain text button for list rows (Show / Hide, row actions):
/// accent text, the platform 44pt minimum height, no fill.
struct LilaTextButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(NativeDesign.ink)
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
        tint: Color = NativeDesign.ink2,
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
