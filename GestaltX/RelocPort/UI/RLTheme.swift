// SPDX-License-Identifier: GPL-3.0-only
// Reloc port theme tokens for LilaShift (NOT a copy of RelocTheme.swift).
// The accent follows LilaShift's own Color.gestaltAccent; the status
// hues (emerald / amber / crimson) keep Reloc's values because the
// ported views use them as state colours (ok / warning / error).
// Shared helpers the ported views need (glass card, HUD button,
// primary CTA, settings badge, pulsing dot, haptics) live here so
// no ported view depends on RelocTheme.
import SwiftUI
import UIKit

/// Visual tokens and shared helpers for the Reloc port UI.
/// DVT (5.1.0, R9): the fixed RGB status hues are trait
/// adaptive now, following the main token layer. Light values
/// are the ported Reloc values, frozen; dark variants are
/// brightened (contrasts vs #1A1429: emerald 9.29:1, amber
/// 10.70:1, crimson 6.46:1, accentDeep 4.68:1, white text on
/// accentDeep 3.82:1). `accent` already follows
/// `Color.gestaltAccent`, so it brightens with the main token.
enum RLTheme {
    static let accent = Color.gestaltAccent
    static let accentDeep = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.30, green: 0.49, blue: 0.94, alpha: 1.0)
            : UIColor(red: 0.11, green: 0.32, blue: 0.84, alpha: 1.0)
    })
    static let emerald = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1.0)
            : UIColor(red: 0.09, green: 0.72, blue: 0.48, alpha: 1.0)
    })
    static let amber = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1.0)
            : UIColor(red: 0.95, green: 0.60, blue: 0.12, alpha: 1.0)
    })
    static let crimson = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.97, green: 0.44, blue: 0.44, alpha: 1.0)
            : UIColor(red: 0.90, green: 0.25, blue: 0.27, alpha: 1.0)
    })

    static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accent, accentDeep],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var emeraldGradient: LinearGradient {
        LinearGradient(
            colors: [emerald, Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.10, green: 0.65, blue: 0.45, alpha: 1.0)
                    : UIColor(red: 0.05, green: 0.56, blue: 0.40, alpha: 1.0)
            })],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var crimsonGradient: LinearGradient {
        LinearGradient(
            colors: [crimson, Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.85, green: 0.30, blue: 0.30, alpha: 1.0)
                    : UIColor(red: 0.76, green: 0.16, blue: 0.20, alpha: 1.0)
            })],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func hapticLight() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func hapticMedium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func hapticSuccess() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Elevated glass surface for floating map cards and controls.
/// DVT (5.1.0, R9): the hairline was a fixed white gradient,
/// invisible on a light `.regularMaterial` card. It is adaptive
/// now — white in dark mode (0.32 / 0.06, as before), dark in
/// light mode (0.18 / 0.04) — so the card keeps an edge in
/// both modes.
struct RLGlassCard: ViewModifier {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 15

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [Color.white.opacity(0.32), Color.white.opacity(0.06)]
                                : [Color.black.opacity(0.18), Color.black.opacity(0.04)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
    }
}

extension View {
    func rlGlassCard(cornerRadius: CGFloat = 24, padding: CGFloat = 15) -> some View {
        modifier(RLGlassCard(cornerRadius: cornerRadius, padding: padding))
    }

    @ViewBuilder
    func rlOnChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}

/// Compact pill-shaped floating icon button for the map HUD.
struct RLMapHUDIconButton: View {
    let systemName: String
    var isActive: Bool = false
    var activeColor: Color = RLTheme.accent
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            RLTheme.hapticLight()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isActive ? .white : .primary)
                .frame(width: 42, height: 42)
                .background(
                    Group {
                        if isActive {
                            Circle().fill(activeColor)
                        } else {
                            Circle().fill(.regularMaterial)
                        }
                    }
                )
                .overlay(
                    // DVT (5.1.0, R9): the ring was fixed white,
                    // invisible on a light material circle. Dark
                    // mode keeps white; light mode uses black.
                    Circle()
                        .strokeBorder((colorScheme == .dark ? Color.white : Color.black)
                            .opacity(isActive ? 0.25 : 0.22), lineWidth: 0.7)
                )
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        }
    }
}

/// Primary gradient capsule CTA button used on floating map sheets.
struct RLPrimaryButton: View {
    let title: String
    let systemImage: String
    var gradient: LinearGradient = RLTheme.accentGradient
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            RLTheme.hapticMedium()
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.bold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(disabled ? LinearGradient(colors: [.gray.opacity(0.45), .gray.opacity(0.45)], startPoint: .top, endPoint: .bottom) : gradient)
            )
            .shadow(color: disabled ? .clear : .black.opacity(0.15), radius: 6, y: 3)
        }
        .disabled(disabled)
    }
}

/// Settings-style rounded colored icon badge.
struct RLSettingsIconBadge: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// Subtle animated pulsing dot for live NMEA states.
struct RLPulsingStatusDot: View {
    let color: Color
    let isPulsing: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            if isPulsing {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: 15, height: 15)
                    .scaleEffect(pulse ? 1.35 : 0.75)
                    .opacity(pulse ? 0.0 : 0.85)
                    .animation(.easeOut(duration: 1.25).repeatForever(autoreverses: false), value: pulse)
            }
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        }
        .frame(width: 16, height: 16)
        .onAppear {
            if isPulsing { pulse = true }
        }
        .rlOnChange(of: isPulsing) { active in
            pulse = active
        }
    }
}
