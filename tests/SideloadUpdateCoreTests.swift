// SPDX-License-Identifier: GPL-3.0-only
// Tests for sideload update tracking: the channel filter, the
// version comparison, the update evaluator's honesty gates
// (buildUnverified, verified-package bundle match) and the
// badge state machine. Network fetching is not exercised here.
import Foundation
import XCTest
@testable import GestaltX

final class SideloadUpdateCoreTests: XCTestCase {

    // MARK: Channel filter

    func testWithdrawnTitlesAreExcludedEverywhere() {
        for title in ["1.2.0 (do not use)", "Release withdrawn", "recalled build", "yanked"] {
            XCTAssertNil(SideloadChannelFilter.classify(tag: "1.2.0", prerelease: false, title: title))
        }
    }

    func testNightlyMarkersOnlyReachNightly() {
        for tag in ["nightly-2026", "1.2.0-dev", "2.0-canary", "1.0-snapshot", "exp-experimental"] {
            XCTAssertEqual(SideloadChannelFilter.classify(tag: tag, prerelease: false, title: tag), .nightly)
            XCTAssertFalse(SideloadChannelFilter.matchesChannel(tag: tag, prerelease: false, title: tag, userChannel: .stable))
            XCTAssertFalse(SideloadChannelFilter.matchesChannel(tag: tag, prerelease: false, title: tag, userChannel: .beta))
            XCTAssertTrue(SideloadChannelFilter.matchesChannel(tag: tag, prerelease: false, title: tag, userChannel: .nightly))
        }
    }

    func testBetaMarkersOnlyReachBetaAndNightly() {
        XCTAssertEqual(SideloadChannelFilter.classify(tag: "1.2.0", prerelease: true, title: "1.2.0"), .beta)
        XCTAssertEqual(SideloadChannelFilter.classify(tag: "1.2.0-beta.1", prerelease: false, title: "x"), .beta)
        XCTAssertEqual(SideloadChannelFilter.classify(tag: "1.2a", prerelease: false, title: "x"), .beta)
        XCTAssertFalse(SideloadChannelFilter.matchesChannel(tag: "1.2.0-beta.1", prerelease: false, title: "x", userChannel: .stable))
        XCTAssertTrue(SideloadChannelFilter.matchesChannel(tag: "1.2.0-beta.1", prerelease: false, title: "x", userChannel: .beta))
    }

    func testStableReachesEveryone() {
        XCTAssertEqual(SideloadChannelFilter.classify(tag: "v1.2.3", prerelease: false, title: "1.2.3"), .stable)
        for channel in SideloadChannel.allCases {
            XCTAssertTrue(SideloadChannelFilter.matchesChannel(tag: "v1.2.3", prerelease: false, title: "1.2.3", userChannel: channel))
        }
    }

    // MARK: Version comparison

    func testVersionOrdering() {
        func cmp(_ a: String, _ b: String) -> Int {
            SideloadVersion.compare(SideloadVersion.parse(a)!, SideloadVersion.parse(b)!)
        }
        XCTAssertEqual(cmp("1.2", "1.2.0"), 0)
        XCTAssertEqual(cmp("1.10.0", "1.9.9"), 1)
        XCTAssertEqual(cmp("1.3.6c", "1.3.6"), 1)
        XCTAssertEqual(cmp("1.3.6b", "1.3.6c"), -1)
        XCTAssertEqual(cmp("2.0.0-beta.1", "2.0.0"), -1)
        XCTAssertEqual(cmp("2.0.0-beta.2", "2.0.0-beta.1"), 1)
        XCTAssertEqual(cmp("v1.0.1", "1.0.0"), 1)
        XCTAssertNil(SideloadVersion.parse("nightly-2026"))
        XCTAssertNil(SideloadVersion.parse(""))
    }

    // MARK: Evaluator gates

    private func app(installed: String, build: String? = nil,
                     release: SideloadRelease?) -> TrackedSideloadApp {
        TrackedSideloadApp(name: "Demo", repo: "owner/demo", bundleId: "com.example.demo",
                           installedVersion: installed, installedBuild: build,
                           latestRelease: release)
    }

