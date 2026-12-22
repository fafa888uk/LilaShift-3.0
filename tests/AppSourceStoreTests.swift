// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class AppSourceStoreTests: XCTestCase {
    @MainActor
    func testFirstLaunchAndFailedEnableStayOffAcrossReopen() async throws {
        let name = "source-auto-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = AppSourceCenter(defaults: defaults)
        XCTAssertFalse(center.autoUpdateActive(renewalEnabled: true))
        let enabled = await center.commitAutoUpdate(true) {
            XCTAssertFalse(center.autoUpdateRequested)
            XCTAssertTrue(center.changingAutoUpdate)
            return "not ready"
        }
        XCTAssertFalse(enabled)
        XCTAssertEqual(center.message, "not ready")
        XCTAssertTrue(center.messageFailed)
        XCTAssertFalse(center.changingAutoUpdate)
        XCTAssertFalse(AppSourceCenter(defaults: defaults).autoUpdateRequested)
    }

    @MainActor
    func testSavedIntentPausesWithRenewalAndDisablingDoesNotStartRenewal() async throws {
        let name = "source-auto-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = AppSourceCenter(defaults: defaults)
        let enabled = await center.commitAutoUpdate(true) { nil }
        XCTAssertTrue(enabled)
        let reopened = AppSourceCenter(defaults: defaults)
        XCTAssertTrue(reopened.autoUpdateActive(renewalEnabled: true))
        XCTAssertFalse(reopened.autoUpdateActive(renewalEnabled: false))
        XCTAssertTrue(reopened.autoUpdateRequested)
        let disabled = await reopened.commitAutoUpdate(false) { XCTFail("unexpected renewal"); return nil }
        XCTAssertFalse(disabled)
        XCTAssertFalse(AppSourceCenter(defaults: defaults).autoUpdateActive(renewalEnabled: true))
    }

    private func parse(_ json: String) throws -> AppSourceCatalog {
        try AppSourceFormat.parse(Data(json.utf8))
    }

    func testParsesAltStoreSourceWithVersions() throws {
        let catalog = try parse("""
        {
          "name": "Example Source",
          "identifier": "com.example.source",
          "apps": [{
            "name": "Demo",
            "bundleIdentifier": "com.example.demo",
            "developerName": "Example Dev",
            "localizedDescription": "A demo app",
            "iconURL": "https://example.com/icon.png",
            "screenshotURLs": ["https://example.com/1.png", "http://example.com/2.png"],
            "versions": [
              {"version": "1.0.0", "date": "2026-01-01T00:00:00Z",
               "downloadURL": "https://example.com/demo-1.0.0.ipa", "size": 1024},
              {"version": "1.2.0", "buildVersion": "42",
               "date": "2026-02-01", "downloadURL": "https://example.com/demo-1.2.0.ipa",
               "size": "2048", "localizedDescription": "New things",
               "minOSVersion": "17.0"}
            ]
          }]
        }
        """)
        XCTAssertEqual(catalog.name, "Example Source")
        XCTAssertEqual(catalog.apps.count, 1)
        let app = try XCTUnwrap(catalog.apps.first)
        XCTAssertEqual(app.developerName, "Example Dev")
        // Non-HTTPS screenshots are dropped, HTTPS kept.
        XCTAssertEqual(app.screenshotURLs.map(\.absoluteString),
                       ["https://example.com/1.png"])
        // Newest version first regardless of source order.
        XCTAssertEqual(app.versions.map(\.version), ["1.2.0", "1.0.0"])
        XCTAssertEqual(app.latestVersion?.buildVersion, "42")
        XCTAssertEqual(app.latestVersion?.size, 2048)
        XCTAssertEqual(app.installableVersion?.version, "1.2.0")
        XCTAssertNotNil(app.latestVersion?.date)
    }

    func testParsesLegacySingleVersionForm() throws {
        let catalog = try parse("""
        {"apps": [{"name": "Old", "bundleIdentifier": "com.example.old",
                   "version": "2.0", "versionDate": "2025-06-01T12:00:00+00:00",
                   "versionDescription": "Legacy notes",
                   "downloadURL": "https://example.com/old.ipa", "size": 512.0}]}
        """)
        let app = try XCTUnwrap(catalog.apps.first)
        XCTAssertEqual(app.versions.count, 1)
        XCTAssertEqual(app.latestVersion?.version, "2.0")
        XCTAssertEqual(app.latestVersion?.size, 512)
        XCTAssertEqual(app.latestVersion?.localizedDescription, "Legacy notes")
        XCTAssertTrue(app.latestVersion?.isInstallable == true)
    }

    func testSkipsBrokenAndDuplicateEntries() throws {
        let catalog = try parse("""
        {"apps": [
          {"name": "", "bundleIdentifier": "com.example.empty"},
          {"name": "NoDot", "bundleIdentifier": "nodot"},
          {"name": "Good", "bundleIdentifier": "com.example.good",
           "versions": [{"version": "1.0", "downloadURL": "https://example.com/g.ipa"}]},
          {"name": "Dupe", "bundleIdentifier": "com.example.good",
           "versions": [{"version": "9.9", "downloadURL": "https://example.com/d.ipa"}]},
          {"bundleIdentifier": "com.example.noname"}
        ]}
        """)
        XCTAssertEqual(catalog.apps.map(\.bundleIdentifier), ["com.example.good"])
        XCTAssertEqual(catalog.apps.first?.latestVersion?.version, "1.0")
    }

    func testUnsafeDownloadIsNotInstallable() throws {
        let catalog = try parse("""
        {"apps": [{"name": "Mixed", "bundleIdentifier": "com.example.mixed",
          "versions": [
            {"version": "2.0", "downloadURL": "http://example.com/mixed.ipa"},
            {"version": "1.0", "downloadURL": "https://example.com/mixed.ipa"}
          ]}]}
        """)
        let app = try XCTUnwrap(catalog.apps.first)
        XCTAssertEqual(app.latestVersion?.version, "2.0")
        XCTAssertFalse(app.latestVersion?.isInstallable == true)
        // One-tap install falls back to the newest safe version.
        XCTAssertEqual(app.installableVersion?.version, "1.0")
    }

    func testParsesESignSourceWithoutBundleIDs() throws {
        // Real ESign shape (apt.91ios.fun/appstore, 2.1MB,
        // 4,883 entries): no bundleIdentifier anywhere, URLs
        // as empty strings for locked entries, size as a
        // string, lock as a string. The old decoder threw on
        // the first "" URL and dropped every entry that had
        // no bundle ID, so the source never loaded.
        let catalog = try parse("""
        {"name": "91Sign", "message": "banner", "apps": [
          {"name": "Locked App", "subtitle": "工具", "type": 0,
           "version": "3.2.1", "versionDate": "2026-12-09T02:56:00+00:00",
           "versionDescription": "Notes", "lock": "1",
           "downloadURL": "", "iconURL": "", "size": "504053266"},
          {"name": "Open App", "subtitle": "游戏", "type": 0,
           "version": "1.0", "versionDate": "2026-12-09T02:55:38+00:00",
           "lock": "0", "downloadURL": "https://example.com/open.ipa",
           "iconURL": "https://example.com/open.png", "size": "1024"}
        ]}
        """)
        XCTAssertEqual(catalog.name, "91Sign")
        XCTAssertEqual(catalog.message, "banner")
        XCTAssertEqual(catalog.apps.count, 2)
        let locked = try XCTUnwrap(catalog.apps.first)
        XCTAssertTrue(locked.hasSyntheticBundleID)
        XCTAssertTrue(locked.isLocked)
        // Locked entries browse but expose no download.
        XCTAssertNil(locked.latestVersion?.downloadURL)
        XCTAssertFalse(locked.latestVersion?.isInstallable == true)
        XCTAssertEqual(locked.latestVersion?.size, 504053266)
        XCTAssertNotNil(locked.latestVersion?.date)
        let open = try XCTUnwrap(catalog.apps.last)
        XCTAssertTrue(open.hasSyntheticBundleID)
        XCTAssertFalse(open.isLocked)
        XCTAssertTrue(open.latestVersion?.isInstallable == true)
        // Synthetic IDs are stable across parses of the same data.
        let reparsed = try parse("""
        {"apps": [{"name": "Locked App", "subtitle": "工具",
                   "version": "3.2.1", "lock": "1", "downloadURL": "",
                   "size": "504053266"}]}
        """)
        XCTAssertEqual(reparsed.apps.first?.bundleIdentifier,
                       locked.bundleIdentifier)
    }

    func testValidatedSourceURL() {
        XCTAssertNotNil(AppSourceFormat.validatedSourceURL(
            " https://example.com/apps.json "))
        XCTAssertNotNil(AppSourceFormat.validatedSourceURL(
            "https://example.com/apps.json?token=abc"))
        XCTAssertNil(AppSourceFormat.validatedSourceURL("http://example.com/apps.json"))
        XCTAssertNil(AppSourceFormat.validatedSourceURL("https://user:pw@example.com/a.json"))
        XCTAssertNil(AppSourceFormat.validatedSourceURL("example.com/apps.json"))
        XCTAssertNil(AppSourceFormat.validatedSourceURL(""))
        // The ESign host's catalog lives at /appstore; the bare
        // root is completed instead of failing to parse as a source.
        XCTAssertEqual(
            AppSourceFormat.validatedSourceURL("https://apt.91ios.fun")?
                .absoluteString,
            "https://apt.91ios.fun/appstore")
        XCTAssertEqual(
            AppSourceFormat.validatedSourceURL("https://apt.91ios.fun/appstore")?
                .absoluteString,
            "https://apt.91ios.fun/appstore")
    }

    // MARK: Auto-update planner

    private func link(autoUpdate: Bool = true,
                      lastAttemptAt: Date? = nil,
                      lastError: String? = nil) -> AppSourceInstalledLink {
        AppSourceInstalledLink(
            sourceBundleID: "com.example.demo",
            installedBundleID: "com.example.demo",
            appName: "Demo",
            sourceURL: URL(string: "https://example.com/apps.json")!,
            installedVersion: "1.0.0",
            autoUpdate: autoUpdate,
            lastAttemptAt: lastAttemptAt, lastError: lastError)
    }

    private func version(_ text: String) -> AppSourceVersion {
        AppSourceVersion(
            version: text,
            downloadURL: URL(string: "https://example.com/demo.ipa"))
    }

    func testPlannerNotDueDoesNothing() {
        let now = Date()
        let action = AppSourceUpdatePlanner.action(
            link: link(), expiry: now.addingTimeInterval(5 * 86400),
            autoRenewActive: true, available: version("2.0.0"),
            sourceChecked: true, now: now)
        XCTAssertEqual(action, .none)
    }

    func testPlannerDueUncheckedAsksForSourceCheck() {
        let now = Date()
        let action = AppSourceUpdatePlanner.action(
            link: link(), expiry: now.addingTimeInterval(86400),
            autoRenewActive: true, available: nil,
            sourceChecked: false, now: now)
        XCTAssertEqual(action, .checkSource)
    }

    func testPlannerDueWithNewerVersionUpdates() {
        let now = Date()
        let newer = version("1.1.0")
        let action = AppSourceUpdatePlanner.action(
            link: link(), expiry: now.addingTimeInterval(-3600),
            autoRenewActive: true, available: newer,
            sourceChecked: true, now: now)
        XCTAssertEqual(action, .update(newer))
    }

    func testPlannerDueWithoutNewerRenewsCached() {
        let now = Date()
        for available in [version("1.0.0"), version("0.9.0"), nil] {
            let action = AppSourceUpdatePlanner.action(
                link: link(), expiry: now.addingTimeInterval(3600),
                autoRenewActive: true, available: available,
                sourceChecked: true, now: now)
            XCTAssertEqual(action, .renewCached)
        }
    }

    func testPlannerRespectsSwitchesAndBackoff() {
        let now = Date()
        let due = now.addingTimeInterval(3600)
        XCTAssertEqual(
            AppSourceUpdatePlanner.action(
                link: link(autoUpdate: false), expiry: due,
                autoRenewActive: true, available: version("2.0.0"),
                sourceChecked: true, now: now),
            .none)
        XCTAssertEqual(
            AppSourceUpdatePlanner.action(
                link: link(), expiry: due,
                autoRenewActive: false, available: version("2.0.0"),
                sourceChecked: true, now: now),
            .none)
        // Failed an hour ago: still inside the 4-hour back-off.
        XCTAssertEqual(
            AppSourceUpdatePlanner.action(
                link: link(lastAttemptAt: now.addingTimeInterval(-3600),
                           lastError: "boom"),
                expiry: due, autoRenewActive: true,
                available: version("2.0.0"), sourceChecked: true, now: now),
            .none)
        // Failed 5 hours ago: retry is allowed.
        XCTAssertEqual(
            AppSourceUpdatePlanner.action(
                link: link(lastAttemptAt: now.addingTimeInterval(-5 * 3600),
                           lastError: "boom"),
                expiry: due, autoRenewActive: true,
                available: version("2.0.0"), sourceChecked: true, now: now),
            .update(version("2.0.0")))
    }

    func testStoreIsRegisteredOnHomeSigningSection() {
        let signing = AuroraHomeCore.sections.first { $0.id == "signing" }
        // AuroraDesignSystemTests owns the whole-section ordering contract.
        XCTAssertEqual(signing?.entryIDs.filter { $0 == "page.appSourceStore" }.count, 1)
        let feature = LilaFeatureRegistry.feature(id: "page.appSourceStore")
        XCTAssertNotNil(feature)
        XCTAssertEqual(feature?.auroraDestination, .official(.appSourceStore))
        XCTAssertFalse(LilaFeatureRegistry.search("应用源").isEmpty)
        XCTAssertFalse(LilaFeatureRegistry.search("altstore").isEmpty)
    }
}
