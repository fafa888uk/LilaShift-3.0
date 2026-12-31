// SPDX-License-Identifier: AGPL-3.0-only
// Route playback + joystick movement engine for the DVT virtual
// location page. Original implementation; behaviour reference:
// ChrisMack32/Locus (MIT, license verified 2026-12-12 via GitHub API).
// No Locus code copied. GPX import/export already exists in
// LilaShift/LocationShared/GPXCodec.swift and is reused as-is.
import Foundation

/// Speed presets matching common locomotion modes.
public enum RouteSpeedPreset: String, CaseIterable, Codable, Sendable {
    case walk, run, cycle, drive
    public var metersPerSecond: Double {
        switch self {
        case .walk: return 1.4
        case .run: return 3.0
        case .cycle: return 5.5
        case .drive: return 13.9
        }
    }
}

public enum RouteLoopMode: String, CaseIterable, Codable, Sendable {
    case once, loop, pingPong
}

/// Pure, transport-free playback state machine. The DVT layer feeds
/// `tick(dt:)` from a timer and applies `currentPoint` to the
/// simulated location; this type never touches the network or DVT.
public struct RoutePlaybackEngine: Sendable {
    private let path: RouteGeometry.Path
    public var points: [RoutePoint] { path.points }
    public private(set) var distanceTravelled: Double = 0
    public private(set) var isPlaying = false
    public private(set) var isFinished = false
    public private(set) var isReturning = false
    public var speed: Double
    public var loopMode: RouteLoopMode {
        didSet {
            if loopMode != .pingPong { isReturning = false }
        }
    }

    public init(points: [RoutePoint],
                speed: Double = RouteSpeedPreset.walk.metersPerSecond,
                loopMode: RouteLoopMode = .once) {
        self.path = RouteGeometry.Path(points: points)
        self.speed = max(0, speed)
        self.loopMode = loopMode
    }

    public var totalDistance: Double { path.totalDistance }

    public var progress: Double {
        let total = totalDistance
        guard total > 0 else { return 0 }
        return min(1, max(0, distanceTravelled / total))
    }

    public var currentPoint: RoutePoint? {
        path.sample(at: distanceTravelled)
    }

    public var headingDegrees: Double? {
        path.heading(at: distanceTravelled, returning: isReturning)
    }

    public mutating func play() {
        guard points.count > 1, totalDistance > 0 else { isPlaying = false; isFinished = true; return }
        if isFinished { stop() }
        isPlaying = true
    }

    public mutating func pause() { isPlaying = false }

    public mutating func stop() {
        distanceTravelled = 0
        isPlaying = false
        isFinished = false
        isReturning = false
    }

    public mutating func seek(progress: Double) {
        guard progress.isFinite else { return }
        distanceTravelled = totalDistance * min(1, max(0, progress))
        if distanceTravelled == 0 {
            isReturning = false
        } else if distanceTravelled == totalDistance {
            isReturning = loopMode == .pingPong
        }
        isFinished = false
    }

    /// Advance by `dt` seconds. Returns the new point, or nil when
    /// paused/finished or the route has fewer than two points.
    @discardableResult
    public mutating func tick(dt: Double) -> RoutePoint? {
        let step = dt * speed
        guard isPlaying, dt > 0, dt.isFinite, speed >= 0, step.isFinite else { return nil }
        let total = totalDistance
        guard step > 0 else { return currentPoint }
        let tolerance = 8 * total.ulp
        switch loopMode {
        case .once:
            if step >= total - distanceTravelled - tolerance {
                distanceTravelled = total
                isPlaying = false
                isFinished = true
            } else {
                distanceTravelled += step
            }
        case .loop:
            let advance = step.truncatingRemainder(dividingBy: total)
            distanceTravelled = (distanceTravelled + advance).truncatingRemainder(dividingBy: total)
            if total - distanceTravelled <= tolerance || distanceTravelled <= tolerance {
                distanceTravelled = 0
            }
        case .pingPong:
            // Unfold the return leg onto [total, 2 * total), advance
            // modulo a full out-and-back trip, then fold it back. Cost
            // is independent of the number of endpoints crossed.
            let period = 2 * total
            let start = isReturning ? period - distanceTravelled : distanceTravelled
            let advance = step.truncatingRemainder(dividingBy: period)
            var phase = (start + advance).truncatingRemainder(dividingBy: period)
            // Multiplying a measured length by an integer may land a
            // few representable values either side of a turning point.
            if period - phase <= tolerance || phase <= tolerance { phase = 0 }
            if abs(phase - total) <= tolerance { phase = total }
            isReturning = phase >= total
            distanceTravelled = isReturning ? period - phase : phase
        }
        return currentPoint
    }
}

/// Joystick movement: a normalized vector (x right, y up, magnitude
/// 0...1) drives continuous movement from a starting point.
public struct JoystickMover: Sendable {
    public private(set) var point: RoutePoint
    public var maxSpeed: Double

    public init(start: RoutePoint,
                maxSpeed: Double = RouteSpeedPreset.walk.metersPerSecond) {
        self.point = start
        self.maxSpeed = max(0, maxSpeed)
    }

    /// Dead zone below which input is ignored (thumb rest drift).
    public static let deadZone = 0.12

    @discardableResult
    public mutating func tick(vectorX: Double, vectorY: Double, dt: Double) -> RoutePoint {
        let magnitude = min(1, hypot(vectorX, vectorY))
        guard vectorX.isFinite, vectorY.isFinite, magnitude > Self.deadZone, dt > 0, (dt * maxSpeed).isFinite else { return point }
        // Screen y is up-positive here; bearing 0 = north.
        let bearing = atan2(vectorX, vectorY) * 180 / .pi
        let distance = maxSpeed * magnitude * dt
        let moved = RouteGeometry.offset(
            latitude: point.latitude, longitude: point.longitude,
            meters: distance, bearingDegrees: bearing)
        point = RoutePoint(latitude: moved.latitude,
                           longitude: moved.longitude,
                           altitude: point.altitude)
        return point
    }

    public mutating func reset(to newPoint: RoutePoint) { point = newPoint }
}
