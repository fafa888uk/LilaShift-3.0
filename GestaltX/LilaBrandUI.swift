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
    private let base = NativeDesign.adaptive(light: 0xF3F3FA, dark: 0x11111B)

    var body: some View {
        ZStack(alignment: .top) {
            base
            ZStack {
                LinearGradient(colors: [NativeDesign.adaptive(light: 0xC2D4FF, dark: 0x2D4179),
                                        NativeDesign.adaptive(light: 0xE1D4FF, dark: 0x392462)],
                               startPoint: .topLeading, endPoint: .trailing)
                if !opaque {
                    LilaSilk().stroke(Color.white.opacity(0.17), lineWidth: 0.65)
                        .padding(.top, 68)
                }
            }
            .frame(height: 410)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.06),
                                         .init(color: .black.opacity(0.67), location: 0.49),
                                         .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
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
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 41, height: 41)
            .background {
                ZStack {
                    tint
                    LinearGradient(colors: [.white.opacity(0.35), .clear, .black.opacity(0.15)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.3), lineWidth: 0.75))
            .shadow(color: tint.opacity(0.19), radius: 4, y: 3)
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
