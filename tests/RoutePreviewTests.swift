// SPDX-License-Identifier: AGPL-3.0-only
import CoreLocation
import Foundation
import XCTest
@testable import GestaltX

/// Isolated map math. No timers, location services, device sessions or network.
final class RoutePreviewTests: XCTestCase {
    // Arc length on one meridian is radius × angle, independently
    // of the implementation's Haversine and interpolation routines.
    private var hundredMeters: [RoutePoint] {
        [
            RoutePoint(latitude: 0, longitude: 0),
            RoutePoint(latitude: 100 * 180 / (6_371_000 * Double.pi), longitude: 0)
        ]
    }

    func testRoundTripKeepsRemainderAndIncomingDirectionAtMultipleBoundaries() throws {
        let expected: [(Double, Double, Bool)] = [
            (100, 100, true), (130, 70, true), (200, 0, false),
            (230, 30, false), (330, 70, true), (460, 60, false),
            (930, 70, true), (1_000_000_130, 70, true)
        ]
        for (step, distance, returning) in expected {
            var engine = RoutePlaybackEngine(points: hundredMeters, speed: 1, loopMode: .pingPong)
            XCTAssertEqual(engine.totalDistance, 100, accuracy: 1e-10)
            engine.play()
            let point = try XCTUnwrap(engine.tick(dt: step))
            XCTAssertEqual(engine.distanceTravelled, distance, accuracy: 1e-5, "step \(step)")
            XCTAssertEqual(engine.progress, distance / 100, accuracy: 1e-7)
            XCTAssertEqual(point.latitude * Double.pi / 180 * 6_371_000, distance, accuracy: 1e-5)
            XCTAssertEqual(engine.isReturning, returning)
            XCTAssertEqual(try XCTUnwrap(engine.headingDegrees), returning ? 180 : 0, accuracy: 1e-9)
            XCTAssertTrue(engine.isPlaying)
            XCTAssertFalse(engine.isFinished)
        }
    }

