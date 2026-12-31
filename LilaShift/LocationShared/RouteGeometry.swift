// SPDX-License-Identifier: AGPL-3.0-only
// Route geometry types kept for the DVT virtual-location page
// (GPX import/export + pin coordinates). Ported verbatim from
// Reukix/Reloc v1.0.6 (`GestaltX/RelocPort/Core/TrajectoryEngine.swift`);
// moved to `LilaShift/LocationShared/` when the Reloc MFi route
// retired (LilaShift 5.1.2 stage 2). The route engine itself
// (TrajectoryEngine, RoadRoutePlanner, joystick/NMEA tick loop)
// is deleted with the Reloc route; only these transport-free
// geometry types remain, because `GPXCodec` needs them.
import CoreLocation
import Foundation

public struct RoutePoint: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double

    public init(latitude: Double, longitude: Double, altitude: Double = 10.0) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

public struct RouteWaypoint: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double

    public init(
        id: UUID = UUID(),
        name: String,
        latitude: Double,
        longitude: Double,
        altitude: Double = 10.0
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public var routePoint: RoutePoint {
        RoutePoint(latitude: latitude, longitude: longitude, altitude: altitude)
    }
}

public enum RouteGeometry {
    private static let earthRadiusMeters = 6_371_000.0
    public static let mpsToKnots = 1.9438444924406

    public static func distanceMeters(from a: RoutePoint, to b: RoutePoint) -> Double {
        distanceMeters(lat1: a.latitude, lon1: a.longitude, lat2: b.latitude, lon2: b.longitude)
    }

    public static func distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let rLat1 = lat1 * .pi / 180.0
        let rLat2 = lat2 * .pi / 180.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let sinHalfLat = sin(dLat * 0.5)
        let sinHalfLon = sin(dLon * 0.5)
        let h = sinHalfLat * sinHalfLat + cos(rLat1) * cos(rLat2) * sinHalfLon * sinHalfLon
        return 2.0 * earthRadiusMeters * asin(min(1.0, sqrt(max(0.0, h))))
    }

    /// Initial forward true bearing in degrees [0, 360).
    public static func bearingDegrees(from a: RoutePoint, to b: RoutePoint) -> Double {
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    /// Minimal angular deflection between two bearings in degrees [0, 180].
    public static func turnAngleDegrees(from b1: Double, to b2: Double) -> Double {
        let diff = abs(b2 - b1).truncatingRemainder(dividingBy: 360.0)
        return diff > 180.0 ? 360.0 - diff : diff
    }

    /// Offsets a WGS-84 coordinate by `meters` along `bearingDegrees`.
    public static func offset(
        latitude: Double,
        longitude: Double,
        meters: Double,
        bearingDegrees: Double
    ) -> (latitude: Double, longitude: Double) {
        guard abs(meters) > 1e-6 else { return (latitude, longitude) }
        let rad = bearingDegrees * .pi / 180.0
        let dNorth = meters * cos(rad)
        let dEast = meters * sin(rad)
        let dLat = dNorth / 111_320.0
        let cosLat = max(0.01, cos(latitude * .pi / 180.0))
        let dLon = dEast / (111_320.0 * cosLat)
        return (
            min(90.0, max(-90.0, latitude + dLat)),
            min(180.0, max(-180.0, longitude + dLon))
        )
    }

    public static func totalDistance(of points: [RoutePoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(points.count - 1) {
            total += distanceMeters(from: points[i], to: points[i + 1])
        }
        return total
    }

    /// Samples an interpolated point along `points` at normalized progress `t` in `[0, 1]`.
    public static func samplePoint(along points: [RoutePoint], atProgress t: Double) -> RoutePoint? {
        guard let first = points.first else { return nil }
        guard points.count >= 2 else { return first }
        let clamped = min(1.0, max(0.0, t))
        if clamped <= 0.0 { return first }
        if clamped >= 1.0 { return points.last }

        let total = totalDistance(of: points)
        guard total > 1e-6 else { return first }
        let targetDist = total * clamped
        var accum = 0.0
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            let seg = distanceMeters(from: a, to: b)
            if accum + seg >= targetDist {
                let frac = seg > 1e-6 ? min(1.0, max(0.0, (targetDist - accum) / seg)) : 0.0
                return RoutePoint(
                    latitude: a.latitude + (b.latitude - a.latitude) * frac,
                    longitude: a.longitude + (b.longitude - a.longitude) * frac,
                    altitude: a.altitude + (b.altitude - a.altitude) * frac
                )
            }
            accum += seg
        }
        return points.last
    }

    /// Formats a true compass bearing `[0, 360)` as cardinal + degrees, e.g. `"NE 045°"`.
    public static func formatHeading(_ degrees: Double) -> String {
        let norm = ((degrees.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let idx = Int(((norm + 22.5) / 45.0).truncatingRemainder(dividingBy: 8.0))
        return String(format: "%@ %03.0f°", dirs[max(0, min(7, idx))], norm)
    }

    public static func formatDistance(_ meters: Double) -> String {
        if meters < 1000 {
            return String(format: "%.0f m", max(0, meters))
        }
        return String(format: "%.2f km", meters / 1000.0)
    }

    public static func formatSpeedKmh(_ mps: Double) -> String {
        String(format: "%.1f km/h", max(0, mps) * 3.6)
    }

    public static func formatPacePerKm(_ mps: Double) -> String? {
        guard mps >= 0.4 else { return nil }
        let secondsPerKm = Int((1000.0 / mps).rounded())
        let mins = secondsPerKm / 60
        let secs = secondsPerKm % 60
        return String(format: "%d'%02d\"/km", mins, secs)
    }

    public static func formatETA(seconds: Double) -> String {
        guard seconds.isFinite && seconds > 0 else { return "--" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%dh %02dm", hours, mins)
        } else if mins > 0 {
            return String(format: "%dm %02ds", mins, secs)
        } else {
            return String(format: "%ds", secs)
        }
    }
}

// MARK: - Road Route Planner (MKDirections + GCJ-02 <-> WGS-84 + Elevation Profile)
