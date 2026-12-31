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

    func testDatedLibrarySurvivesBothEncoderGenerations() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try SideloadUpdateStorage.load(from: url), SideloadUpdateLibrary())
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var row = app(installed: "1", release: release("v2"))
        row.lastChecked = date
        row.latestRelease?.publishedAt = date
        let pending = PendingSideloadInstall(appID: row.id, offeredVersion: "2", offeredBuild: nil, handedOverAt: date)
        let library = SideloadUpdateLibrary(apps: [row], pendingInstalls: [pending])
        try SideloadUpdateStorage.save(library, to: url)
        XCTAssertEqual(try SideloadUpdateStorage.load(from: url), library)
        try JSONEncoder().encode(library).write(to: url)
        XCTAssertEqual(try SideloadUpdateStorage.load(from: url), library)
    }

    func testStoreRefusesToReplaceUnreadableRecordsOrReplayStaleSaves() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("incomplete".utf8)
        try original.write(to: url)
        let store = SideloadTrackingStore(location: url)
        do { _ = try await store.load(); XCTFail("Corrupt library treated as empty") } catch {}
        do { try await store.save(.init(), revision: 1); XCTFail("Overwrote corrupt library") } catch {}
        XCTAssertEqual(try Data(contentsOf: url), original)
        let restored = SideloadUpdateLibrary(apps: [app(installed: "1.2", release: nil)])
        try SideloadUpdateStorage.save(.init(), to: url)
        _ = try await store.load()
        try await store.save(restored, revision: 3)
        try await store.save(.init(), revision: 2)
        XCTAssertEqual(try SideloadUpdateStorage.load(from: url), restored)
    }

    func testMergingDirectoryIsNonDestructiveAndLateCheckDoesNotUseOldIndex() throws {
        let old = app(installed: "1.0", build: "7", release: release("v2"))
        var library = SideloadUpdateLibrary(apps: [old])
        let source = TrackedSideloadApp(name: "Name", bundleId: old.bundleId, monitorUpdates: false)
        try library.merge([source, source])
        XCTAssertEqual(library.apps.count, 1)
        XCTAssertEqual(library.apps[0].repo, old.repo)
        XCTAssertEqual(library.apps[0].installedBuild, "7")
        XCTAssertEqual(library.apps[0].installedVersion, "1.0")
        XCTAssertTrue(library.apps[0].monitorUpdates)
        library.apps.insert(TrackedSideloadApp(name: "Another", repo: "owner/other"), at: 0)
        XCTAssertEqual(library.currentIndex(for: old), 1)
        library.apps[1].channel = .beta
        XCTAssertNil(library.currentIndex(for: old))
        library.apps.removeLast()
        XCTAssertNil(library.currentIndex(for: old))
    }

    func testSelectedAssetMustMatchReleaseAndRepository() throws {
        var asset = SideloadReleaseAsset(name: "Demo.ipa",
            downloadURL: "https://github.com/owner/demo/releases/download/v2/Demo.ipa",
            size: 123, digest: "sha256:" + String(repeating: "A", count: 64))
        var offered = release("v2")
        offered.assets = [asset]
        XCTAssertEqual(offered.ipaAsset, asset)
        let version = try asset.version(repo: "owner/demo", tag: "v2")
        XCTAssertEqual(version.sha256, String(repeating: "a", count: 64))
        XCTAssertEqual(version.size, 123)
        XCTAssertThrowsError(try asset.version(repo: "owner/other", tag: "v2"))
        XCTAssertThrowsError(try asset.version(repo: "owner/demo", tag: "v3"))
        asset.digest = "malformed"
        XCTAssertThrowsError(try asset.version(repo: "owner/demo", tag: "v2"))
        asset.digest = nil
        asset.name = "../Demo.ipa"
        XCTAssertThrowsError(try asset.version(repo: "owner/demo", tag: "v2"))
        offered.assets.append(asset)
        XCTAssertNil(offered.ipaAsset, "Multiple builds require explicit selection")
    }

    func testOnlyConfirmedMatchingHandoffClearsTheBadge() throws {
        let asset = SideloadReleaseAsset(name: "Demo.ipa",
            downloadURL: "https://github.com/owner/demo/releases/download/v2/Demo.ipa", size: 26)
        var offer = release("v2")
        offer.assets = [asset]
        let row = app(installed: "1", release: offer)
        var library = SideloadUpdateLibrary(apps: [row])
        var package = SideloadVerifiedPackage(bundleId: "org.other", version: "2.0", build: "7")
        XCTAssertThrowsError(try library.recordHandoff(app: row, tag: offer.tag, asset: asset, package: package))
        XCTAssertTrue(library.pendingInstalls.isEmpty)
        package.bundleId = row.bundleId
        try library.recordHandoff(app: row, tag: offer.tag, asset: asset, package: package)
        XCTAssertEqual(SideloadUpdateEvaluator.badgeCount(library), 1)
        let pending = try XCTUnwrap(library.pendingInstalls.first)
        var stale = library
        stale.apps[0].latestRelease?.tag = "v3"
        XCTAssertThrowsError(try stale.confirm(pending))
        XCTAssertEqual(stale.apps[0].installedVersion, "1")
        try library.confirm(pending)
        XCTAssertEqual(library.apps[0].installedVersion, "2.0")
        XCTAssertEqual(library.apps[0].installedBuild, "7")
        XCTAssertEqual(SideloadUpdateEvaluator.badgeCount(library), 0)
        XCTAssertTrue(library.pendingInstalls.isEmpty)
        XCTAssertThrowsError(try library.confirm(pending))
    }

    func testMetadataRedirectAndRepositoryRules() throws {
        for repo in ["", "/a", "a/", "org/..", "a/b/c", "a//b", "a/b?c", "org/r#x", "a/%2e", "a/../r"] {
            XCTAssertFalse(SideloadReleaseFetcher.validRepository(repo), repo)
        }
        XCTAssertTrue(SideloadReleaseFetcher.validRepository("org/example-ios.v2"))
        let original = try XCTUnwrap(URL(string: "https://api.github.com/repos/org/app/releases"))
        let redirected = try XCTUnwrap(URL(string: "https://github.com/org/app/releases"))
        XCTAssertTrue(SideloadReleaseFetcher.allows(original, from: original, publicRedirect: false))
        XCTAssertFalse(SideloadReleaseFetcher.allows(redirected, from: original, publicRedirect: false))
        XCTAssertFalse(SideloadReleaseFetcher.allows(redirected, from: original, publicRedirect: true))
        let foreign = try XCTUnwrap(URL(string: "https://other.invalid/releases"))
        XCTAssertFalse(SideloadReleaseFetcher.allows(foreign, from: redirected, publicRedirect: true))
    }

    func testBackgroundIdentifiersUseExactInstalledDeclarations() {
        let base = "com.fafa.lilashift.aurora.sideload.refresh"
        let rewritten = "org.example.demo.sideload.refresh"
        XCTAssertEqual(LilaBackgroundTaskID.resolve(base, bundleID: "org.example.demo", permitted: [rewritten]), rewritten)
        XCTAssertEqual(LilaBackgroundTaskID.resolve(base, bundleID: "org.example.demo", permitted: [base, rewritten]), base)
        XCTAssertEqual(LilaBackgroundTaskID.resolve(base, bundleID: "org.example.other", permitted: [rewritten]), base)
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
