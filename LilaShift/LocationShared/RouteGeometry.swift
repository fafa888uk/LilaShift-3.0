// SPDX-License-Identifier: AGPL-3.0-only
// Route geometry types kept for the DVT virtual-location page
// (GPX import/export + pin coordinates). Originally ported from
// Reukix/Reloc v1.0.6 (`GestaltX/RelocPort/Core/TrajectoryEngine.swift`);
// moved to `LilaShift/LocationShared/` when the Reloc MFi route
// retired (LilaShift 5.1.2 stage 2). The route engine itself
// (TrajectoryEngine, RoadRoutePlanner, joystick/NMEA tick loop)
// is deleted with the Reloc route; only these transport-free
// geometry types remain, because `GPXCodec` needs them.
import CoreLocation
import Foundation

public struct RoutePoint: Codable, Equatable, Sendable {
    /// Marks the first point *after* a gap. A missing value keeps
    /// pre-segmentation Codable routes and hand-added points contiguous.
    public enum Boundary: String, Codable, Sendable { case segment, track }

    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    public var boundary: Boundary?

    public init(latitude: Double, longitude: Double, altitude: Double = 10.0, boundary: Boundary? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.boundary = boundary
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
        // Longitude wraps across the antimeridian instead of
        // sticking at +/-180 (joystick movement near Fiji etc.).
        var wrapped = (longitude + dLon).truncatingRemainder(dividingBy: 360.0)
        if wrapped > 180.0 { wrapped -= 360.0 }
        if wrapped < -180.0 { wrapped += 360.0 }
        return (min(90.0, max(-90.0, latitude + dLat)), wrapped)
    }

    /// The distance between two coordinates is independent of the route.
    /// A marked break, however, contributes no edge to the route.
    static func edgeLength(from a: RoutePoint, to b: RoutePoint) -> Double {
        b.boundary == nil ? distanceMeters(from: a, to: b) : 0
    }

    public static func totalDistance(of points: [RoutePoint]) -> Double {
        var total = 0.0
        for index in points.indices.dropFirst() {
            total += edgeLength(from: points[index - 1], to: points[index])
        }
        return total
    }

    /// Immutable distance index. Duplicate vertices and segment starts have
    /// equal offsets. Lower-bound lookup always finds a real, nonzero edge,
    /// never an interpolation or compass bearing across a recording gap.
    struct Path: Sendable {
        let points: [RoutePoint]
        private let offsets: [Double]
        var totalDistance: Double { offsets.last ?? 0 }

        init(points: [RoutePoint]) {
            self.points = points
            var offsets = [Double](repeating: 0, count: points.count)
            for index in points.indices.dropFirst() {
                offsets[index] = offsets[index - 1] + edgeLength(from: points[index - 1], to: points[index])
            }
            self.offsets = offsets
        }

