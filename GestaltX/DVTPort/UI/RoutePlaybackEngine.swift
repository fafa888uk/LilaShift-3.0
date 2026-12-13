// SPDX-License-Identifier: AGPL-3.0-only
// Route playback + joystick movement engine for the DVT virtual
// location page. Original implementation; behaviour reference:
// ChrisMack32/Locus (MIT, license verified 2026-12-12 via GitHub API).
// No Locus code copied. GPX import/export already exists in
// GestaltX/LocationShared/GPXCodec.swift and is reused as-is.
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
    public private(set) var points: [RoutePoint]
    public private(set) var distanceTravelled: Double = 0
    public private(set) var isPlaying = false
    public private(set) var isFinished = false
    public var speed: Double
    public var loopMode: RouteLoopMode
    private var direction: Double = 1

    public init(points: [RoutePoint],
                speed: Double = RouteSpeedPreset.walk.metersPerSecond,
                loopMode: RouteLoopMode = .once) {
        self.points = points
        self.speed = max(0, speed)
        self.loopMode = loopMode
    }

    public var totalDistance: Double { RouteGeometry.totalDistance(of: points) }

    public var progress: Double {
        let total = totalDistance
        guard total > 0 else { return 0 }
        return min(1, max(0, distanceTravelled / total))
    }

    public var currentPoint: RoutePoint? {
        RouteGeometry.samplePoint(along: points, atProgress: progress)
    }

    public var headingDegrees: Double? {
        guard points.count > 1, let here = currentPoint else { return nil }
        let ahead = RouteGeometry.samplePoint(
            along: points,
            atProgress: min(1, max(0, progress + direction * 0.001)))
        guard let ahead, ahead != here else { return nil }
        return RouteGeometry.bearingDegrees(from: here, to: ahead)
    }

    public mutating func play() {
        guard points.count > 1, totalDistance > 0 else { isPlaying = false; isFinished = true; return }
        if isFinished { distanceTravelled = 0; isFinished = false; direction = 1 }
        isPlaying = true
    }

    public mutating func pause() { isPlaying = false }

    public mutating func seek(progress: Double) {
        distanceTravelled = totalDistance * min(1, max(0, progress))
        isFinished = false
    }

    /// Advance by `dt` seconds. Returns the new point, or nil when
    /// paused/finished or the route has fewer than two points.
    @discardableResult
    public mutating func tick(dt: Double) -> RoutePoint? {
        guard isPlaying, points.count > 1, dt > 0, dt.isFinite, speed >= 0, (dt * speed).isFinite else { return nil }
        let total = totalDistance
        guard total > 0 else { isPlaying = false; isFinished = true; return nil }
        distanceTravelled += direction * speed * dt
        switch loopMode {
        case .once:
            if distanceTravelled >= total {
                distanceTravelled = total
                isPlaying = false
                isFinished = true
            }
        case .loop:
            distanceTravelled = distanceTravelled.truncatingRemainder(dividingBy: total)
            if distanceTravelled < 0 { distanceTravelled += total }
        case .pingPong:
            if distanceTravelled >= total {
                distanceTravelled = total
                direction = -1
            } else if distanceTravelled <= 0 {
                distanceTravelled = 0
                direction = 1
            }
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