    func testPauseSeekSpeedChangeAndModeChangeDoNotReuseStaleDirection() {
        var engine = RoutePlaybackEngine(points: hundredMeters, speed: 10, loopMode: .pingPong)
        engine.play()
        engine.tick(dt: 13)
        engine.pause()
        XCTAssertNil(engine.tick(dt: 300))
        XCTAssertEqual(engine.progress, 0.7, accuracy: 1e-10)
        engine.seek(progress: 0.8)
        XCTAssertTrue(engine.isReturning)
        engine.speed = 20
        engine.play()
        engine.tick(dt: 1)
        XCTAssertEqual(engine.progress, 0.6, accuracy: 1e-10)
        engine.loopMode = .once
        engine.tick(dt: 1)
        XCTAssertFalse(engine.isReturning)
        XCTAssertEqual(engine.progress, 0.8, accuracy: 1e-10)
        engine.tick(dt: 2)
        XCTAssertTrue(engine.isFinished)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(engine.progress, 1)
        XCTAssertNil(engine.tick(dt: 2))
        engine.play()
        XCTAssertEqual(engine.progress, 0)
        engine.loopMode = .loop
        engine.tick(dt: 16.25)
        XCTAssertEqual(engine.progress, 0.25, accuracy: 1e-10)
        engine.stop()
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.isFinished)
        XCTAssertFalse(engine.isReturning)
        XCTAssertEqual(engine.progress, 0)
        XCTAssertEqual(engine.currentPoint, hundredMeters.first)
    }

    func testInvalidTimerAndSeekInputDoNotCorruptState() {
        var engine = RoutePlaybackEngine(points: hundredMeters, speed: 1, loopMode: .pingPong)
        engine.play()
        engine.tick(dt: 130)
        let prior = engine.progress
        for dt in [Double.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertNil(engine.tick(dt: dt))
        }
        engine.seek(progress: .nan)
        engine.seek(progress: .infinity)
        for speed in [Double.nan, .infinity, -1, .greatestFiniteMagnitude] {
            engine.speed = speed
            XCTAssertNil(engine.tick(dt: 2))
        }
        XCTAssertEqual(engine.progress, prior)
        XCTAssertTrue(engine.isReturning)
        engine.seek(progress: -0.5)
        XCTAssertEqual(engine.progress, 0)
        XCTAssertFalse(engine.isReturning)
        engine.seek(progress: 2)
        XCTAssertEqual(engine.progress, 1)
        XCTAssertTrue(engine.isReturning)
    }

    func testExactLoopAndOnceEndpointsAreStableAcrossFractionalTicks() {
        let points = [RoutePoint(latitude: 35, longitude: 139), RoutePoint(latitude: 35.01, longitude: 139)]
        let length = RouteGeometry.totalDistance(of: points)
        var engine = RoutePlaybackEngine(points: points, speed: length, loopMode: .loop)
        engine.play()
        engine.tick(dt: 3)
        XCTAssertEqual(engine.progress, 0)
        engine.loopMode = .once
        for _ in 0..<10 { engine.tick(dt: 0.1) }
        XCTAssertTrue(engine.isFinished)
        XCTAssertEqual(engine.progress, 1)
        XCTAssertFalse(engine.isPlaying)
    }

    func testDisconnectedSegmentsAndDuplicateCoordinatesAreNeverInterpolatedAcross() throws {
        let points: [RoutePoint] = [
            .init(latitude: 0, longitude: 0),
            .init(latitude: 0, longitude: 0),
            .init(latitude: 0.001, longitude: 0),
            .init(latitude: 0, longitude: 150, boundary: .segment),
            .init(latitude: 0, longitude: 150),
            .init(latitude: 0.001, longitude: 150)
        ]
        let total = RouteGeometry.totalDistance(of: points)
        XCTAssertEqual(total, 6_371_000 * 0.002 * Double.pi / 180, accuracy: 1e-8)
        let first = try XCTUnwrap(RouteGeometry.samplePoint(along: points, atProgress: 0.25))
        XCTAssertEqual(first.longitude, 0)
        XCTAssertEqual(first.latitude, 0.0005, accuracy: 1e-12)
        let second = try XCTUnwrap(RouteGeometry.samplePoint(along: points, atProgress: 0.75))
        XCTAssertEqual(second.longitude, 150)
        XCTAssertEqual(second.latitude, 0.0005, accuracy: 1e-12)
        var engine = RoutePlaybackEngine(points: points, speed: total)
        engine.play()
        engine.tick(dt: 0.4999)
        XCTAssertEqual(try XCTUnwrap(engine.headingDegrees), 0, accuracy: 1e-9)
        XCTAssertEqual(engine.currentPoint?.longitude, 0)
        engine.tick(dt: 0.0002)
        XCTAssertEqual(engine.currentPoint?.longitude, 150)
        XCTAssertEqual(try XCTUnwrap(engine.headingDegrees), 0, accuracy: 1e-9)
    }

    func testIsolatedPointsAndReloadDoNotReplayThePreviousRoute() {
        var engine = RoutePlaybackEngine(points: hundredMeters, speed: 1, loopMode: .pingPong)
        engine.play()
        engine.tick(dt: 130)
        let point = RoutePoint(latitude: 12, longitude: 34)
        let samples: [[RoutePoint]] = [[point], [point, point], [point, .init(latitude: 10, longitude: 10, boundary: .track)]]
        for points in samples {
            engine = RoutePlaybackEngine(points: points)
            engine.play()
            XCTAssertFalse(engine.isPlaying)
            XCTAssertFalse(engine.isReturning)
            XCTAssertNil(engine.tick(dt: 5))
            XCTAssertEqual(engine.currentPoint, point)
            XCTAssertEqual(engine.progress, 0)
            XCTAssertNil(engine.headingDegrees)
        }
    }

    func testCompactMapDrawingKeepsSegmentEndpointsAndDoesNotEditSource() throws {
        let points = (0..<5_001).map { index in
            RoutePoint(latitude: 0, longitude: Double(index) / 1_000,
                       boundary: index == 2_000 ? .segment : nil)
        }
        let segments = RouteGeometry.previewSegments(of: points)
        XCTAssertEqual(segments.map(\.id), [0, 2_000])
        XCTAssertEqual(try XCTUnwrap(segments.first?.coordinates.first).longitude, 0)
        XCTAssertEqual(try XCTUnwrap(segments.first?.coordinates.last).longitude, 1.999)
        XCTAssertEqual(try XCTUnwrap(segments.last?.coordinates.first).longitude, 2)
        XCTAssertEqual(try XCTUnwrap(segments.last?.coordinates.last).longitude, 5)
        XCTAssertLessThan(segments.reduce(0) { $0 + $1.coordinates.count }, 2_001)
        XCTAssertEqual(points.count, 5_001)
        let isolated = (0...RouteGeometry.maximumMapSegments).map { index in
            RoutePoint(latitude: 0, longitude: Double(index) / 1_000, boundary: index == 0 ? nil : .segment)
        }
        XCTAssertEqual(RouteGeometry.previewSegments(of: isolated).count, RouteGeometry.maximumMapSegments)
        XCTAssertEqual(RouteGeometry.totalDistance(of: isolated), 0)
    }

    func testAntimeridianAndLegacyRouteDecoding() throws {
        let json = #"[{"latitude":0,"longitude":179,"altitude":0},{"latitude":0,"longitude":-179,"altitude":2}]"#
        var points = try JSONDecoder().decode([RoutePoint].self, from: Data(json.utf8))
        XCTAssertTrue(points.allSatisfy { $0.boundary == nil })
        let middle = try XCTUnwrap(RouteGeometry.samplePoint(along: points, atProgress: 0.5))
        XCTAssertEqual(abs(middle.longitude), 180, accuracy: 1e-9)
        XCTAssertEqual(middle.altitude, 1, accuracy: 1e-9)
        points[1].boundary = .segment
        XCTAssertEqual(try JSONDecoder().decode([RoutePoint].self, from: JSONEncoder().encode(points)), points)
    }

    /// Virtual elapsed time checks arithmetic only. A real display,
    /// background transition and task teardown still require UI tests.
    func testPreviewCheckpointsWithVirtualClock() {
        XCTAssertEqual(JoystickMover.deadZone, 0.12)
        XCTAssertEqual(JoystickPreview.stepMilliseconds, 350)
        let expected: [(Double, Double, Bool)] = [
            (30, 42, false), (60, 84, false), (90, 74, true), (180, 52, false), (300, 20, false)
        ]
        var engine = RoutePlaybackEngine(points: hundredMeters, speed: 1.4, loopMode: .pingPong)
        engine.play()
        let interval = Double(JoystickPreview.stepMilliseconds) / 1_000
        var previous = 0.0
        for (second, distance, returning) in expected {
            let elapsed = second - previous
            let ticks = Int(elapsed / interval)
            for _ in 0..<ticks { engine.tick(dt: interval) }
            let remainder = elapsed - Double(ticks) * interval
            if remainder > 0 { engine.tick(dt: remainder) }
            XCTAssertEqual(engine.distanceTravelled, distance, accuracy: 1e-8)
            XCTAssertEqual(engine.isReturning, returning)
            XCTAssertEqual(engine.progress, distance / 100, accuracy: 1e-10)
            previous = second
        }
    }

    func testAntimeridianPreviewSplitsAndJoystickOffsetWraps() {
        let points = [
            RoutePoint(latitude: 0, longitude: 179),
            RoutePoint(latitude: 0, longitude: -179),
            RoutePoint(latitude: 0, longitude: -178)
        ]
        let preview = RouteGeometry.preview(of: points)
        XCTAssertFalse(preview.isPartial)
        XCTAssertEqual(preview.segments.count, 2)
        XCTAssertEqual(preview.segments[0].coordinates.map(\.longitude), [179])
        XCTAssertEqual(preview.segments[1].coordinates.map(\.longitude), [-179, -178])
        let moved = RouteGeometry.offset(latitude: 0, longitude: 179.999,
                                         meters: 1_000, bearingDegrees: 90)
        XCTAssertLessThan(moved.longitude, -179.9)
        let isolated = (0...RouteGeometry.maximumMapSegments).map { index in
            RoutePoint(latitude: 0, longitude: Double(index) / 1_000, boundary: index == 0 ? nil : .segment)
        }
        XCTAssertTrue(RouteGeometry.preview(of: isolated).isPartial)
    }

    func testAppendingPreviewIsIncrementalAndKeepsPartialTruthful() {
        let first = RoutePoint(latitude: 0, longitude: 179)
        let second = RoutePoint(latitude: 0, longitude: -179)
        let third = RoutePoint(latitude: 0, longitude: -178)
        // First point, then an antimeridian crossing splits, then a
        // normal append extends the last segment.
        var state = RouteGeometry.appendingPreview(
            segments: [], isPartial: false, previous: nil, point: first, newIndex: 0)
        XCTAssertEqual(state?.segments.count, 1)
        state = RouteGeometry.appendingPreview(
            segments: state!.segments, isPartial: false,
            previous: first, point: second, newIndex: 1)
        XCTAssertEqual(state?.segments.count, 2, "Crossing append was not split")
        XCTAssertEqual(state?.segments[1].id, 1)
        state = RouteGeometry.appendingPreview(
            segments: state!.segments, isPartial: false,
            previous: second, point: third, newIndex: 2)
        XCTAssertEqual(state?.segments.count, 2)
        XCTAssertEqual(state?.segments[1].coordinates.map(\.longitude), [-179, -178])
        XCTAssertEqual(state?.isPartial, false)
        // A truncated preview stays partial and does not draw a
        // line from the truncated tail to the new point.
        let partial = RouteGeometry.appendingPreview(
            segments: state!.segments, isPartial: true,
            previous: third, point: RoutePoint(latitude: 1, longitude: -177), newIndex: 3)
        XCTAssertEqual(partial?.isPartial, true)
        XCTAssertEqual(partial?.segments.count, 2)
        XCTAssertEqual(partial?.segments[1].coordinates.map(\.longitude), [-179, -178])
        // State that does not end at the previous point must fall
        // back to a full recompute (nil), never guess.
        XCTAssertNil(RouteGeometry.appendingPreview(
            segments: state!.segments, isPartial: false,
            previous: first, point: third, newIndex: 3))
        XCTAssertNil(RouteGeometry.appendingPreview(
            segments: state!.segments, isPartial: false,
            previous: nil, point: third, newIndex: 3))
    }
}
