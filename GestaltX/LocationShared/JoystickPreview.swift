// SPDX-License-Identifier: GPL-3.0-only
import CoreLocation
import Foundation

/// Map preview geometry shared by the app and the isolated route tests.
enum JoystickPreview {
    static let stepMilliseconds = 350

    static func step(
        from pin: CLLocationCoordinate2D, vector: CGSize,
        speed: Double, dt: Double = Double(stepMilliseconds) / 1_000
    ) -> CLLocationCoordinate2D? {
        let x = Double(vector.width)
        let y = Double(vector.height)
        let magnitude = hypot(x, y)
        guard CLLocationCoordinate2DIsValid(pin),
              magnitude.isFinite, magnitude > JoystickMover.deadZone,
              speed.isFinite, speed > 0, dt.isFinite, dt > 0 else { return nil }
        let meters = speed * dt
        guard meters.isFinite else { return nil }
        let scale = meters / max(1, magnitude)
        let dLat = y * scale / 111_320
        let dLon = x * scale / max(1, 111_320 * cos(pin.latitude * .pi / 180))
        return CLLocationCoordinate2D(
            latitude: min(90, max(-90, pin.latitude + dLat)),
            longitude: min(180, max(-180, pin.longitude + dLon)))
    }
}
