// SPDX-License-Identifier: AGPL-3.0-only
import CoreLocation
import Foundation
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
        // Same meridian: L = 6_371_000 * 0.01 * π / 180 m.
        // 10,000 m crosses 8 ends, 10,500 m crosses 9. Neither
        // input lands exactly on the far endpoint.
        XCTAssertEqual(engine.progress, 0.993216059189, accuracy: 1e-9)
        XCTAssertFalse(engine.isReturning)
        _ = engine.tick(dt: 0.5)
        XCTAssertLessThan(engine.progress, 1)
        XCTAssertEqual(engine.progress, 0.557123137851, accuracy: 1e-9)
        XCTAssertTrue(engine.isReturning)

        engine.stop()
        engine.speed = engine.totalDistance
        engine.play()
        _ = engine.tick(dt: 1)
        XCTAssertEqual(engine.progress, 1, accuracy: 0.001)
        XCTAssertTrue(engine.isReturning)
    }

    func testPreviewRejectsInvalidSamplesAndLimitsSpeed() throws {
        let origin = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let north = CGSize(width: 0, height: 1)
        XCTAssertEqual(JoystickMover.deadZone, 0.12)
        XCTAssertEqual(JoystickPreview.stepMilliseconds, 350)
        XCTAssertNil(JoystickPreview.step(from: origin, vector: CGSize(width: 0.12, height: 0), speed: 1))
        XCTAssertNil(JoystickPreview.step(from: origin, vector: north, speed: 0))
        XCTAssertNil(JoystickPreview.step(from: origin, vector: north, speed: .nan))
        XCTAssertNil(JoystickPreview.step(from: origin, vector: north, speed: 1, dt: .infinity))
        XCTAssertNil(JoystickPreview.step(from: origin, vector: north, speed: 1, dt: -1))
        XCTAssertNil(JoystickPreview.step(from: origin, vector: CGSize(width: CGFloat.nan, height: 1), speed: 1))
        XCTAssertNil(JoystickPreview.step(from: .init(latitude: 95, longitude: 0), vector: north, speed: 1))
        let diagonal = try XCTUnwrap(JoystickPreview.step(from: origin, vector: .init(width: 1, height: -1), speed: 5, dt: 1))
        XCTAssertLessThan(diagonal.latitude, 0)
        XCTAssertGreaterThan(diagonal.longitude, 0)
        XCTAssertEqual(hypot(diagonal.latitude, diagonal.longitude) * 111_320, 5, accuracy: 1e-9)
    }

    func testJoystickDeadZoneAndMove() {
        var mover = JoystickMover(start: route[0], maxSpeed: 10)
        XCTAssertEqual(mover.tick(vectorX: 0.05, vectorY: 0.05, dt: 1), route[0])
        let moved = mover.tick(vectorX: 0, vectorY: 1, dt: 1)
        XCTAssertGreaterThan(moved.latitude, route[0].latitude)
    }

    /// Pre-start preview: a held vector is consumed per 350 ms
    /// tick, so repeated steps keep moving the pin; the dead
    /// zone produces no step and coordinates clamp at the poles
    /// and the antimeridian.
    func testJoystickPreviewStepDeadZoneHoldAndClamp() {
        let pin = CLLocationCoordinate2D(latitude: 35, longitude: 139)
        XCTAssertNil(JoystickPreview.step(
            from: pin, vector: CGSize(width: 0.05, height: 0.05), speed: 1.4))
        XCTAssertNil(JoystickPreview.step(
            from: pin, vector: .zero, speed: 1.4))
        var current = pin
        for _ in 0..<10 {
            let next = JoystickPreview.step(
                from: current, vector: CGSize(width: 0, height: 1), speed: 1.4)
            XCTAssertNotNil(next)
            current = next!
        }
        // 10 ticks x 0.35 s at walk speed, due north.
        XCTAssertEqual(current.latitude, 35 + 10 * 1.4 * 0.35 / 111_320, accuracy: 1e-9)
        XCTAssertEqual(current.longitude, 139, accuracy: 1e-12)
        let pole = JoystickPreview.step(
            from: CLLocationCoordinate2D(latitude: 89.999999, longitude: 179.999999),
            vector: CGSize(width: 1, height: 1), speed: 13.9)
        XCTAssertEqual(pole?.latitude, 90)
        XCTAssertEqual(pole?.longitude, 180)
        let south = JoystickPreview.step(
            from: CLLocationCoordinate2D(latitude: -89.999999, longitude: -179.999999),
            vector: CGSize(width: -1, height: -1), speed: 13.9)
        XCTAssertEqual(south?.latitude, -90)
        XCTAssertEqual(south?.longitude, -180)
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

final class SideloadReleaseSelectionTests: XCTestCase {
    private func releases(_ assets: [String], tag: String = "v1.5.0") throws -> [GitHubRelease] {
        let list = assets.map {
            "{\"name\":\"\($0)\",\"browser_download_url\":\"https://example.com/\($0)\"}"
        }.joined(separator: ",")
        let json = "[{\"tag_name\":\"\(tag)\",\"name\":null,\"prerelease\":false,"
            + "\"draft\":false,\"body\":null,\"assets\":[\(list)]}]"
        return try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
    }
    private var app: TrackedApp {
        TrackedApp(id: "com.example.feather", name: "Feather", installedVersion: "1.4.0",
                   githubRepo: "owner/Feather")
    }

    func testPaginationURLsAndLimits() {
        XCTAssertEqual(SideloadUpdateTracker.releasesURL(repo: "o/r")?.absoluteString,
                       "https://api.github.com/repos/o/r/releases?per_page=100&page=1")
        XCTAssertEqual(SideloadUpdateTracker.releasesURL(repo: "o/r", page: 10)?.absoluteString,
                       "https://api.github.com/repos/o/r/releases?per_page=100&page=10")
        XCTAssertNil(SideloadUpdateTracker.releasesURL(repo: "o/r", page: 11))
        XCTAssertEqual(SideloadUpdateTracker.pagination(afterPage: 1, receivedCount: 100),
                       .nextPage(2))
        XCTAssertEqual(SideloadUpdateTracker.pagination(afterPage: 3, receivedCount: 42),
                       .complete)
        XCTAssertEqual(SideloadUpdateTracker.pagination(afterPage: 10, receivedCount: 100),
                       .incomplete)
        XCTAssertEqual(SideloadUpdateTracker.pagination(afterPage: 10, receivedCount: 99),
                       .complete)
    }

    func testUniqueIPASelection() throws {
        // Single IPA wins outright.
        var update = SideloadUpdateTracker.update(
            from: try releases(["Whatever.ipa", "notes.txt"]), for: app)
        XCTAssertEqual(update?.downloadURL?.lastPathComponent, "Whatever.ipa")
        // Several IPAs: the one matching the app name.
        update = SideloadUpdateTracker.update(
            from: try releases(["Other.ipa", "Feather.ipa"]), for: app)
        XCTAssertEqual(update?.downloadURL?.lastPathComponent, "Feather.ipa")
        // Name matches two, version narrows to one.
        update = SideloadUpdateTracker.update(
            from: try releases(["Feather-1.4.0.ipa", "Feather-1.5.0.ipa"]), for: app)
        XCTAssertEqual(update?.downloadURL?.lastPathComponent, "Feather-1.5.0.ipa")
        // Version alone can identify it.
        update = SideloadUpdateTracker.update(
            from: try releases(["Alpha.ipa", "Beta-1.5.0.ipa"]), for: app)
        XCTAssertEqual(update?.downloadURL?.lastPathComponent, "Beta-1.5.0.ipa")
    }

    func testNonVersionTagsNeverWinAndChannelsStayIndependent() throws {
        for invalid in ["build2026", "release-9.9", "latest", "1.0a", "1..2", "v", "1.0-", ""] {
            XCTAssertFalse(VersionCompare.isValidVersion(invalid), invalid)
            XCTAssertFalse(VersionCompare.isNewer(invalid, than: "1.0"), invalid)
        }
        for valid in ["1", "v1.2", "V1.2.3-beta.1", "1.2.3+build.4", "2026.1"] {
            XCTAssertTrue(VersionCompare.isValidVersion(valid), valid)
        }
        let json = """
        [{"tag_name":"build2026","name":null,"prerelease":false,"draft":false,"body":null,
          "assets":[{"name":"Feather.ipa","browser_download_url":"https://example.com/f.ipa"}]},
         {"tag_name":"v2.0.0-beta.1","name":null,"prerelease":false,"draft":false,"body":null,
          "assets":[{"name":"Feather.ipa","browser_download_url":"https://example.com/f.ipa"}]},
         {"tag_name":"v1.5.0","name":null,"prerelease":false,"draft":false,"body":null,
          "assets":[{"name":"Feather.ipa","browser_download_url":"https://example.com/f.ipa"}]}]
        """
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
        var tracked = app
        XCTAssertEqual(SideloadUpdateTracker.update(from: releases, for: tracked)?.version, "v1.5.0")
        tracked.channel = .beta
        let beta = SideloadUpdateTracker.update(from: releases, for: tracked)
        XCTAssertEqual(beta?.version, "v2.0.0-beta.1")
        XCTAssertEqual(beta?.isPrerelease, true)
        // An invalid installed version yields no judgement at all.
        tracked.installedVersion = "build2026"
        XCTAssertNil(SideloadUpdateTracker.update(from: releases, for: tracked))
    }

    func testEqualVersionReleasesPreferUnambiguousIPA() throws {
        let json = """
        [{"tag_name":"1.5.0","name":null,"prerelease":false,"draft":false,"body":null,"assets":[]},
         {"tag_name":"v1.5.0","name":null,"prerelease":false,"draft":false,"body":null,
          "assets":[{"name":"Feather.ipa","browser_download_url":"https://example.com/f.ipa"}]}]
        """
        let releases = try JSONDecoder().decode([GitHubRelease].self, from: Data(json.utf8))
        let update = SideloadUpdateTracker.update(from: releases, for: app)
        XCTAssertNotNil(update?.downloadURL)
        XCTAssertEqual(update?.downloadAmbiguous, false)
    }

    func testAmbiguousOrMissingIPAIsVersionOnly() throws {
        // Two name matches, no version to separate them.
        var update = SideloadUpdateTracker.update(
            from: try releases(["Feather-arm64.ipa", "Feather-universal.ipa"]), for: app)
        XCTAssertEqual(update?.version, "v1.5.0")
        XCTAssertNil(update?.downloadURL)
        XCTAssertEqual(update?.downloadAmbiguous, true)
        // No match at all.
        update = SideloadUpdateTracker.update(
            from: try releases(["Alpha.ipa", "Beta.ipa"]), for: app)
        XCTAssertNil(update?.downloadURL)
        // Best release has no IPA: version info only, not installable,
        // and explicitly not ambiguous.
        update = SideloadUpdateTracker.update(
            from: try releases(["source.zip"]), for: app)
        XCTAssertEqual(update?.version, "v1.5.0")
        XCTAssertNil(update?.downloadURL)
        XCTAssertEqual(update?.downloadAmbiguous, false)
    }
}

final class SideloadCheckStateTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private func update(_ version: String, installable: Bool = true) -> AvailableUpdate {
        AvailableUpdate(appID: "com.example.app", appName: "App", version: version,
                        downloadURL: installable ? URL(string: "https://example.com/App.ipa") : nil,
                        releaseNotes: nil, isPrerelease: false)
    }

    func testSuccessAndFailureRetryWindowsArePerApp() {
        var ok = SideloadCheckState()
        XCTAssertTrue(ok.isDue(at: start))
        ok.recordSuccess(update: update("1.5.0"), at: start)
        XCTAssertEqual(ok.nextEligibleAt, start.addingTimeInterval(6 * 3600))
        XCTAssertFalse(ok.isDue(at: start.addingTimeInterval(6 * 3600 - 1)))
        XCTAssertTrue(ok.isDue(at: start.addingTimeInterval(6 * 3600)))

        var failed = SideloadCheckState()
        failed.recordFailure("network", at: start)
        XCTAssertEqual(failed.nextEligibleAt, start.addingTimeInterval(15 * 60))
        XCTAssertTrue(failed.isDue(at: start.addingTimeInterval(15 * 60)))
        // The failed app becomes due long before the successful one;
        // neither clock delays the other.
        XCTAssertFalse(ok.isDue(at: start.addingTimeInterval(15 * 60)))
        XCTAssertEqual(SideloadCheckState.earliestNextEligible(
            in: [ok, failed], at: start), start.addingTimeInterval(15 * 60))
        XCTAssertEqual(SideloadCheckState.earliestNextEligible(
            in: [ok, SideloadCheckState()], at: start), start)
    }

    func testFailureKeepsLastSuccessfulResult() {
        var state = SideloadCheckState()
        state.recordSuccess(update: update("1.5.0"), at: start)
        let later = start.addingTimeInterval(3600)
        state.recordFailure("network", at: later)
        XCTAssertEqual(state.lastSuccessAt, start)
        XCTAssertEqual(state.lastUpdate?.version, "1.5.0")
        XCTAssertEqual(state.visibleUpdate?.version, "1.5.0")
        XCTAssertEqual(state.lastError, "network")
        XCTAssertEqual(state.nextEligibleAt, later.addingTimeInterval(15 * 60))
        state.recordSuccess(update: nil, at: later.addingTimeInterval(900))
        XCTAssertNil(state.lastError)
        XCTAssertNil(state.lastUpdate)
    }

    func testIgnoreAndResumeWithNormalizedVersion() {
        var state = SideloadCheckState()
        state.recordSuccess(update: update("v1.5.0"), at: start)
        XCTAssertTrue(state.shouldNotify(update("1.5.0")))
        state.ignore(version: "V1.5.0")
        XCTAssertNil(state.visibleUpdate)
        XCTAssertFalse(state.shouldNotify(update("1.5.0")))
        // A different version is not covered by the ignore.
        state.recordSuccess(update: update("1.6.0"), at: start)
        XCTAssertEqual(state.visibleUpdate?.version, "1.6.0")
        XCTAssertTrue(state.shouldNotify(update("1.6.0")))
        // Resuming re-surfaces and re-notifies the ignored version.
        state.recordSuccess(update: update("1.5.0"), at: start)
        state.markNotified(update("1.5.0"))
        state.resumeAlerts()
        XCTAssertEqual(state.visibleUpdate?.version, "1.5.0")
        XCTAssertTrue(state.shouldNotify(update("v1.5.0")))
    }

    func testNotificationDedupeIgnoresVPrefixAndNeedsIPA() {
        var state = SideloadCheckState()
        state.markNotified(update("v1.5.0"))
        XCTAssertFalse(state.shouldNotify(update("1.5.0")))
        XCTAssertTrue(state.shouldNotify(update("1.5.1")))
        XCTAssertFalse(state.shouldNotify(update("1.6.0", installable: false)))
    }

    func testStateCodableRoundTrip() throws {
        var state = SideloadCheckState()
        state.recordSuccess(update: update("v1.5.0"), at: start)
        state.ignore(version: "1.4.0")
        let decoded = try JSONDecoder().decode(
            SideloadCheckState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        // States persisted before downloadAmbiguous existed still decode.
        let legacy = #"{"lastUpdate":{"appID":"com.example.app","appName":"App","version":"1.5.0","isPrerelease":false}}"#
        let migrated = try JSONDecoder().decode(SideloadCheckState.self, from: Data(legacy.utf8))
        XCTAssertEqual(migrated.lastUpdate?.version, "1.5.0")
        XCTAssertNil(migrated.lastUpdate?.downloadAmbiguous)
    }
}

final class NextFeaturesEdgeTests: XCTestCase {
    func testLongLoopAndPause() {
        let points = [RoutePoint(latitude: 0, longitude: 0), RoutePoint(latitude: 0, longitude: 0.01)]
        let meters = RouteGeometry.totalDistance(of: points)
        var route = RoutePlaybackEngine(points: points, speed: meters, loopMode: .loop)
        route.play()
        route.tick(dt: 8.25)
        XCTAssertEqual(route.progress, 0.25, accuracy: 1e-6)
        route.pause()
        XCTAssertNil(route.tick(dt: 50))
        route.play()
        route.tick(dt: 0.25)
        XCTAssertEqual(route.progress, 0.5, accuracy: 1e-6)
    }

    func testNoPointCannotPlay() {
        var route = RoutePlaybackEngine(points: [])
        route.play()
        XCTAssertFalse(route.isPlaying)
    }

    func testNoPingIsNotEvidenceOfAnUnreachableIP() {
        var evidence = DoctorEvidence()
        evidence.tcp443 = .failed(reason: "timeout")
        XCTAssertEqual(NetworkDoctor.diagnose(evidence), .inconclusive)
    }

    func testAltSourceChannelAndStableAfterBeta() throws {
        let raw = """
        {"apps":[{"name":"App","bundleIdentifier":"test.app","versions":[
        {"version":"2.0-beta.4"},{"version":"1.9"}]}]}
        """
        let source = try JSONDecoder().decode(SideloadUpdateTracker.AltStoreSource.self, from: Data(raw.utf8))
        var app = TrackedApp(id: "test.app", name: "App", installedVersion: "1.8")
        XCTAssertEqual(SideloadUpdateTracker.update(from: source, for: app)?.version, "1.9")
        app.channel = .beta
        XCTAssertTrue(SideloadUpdateTracker.update(from: source, for: app)?.isPrerelease == true)
        XCTAssertTrue(VersionCompare.isNewer("2.0", than: "2.0-beta.4"))
        XCTAssertTrue(VersionCompare.isNewer("2.0-beta.11", than: "2.0-beta.4"))
    }
}

final class SideloadHTTPSTests: XCTestCase {
    func testRedirectTargetsRequireCredentialFreeHTTPS() throws {
        XCTAssertTrue(SideloadHTTPS.allowed(try XCTUnwrap(URL(string: "https://example.org/app.ipa?version=3"))))
        for address in ["http://example.org/a", "file:///tmp/item", "https://user@example.org/feed", "https://example.org/a#part"] {
            XCTAssertFalse(SideloadHTTPS.allowed(try XCTUnwrap(URL(string: address))))
        }
    }
}
