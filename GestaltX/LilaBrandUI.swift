// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

// A static, resolution-independent silk ribbon. No refresh timers or
// continuously running GPU effects on pages that may stay open for hours.
private struct LilaSilk: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        for i in 0..<18 {
            let t = CGFloat(i) / 17
            path.move(to: CGPoint(x: -0.1 * w, y: h * (0.72 - t * 0.28)))
            path.addCurve(to: CGPoint(x: w * 1.1, y: h * (0.14 + t * 0.55)),
                          control1: CGPoint(x: w * 0.37, y: h * (1.42 - t * 0.24)),
                          control2: CGPoint(x: w * (0.72 + t * 0.18), y: h * (-0.04 - t * 0.28)))
        }
        return path
    }
}

struct LilaBrandCanvas: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.lilaLightweightEffects) private var lightweight

    private static let base = NativeDesign.adaptive(light: 0xF5F5FC, dark: 0x101019)
    private static let sky = NativeDesign.adaptive(light: 0xDFE8FF, dark: 0x222844)
    private static let lilac = NativeDesign.adaptive(light: 0xEDE5FF, dark: 0x231E38)

    var body: some View {
        ZStack(alignment: .top) {
            Self.base
            if !opaque && !lightweight {
                LinearGradient(colors: [Self.sky, Self.lilac, Self.base],
                               startPoint: .topLeading, endPoint: .bottom)
                    .frame(height: 350)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// A single, static accent surface. Keep contrast behind the text and concentrate
/// the fine silk detail behind the brand mark, away from metrics and actions.
struct LilaHomeDeviceBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.lilaLightweightEffects) private var lightweight
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    static let corners = RoundedRectangle(cornerRadius: 25, style: .continuous)
    private static let tones = [
        NativeDesign.adaptive(light: 0x363677, dark: 0x282A5B),
        NativeDesign.adaptive(light: 0x52419B, dark: 0x45367E),
        NativeDesign.adaptive(light: 0x6749BB, dark: 0x594099)
    ]

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if solid || contrast == .increased {
                Color(red: 0.19, green: 0.17, blue: 0.36)
            } else {
                LinearGradient(colors: Self.tones, startPoint: .topLeading, endPoint: .bottomTrailing)
                if !lightweight && typeSize < .xxxLarge {
                    LilaSilk().stroke(
                        LinearGradient(colors: [.white.opacity(0), .white.opacity(0.14), .white.opacity(0.12)],
                                       startPoint: .leading, endPoint: .trailing), lineWidth: 0.6)
                        .frame(width: 215, height: 92)
                        .offset(x: 48, y: -15)
                }
            }
        }
        .clipShape(Self.corners)
        .overlay(Self.corners.strokeBorder(.white.opacity(0.2), lineWidth: 0.7))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Two static aurora colour pools behind the home content
/// (6.4.10 visual pass). Pre-composited radial gradients:
/// nothing moves, nothing blurs at runtime — the soft edge
/// IS the gradient. Content cards stay on the standard
/// pre-composited glass surface above this.
struct LilaHomeAuroraBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            NativeDesign.canvas
            GeometryReader { proxy in
                let width = proxy.size.width
                Circle()
                    .fill(RadialGradient(
                        colors: [Color(red: 0.62, green: 0.50, blue: 0.98)
                                    .opacity(scheme == .dark ? 0.20 : 0.26),
                                 .clear],
                        center: .center, startRadius: 0, endRadius: width * 0.62))
                    .frame(width: width * 1.24, height: width * 1.24)
                    .position(x: width * 0.08, y: 30)
                Circle()
                    .fill(RadialGradient(
                        colors: [Color(red: 0.38, green: 0.62, blue: 0.98)
                                    .opacity(scheme == .dark ? 0.14 : 0.18),
                                 .clear],
                        center: .center, startRadius: 0, endRadius: width * 0.58))
                    .frame(width: width * 1.16, height: width * 1.16)
                    .position(x: width * 0.96, y: 300)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct LilaHomePanel: View {
    private static let fill = NativeDesign.adaptive(light: 0xFFFFFF, dark: 0x1C1C2A)
    private static let rim = NativeDesign.adaptive(light: 0x403576, dark: 0xE1D9FF, alpha: 0.08)
    var radius: CGFloat = 21

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Self.fill)
            .overlay(shape.strokeBorder(Self.rim, lineWidth: 0.75))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct LilaSignatureBanner: View {
    let title: String
    let value: String
    let detail: String
    var symbol = "checkmark.shield"
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 11) {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.medium))
                Text(value)
                    .font(.title.weight(.bold).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if size < .xxxLarge {
                BrandMark(size: 76).accessibilityHidden(true)
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .background {
            ZStack {
                LinearGradient(colors: [Color(red: 0.17, green: 0.10, blue: 0.39),
                                        Color(red: 0.32, green: 0.19, blue: 0.66),
                                        Color(red: 0.44, green: 0.30, blue: 0.79)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if !opaque {
                    LilaSilk().stroke(Color.white.opacity(0.22), lineWidth: 0.6)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23).stroke(.white.opacity(0.25), lineWidth: 0.7))
        .accessibilityElement(children: .combine)
    }
}

struct LilaToolGem: View {
    let symbol: String
    let tint: Color

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background {
                tile.fill(tint)
                    .overlay(tile.fill(LinearGradient(colors: [.white.opacity(0.24), .clear, .black.opacity(0.15)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .overlay(tile.strokeBorder(.white.opacity(0.26), lineWidth: 0.8))
            }
            .accessibilityHidden(true)
    }
}

// The ring always conveys its action in words too. It is wrapped in a link
// by the hub and a real connect/disconnect button by the tunnel detail.
struct LilaVPNOrbit: View {
    let connected: Bool
    let pending: Bool
    let symbol: String

    var body: some View {
        let accent: Color = pending ? .orange : (connected ? .mint : LilaColors.brand)
        ZStack {
            Circle().stroke(accent.opacity(0.56),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [0.5, 7]))
            Circle().fill(NativeDesign.adaptive(light: 0xF7F6FF, dark: 0x171527))
                .overlay(Circle().stroke(accent.opacity(0.85), lineWidth: 2))
                .shadow(color: accent.opacity(0.34), radius: 10, y: 3)
                .padding(9)
            Circle().trim(from: 0.08, to: 0.36)
                .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-157)).padding(4)
            BrandMark(size: 81)
            Image(systemName: symbol)
                .font(.body.bold())
                .foregroundStyle(connected || pending ? Color.black : .white)
                .frame(width: 34, height: 34)
                .background(connected || pending ? accent : Color.indigo, in: Circle())
                .offset(x: 46, y: 46)
        }
        .frame(width: 144, height: 144)
        .accessibilityHidden(true)
    }
}