        private func edgeEnd(at meters: Double) -> Int {
            var low = 1
            var high = offsets.count - 1
            while low < high {
                let middle = low + (high - low) / 2
                if offsets[middle] < meters {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }

        func sample(at meters: Double) -> RoutePoint? {
            guard meters.isFinite, let first = points.first else { return nil }
            guard meters > 0, totalDistance > 0 else { return first }
            if meters >= totalDistance { return points.last }
            let end = edgeEnd(at: meters)
            let a = points[end - 1]
            let b = points[end]
            if meters == offsets[end] { return b }
            let fraction = (meters - offsets[end - 1]) / (offsets[end] - offsets[end - 1])
            // Use the shorter arc across the antimeridian.
            var delta = b.longitude - a.longitude
            if delta > 180 { delta -= 360 }
            if delta < -180 { delta += 360 }
            var longitude = a.longitude + delta * fraction
            if longitude > 180 { longitude -= 360 }
            if longitude < -180 { longitude += 360 }
            return RoutePoint(
                latitude: a.latitude + (b.latitude - a.latitude) * fraction,
                longitude: longitude,
                altitude: a.altitude + (b.altitude - a.altitude) * fraction
            )
        }

        func heading(at meters: Double, returning: Bool) -> Double? {
            guard totalDistance > 0, meters.isFinite else { return nil }
            let ahead = returning ? meters : meters.nextUp
            guard ahead > 0, ahead <= totalDistance else { return nil }
            let end = edgeEnd(at: ahead)
            let a = points[end - 1], b = points[end]
            return returning ? bearingDegrees(from: b, to: a) : bearingDegrees(from: a, to: b)
        }
    }

    public static func samplePoint(along points: [RoutePoint], atProgress t: Double) -> RoutePoint? {
        guard t.isFinite else { return nil }
        let path = Path(points: points)
        return path.sample(at: path.totalDistance * min(1, max(0, t)))
    }

    /// Split once per map edit, not during every SwiftUI redraw. Downsample
    /// the drawing only; GPX export, distance and timing use the source points.
    struct PreviewSegment: Identifiable, Sendable {
        let id: Int
        let coordinates: [CLLocationCoordinate2D]
    }

    /// Limit only the number of map overlays, not the imported route.
    /// The caller displays a notice when the drawing is incomplete.
    static let maximumMapSegments = 512

    static func previewSegments(of points: [RoutePoint], vertexBudget: Int = 2_000) -> [PreviewSegment] {
        preview(of: points, vertexBudget: vertexBudget).segments
    }

    /// Segments plus whether the overlay cap truncated the drawing.
    /// Comparing source segment count with drawn count is wrong once
    /// antimeridian splits add drawn segments.
    static func preview(of points: [RoutePoint], vertexBudget: Int = 2_000)
        -> (segments: [PreviewSegment], isPartial: Bool) {
        guard !points.isEmpty else { return ([], false) }
        let stride = max(1, Int(ceil(Double(points.count) / Double(max(2, vertexBudget)))))
        var result: [PreviewSegment] = []
        var start = 0
        for end in 1...points.count where end == points.count || points[end].boundary != nil {
            guard result.count < maximumMapSegments else { return (result, true) }
            var indices = [Int]()
            for index in Swift.stride(from: start, to: end - 1, by: stride) {
                indices.append(index)
            }
            indices.append(end - 1)
            // Split the drawing at the antimeridian: one polyline
            // from 179 to -179 would streak across the whole map.
            // Playback sampling already takes the shorter arc.
            var segmentStart = 0
            for position in 1...indices.count {
                let crosses = position < indices.count
                    && abs(points[indices[position]].longitude
                           - points[indices[position - 1]].longitude) > 180
                guard position == indices.count || crosses else { continue }
                guard result.count < maximumMapSegments else { return (result, true) }
                result.append(PreviewSegment(
                    id: indices[segmentStart],
                    coordinates: indices[segmentStart..<position].map { points[$0].coordinate }))
                segmentStart = position
            }
            start = end
        }
        return (result, false)
    }

    /// Incremental preview update for one appended point, so
    /// appending a pin after importing a large route does not
    /// rescan every point on the main thread. Returns `nil` when
    /// the caller must recompute from scratch (preview state does
    /// not end at `previous`, or the drawn vertex count has grown
    /// past twice the budget through repeated appends). A partial
    /// (truncated) preview stays partial and undrawn at the tail:
    /// appending there would draw a line from the truncated
    /// segment to the new point that the route never took.
    static func appendingPreview(
        segments: [PreviewSegment], isPartial: Bool,
        previous: RoutePoint?, point: RoutePoint, newIndex: Int,
        vertexBudget: Int = 2_000
    ) -> (segments: [PreviewSegment], isPartial: Bool)? {
        guard let previous else {
            guard segments.isEmpty, !isPartial else { return nil }
            return ([PreviewSegment(id: newIndex, coordinates: [point.coordinate])], false)
        }
        if isPartial { return (segments, true) }
        guard let last = segments.last,
              let lastCoordinate = last.coordinates.last,
              lastCoordinate.latitude == previous.latitude,
              lastCoordinate.longitude == previous.longitude else { return nil }
        let vertices = segments.reduce(0) { $0 + $1.coordinates.count }
        guard vertices < vertexBudget * 2 else { return nil }
        if abs(point.longitude - previous.longitude) > 180 {
            guard segments.count < maximumMapSegments else { return (segments, true) }
            return (segments + [PreviewSegment(id: newIndex, coordinates: [point.coordinate])], false)
        }
        var updated = segments
        updated[updated.count - 1] = PreviewSegment(
            id: last.id, coordinates: last.coordinates + [point.coordinate])
        return (updated, false)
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
