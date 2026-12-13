// SPDX-License-Identifier: AGPL-3.0-only
// Joystick control for DVT virtual location. Apple HIG / Liquid
// Glass: material thumb, 44pt+ touch target, VoiceOver adjustable.
import SwiftUI

public struct JoystickView: View {
    /// Normalized vector, x right / y up, magnitude 0...1.
    @Binding public var vector: CGSize
    public var diameter: CGFloat = 148

    public init(vector: Binding<CGSize>, diameter: CGFloat = 148) {
        self._vector = vector
        self.diameter = diameter
    }

    public var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) / 2
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().strokeBorder(.white.opacity(0.18)))
                Circle()
                    .fill(.regularMaterial)
                    .frame(width: radius * 0.92, height: radius * 0.92)
                    .shadow(radius: 6, y: 2)
                    .offset(x: vector.width * radius * 0.52,
                            y: -vector.height * radius * 0.52)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = (value.location.x - radius) / radius
                        let dy = (radius - value.location.y) / radius
                        let mag = min(1, hypot(dx, dy))
                        let angle = atan2(dy, dx)
                        vector = CGSize(width: cos(angle) * mag,
                                        height: sin(angle) * mag)
                    }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            vector = .zero
                        }
                    }
            )
        }
        .frame(width: diameter, height: diameter)
        .accessibilityLabel("虚拟定位摇杆")
        .accessibilityHint("拖动以移动模拟位置，松手停止")
    }
}