    private func release(_ tag: String, build: String? = nil,
                         verified: SideloadVerifiedPackage? = nil) -> SideloadRelease {
        SideloadRelease(tag: tag, title: tag, url: "", prerelease: false,
                        publishedAt: nil, assets: [], channel: .stable,
                        build: build, verifiedPackage: verified)
    }

    func testNewerMarketingVersionIsUpdate() {
        let tracked = app(installed: "1.2.0", release: release("1.3.0"))
        XCTAssertEqual(SideloadUpdateEvaluator.status(of: tracked), .update)
        XCTAssertTrue(SideloadUpdateEvaluator.hasUpdate(tracked))
    }

    func testSameVersionWithoutBuildsIsBuildUnverifiedNotUpdate() {
        let tracked = app(installed: "1.3.0", release: release("1.3.0"))
        XCTAssertEqual(SideloadUpdateEvaluator.status(of: tracked), .buildUnverified)
        XCTAssertFalse(SideloadUpdateEvaluator.hasUpdate(tracked))
    }

    func testSameVersionBuildDecides() {
        XCTAssertEqual(SideloadUpdateEvaluator.status(
            of: app(installed: "1.3.0", build: "100", release: release("1.3.0", build: "101"))), .update)
        XCTAssertEqual(SideloadUpdateEvaluator.status(
            of: app(installed: "1.3.0", build: "101", release: release("1.3.0", build: "101"))), .current)
        XCTAssertEqual(SideloadUpdateEvaluator.status(
            of: app(installed: "1.3.0", build: "102", release: release("1.3.0", build: "101"))), .ahead)
    }

    func testVerifiedPackageBundleMismatchBlocksUpdate() {
        let tracked = app(installed: "1.0.0", release: release(
            "2.0.0", verified: SideloadVerifiedPackage(bundleId: "com.other.app", version: "2.0.0", build: nil)))
        XCTAssertEqual(SideloadUpdateEvaluator.status(of: tracked), .update)
        XCTAssertFalse(SideloadUpdateEvaluator.hasUpdate(tracked))
    }

    func testBadgeIsDerivedCount() {
        var library = SideloadUpdateLibrary()
        library.apps = [
            app(installed: "1.0.0", release: release("2.0.0")),
            app(installed: "2.0.0", release: release("2.0.0")),
            app(installed: "1.0.0", release: nil),
        ]
        XCTAssertEqual(SideloadUpdateEvaluator.badgeCount(library), 1)
    }

    // MARK: Imports

    func testManifestImport() throws {
        let json = #"{"installedApps":[{"bundleIdentifier":"com.example.a","installedVersion":"1.2.0","installedBuildVersion":"42"}]}"#
        let apps = try SideloadImporter.importManifest(Data(json.utf8))
        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps[0].id, "bundle:com.example.a")
        XCTAssertEqual(apps[0].installedVersion, "1.2.0")
        XCTAssertEqual(apps[0].installedBuild, "42")
        XCTAssertTrue(apps[0].installationConfirmed)
    }

    func testSourceImportKeepsInstalledVersionEmpty() throws {
        let json = #"{"apps":[{"name":"Demo","bundleIdentifier":"com.example.demo"}]}"#
        let apps = try SideloadImporter.importSource(Data(json.utf8))
        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps[0].installedVersion, "")
        XCTAssertFalse(apps[0].monitorUpdates)
    }

    func testAPIParsingSkipsDraftsAndFiltersChannel() throws {
        let json = """
        [{"tag_name":"9.9.9","name":"skip me","draft":true,"prerelease":false,"assets":[]},
         {"tag_name":"1.0.0-beta.1","name":"beta","draft":false,"prerelease":true,"assets":[]},
         {"tag_name":"1.0.0","name":"stable","draft":false,"prerelease":false,
          "assets":[{"name":"Demo.ipa","browser_download_url":"https://example.invalid/Demo.ipa","size":10}]}]
        """
        let stable = try SideloadReleaseFetcher.parseAPIReleases(Data(json.utf8), channel: .stable)
        XCTAssertEqual(stable.map(\.tag), ["1.0.0"])
        XCTAssertEqual(stable.first?.ipaAsset?.name, "Demo.ipa")
        let beta = try SideloadReleaseFetcher.parseAPIReleases(Data(json.utf8), channel: .beta)
        XCTAssertEqual(beta.map(\.tag), ["1.0.0-beta.1", "1.0.0"])
    }
}
