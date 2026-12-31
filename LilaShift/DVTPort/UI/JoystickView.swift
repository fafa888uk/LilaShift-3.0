// SPDX-License-Identifier: AGPL-3.0-only
// DVT joystick with an opaque thumb and a thin lavender border.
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
                    .fill(LilaColors.lightBackground)
                    .overlay(Circle().strokeBorder(LilaColors.lavender, lineWidth: 1))
                Circle()
                    .fill(LilaColors.lavender)
                    .frame(width: radius * 0.92, height: radius * 0.92)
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
        // A cancelled gesture or a disappearing control may never
        // deliver onEnded; never leave a held vector behind.
        .onDisappear { vector = .zero }
        .accessibilityLabel(Text(AL("route.joystick")))
        .accessibilityHint(Text(AL("route.hint")))
    }
}
