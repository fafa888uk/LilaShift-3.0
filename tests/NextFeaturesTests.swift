// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import GestaltX

final class RoutePlaybackEngineTests: XCTestCase {
    private let route = [
        RoutePoint(latitude: 35.0, longitude: 139.0),
        RoutePoint(latitude: 35.01, longitude: 139.0),
    ]

    func testPlaybackFinishesOnce() {
        var engine = RoutePlaybackEngine(points: route, speed: 1000)
        engine.play()
        _ = engine.tick(dt: 10)
        XCTAssertTrue(engine.isFinished)
        XCTAssertEqual(engine.progress, 1, accuracy: 0.001)
    }

    func testLoopWraps() {
        var engine = RoutePlaybackEngine(points: route, speed: 1000, loopMode: .loop)
        engine.play()
        _ = engine.tick(dt: 10)
        XCTAssertFalse(engine.isFinished)
        XCTAssertLessThan(engine.progress, 1)
    }

    func testPingPongReverses() {
        var engine = RoutePlaybackEngine(points: route, speed: 1000, loopMode: .pingPong)
        engine.play()
        _ = engine.tick(dt: 10)
        XCTAssertEqual(engine.progress, 1, accuracy: 0.001)
        _ = engine.tick(dt: 0.5)
        XCTAssertLessThan(engine.progress, 1)
    }

    func testJoystickDeadZoneAndMove() {
        var mover = JoystickMover(start: route[0], maxSpeed: 10)
        XCTAssertEqual(mover.tick(vectorX: 0.05, vectorY: 0.05, dt: 1), route[0])
        let moved = mover.tick(vectorX: 0, vectorY: 1, dt: 1)
        XCTAssertGreaterThan(moved.latitude, route[0].latitude)
    }
}

final class NetworkDoctorTests: XCTestCase {
    func testSNIFiltered() {
        var e = DoctorEvidence()
        e.dns = .ok(milliseconds: 20)
        e.tcp443 = .ok(milliseconds: 40)
        e.tlsSNI = .failed(reason: "reset")
        e.tlsNoSNI = .ok(milliseconds: 60)
        XCTAssertEqual(NetworkDoctor.diagnose(e), .sniFiltered)
    }

    func testDNSPolluted() {
        var e = DoctorEvidence()
        e.dns = .failed(reason: "mismatch")
        e.dnsOverHTTPS = .ok(milliseconds: 30)
        XCTAssertEqual(NetworkDoctor.diagnose(e), .dnsPolluted)
    }

    func testHealthyAndIPUnreachable() {
        var ok = DoctorEvidence()
        ok.dns = .ok(milliseconds: 10)
        ok.http = .ok(milliseconds: 100)
        XCTAssertEqual(NetworkDoctor.diagnose(ok), .healthy)

        var dead = DoctorEvidence()
        dead.dns = .ok(milliseconds: 10)
        dead.icmp = .failed(reason: "timeout")
        dead.tcp443 = .failed(reason: "timeout")
        XCTAssertEqual(NetworkDoctor.diagnose(dead), .ipUnreachable)
    }
}

final class SideloadUpdateTrackerTests: XCTestCase {
    func testVersionCompare() {
        XCTAssertTrue(VersionCompare.isNewer("v1.10.0", than: "1.9.9"))
        XCTAssertFalse(VersionCompare.isNewer("1.0", than: "1.0.0"))
    }

    func testStableChannelSkipsPrerelease() throws {
        let json = """
        [{"tag_name":"v2.0.0-beta","name":null,"prerelease":true,"draft":false,
          "body":null,"assets":[]},
         {"tag_name":"v1.5.0","name":null,"prerelease":false,"draft":false,
          "body":"notes","assets":[{"name":"App.ipa",
          "browser_download_url":"https://example.com/App.ipa"}]}]
        """
        let releases = try JSONDecoder().decode(
            [GitHubRelease].self, from: Data(json.utf8))
        let app = TrackedApp(id: "com.example.app", name: "App",
                             installedVersion: "1.4.0", channel: .stable)
        let update = SideloadUpdateTracker.update(from: releases, for: app)
        XCTAssertEqual(update?.version, "v1.5.0")
        XCTAssertNotNil(update?.downloadURL)
    }
}
