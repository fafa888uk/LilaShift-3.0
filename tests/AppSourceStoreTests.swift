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

    @MainActor
    func testFirstLaunchSeedsDefaultSources() throws {
        let name = "source-seed-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = AppSourceCenter(defaults: defaults)
        XCTAssertEqual(center.subscriptions.map(\.url.absoluteString),
                       AppSourceCenter.defaultSourceURLs)
        // The seed is persisted, so a reopen sees the same list
        // as a saved list, not as a fresh seed.
        let reopened = AppSourceCenter(defaults: defaults)
        XCTAssertEqual(reopened.subscriptions.map(\.url.absoluteString),
                       AppSourceCenter.defaultSourceURLs)
    }

    @MainActor
    func testCorruptSavedSubscriptionsHealWithBackupAndReseed() throws {
        let name = "source-seed-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // Stored bytes that no longer decode (corrupt or format
        // drift) must not silently open as an empty store: the
        // raw data is backed up, the failure is flagged for the
        // page, and the defaults are reseeded and persisted.
        defaults.set(Data("garbage".utf8), forKey: "aurora.appSource.subscriptions.v1")
        let center = AppSourceCenter(defaults: defaults)
        XCTAssertTrue(center.subscriptionsLoadFailed)
        XCTAssertEqual(center.subscriptions.map(\.url.absoluteString),
                       AppSourceCenter.defaultSourceURLs)
        XCTAssertNil(center.seedingNote)
        XCTAssertEqual(defaults.data(forKey: "aurora.appSource.subscriptions.corruptBackup.v1"),
                       Data("garbage".utf8))
        let reopened = AppSourceCenter(defaults: defaults)
        XCTAssertFalse(reopened.subscriptionsLoadFailed)
        XCTAssertEqual(reopened.subscriptions.map(\.url.absoluteString),
                       AppSourceCenter.defaultSourceURLs)
    }

    @MainActor
    func testDeletedDefaultSourcesAreNotReseeded() throws {
        let name = "source-seed-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = AppSourceCenter(defaults: defaults)
        XCTAssertFalse(center.subscriptions.isEmpty)
        for subscription in center.subscriptions {
            center.removeSource(subscription)
        }
        XCTAssertTrue(center.subscriptions.isEmpty)
        let reopened = AppSourceCenter(defaults: defaults)
        XCTAssertTrue(reopened.subscriptions.isEmpty)
    }

    @MainActor
    func testCodaPresetMigrationPreservesRemovalAndCustomLists() throws {
        let suite = "source-coda-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let raw = "https://raw.githubusercontent.com/sleepynni/feidudu-source/main/coda-source.json"
        let key = "aurora.appSource.subscriptions.v1"
        XCTAssertEqual(AppSourceCenter.defaultSourceURLs.filter { $0 == raw }.count, 1)
        let original = try AppSourceCenter.defaultSourceURLs.filter { $0 != raw }.map {
            AppSourceSubscription(url: try XCTUnwrap(AppSourceFormat.validatedSourceURL($0)))
        }
        let custom = AppSourceSubscription(url: try XCTUnwrap(URL(string: "https://example.org/apps")), name: "Personal")
        let saved = [custom] + original
        defaults.set(try JSONEncoder().encode(saved), forKey: key)
        let center = AppSourceCenter(defaults: defaults)
        XCTAssertEqual(center.subscriptions.map(\.id), saved.map(\.id) + [raw])
        XCTAssertEqual(center.subscriptions.first?.name, "Personal")
        XCTAssertNil(AppSourceCenter.missingCoda(in: center.subscriptions))
        center.removeSource(try XCTUnwrap(center.subscriptions.last))
        let reopened = AppSourceCenter(defaults: defaults)
        XCTAssertEqual(reopened.subscriptions.map(\.id), saved.map(\.id))
        XCTAssertEqual(AppSourceCenter.missingCoda(in: reopened.subscriptions)?.absoluteString, raw)
        for list in [[custom], [], original + [AppSourceSubscription(url: try XCTUnwrap(URL(string: raw)), name: "Mine")]] {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(try JSONEncoder().encode(list), forKey: key)
            let restored = AppSourceCenter(defaults: defaults)
            XCTAssertEqual(restored.subscriptions.map(\.id), list.map(\.id))
            XCTAssertEqual(restored.subscriptions.map(\.name), list.map(\.name))
        }
    }

    func testLegacyCatalogEmptyIDStaysSyntheticAndLockIsRespected() throws {
        let catalog = try parse("""
        {"name":"Test","apps":[
          {"name":"Empty","bundleIdentifier":"","size":"11253583","type":"1","lock":"0","version":"1.0","downloadURL":"https://example.org/a.ipa"},
          {"name":"Blank","bundleIdentifier":"  ","size":"123","type":"1","lock":"1","version":"2.0","downloadURL":"https://example.org/b.ipa"},
          {"name":"Bad","bundleIdentifier":"../bad","lock":"0","version":"3.0","downloadURL":"https://example.org/c.ipa"}
        ]}
        """)
        XCTAssertEqual(catalog.apps.count, 2)
        let empty = try XCTUnwrap(catalog.apps.first { $0.name == "Empty" })
        XCTAssertTrue(empty.hasSyntheticBundleID)
        XCTAssertEqual(empty.latestVersion?.size, 11_253_583)
        XCTAssertTrue(empty.latestVersion?.isInstallable == true)
        let locked = try XCTUnwrap(catalog.apps.first { $0.name == "Blank" })
        XCTAssertTrue(locked.hasSyntheticBundleID && locked.isLocked)
        XCTAssertNil(locked.latestVersion?.downloadURL)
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

    func testReviewedSourcesPreservePrivateQueryAndRejectUnsafeWrappers() throws {
        let existing = try XCTUnwrap(URL(string: AppSourceFormat.officialCatalog))
        let result = AppSourceFormat.preview("""
        https://apps.altstore.io/
        altstore://source?url=https%3A%2F%2Fexample.org%2Fapps.json%3Fa%3D2%26b%3D3
        https://EXAMPLE.ORG:443/apps.json?a=2&b=3
        sidestore://source?url=http%3A%2F%2Fexample.org
        https://user:pass@example.org
        sidestore://other?url=https://example.org
        """, existing: [existing])
        XCTAssertEqual(result.accepted.map(\.absoluteString), ["https://example.org/apps.json?a=2&b=3"])
        XCTAssertEqual(result.duplicates, 2)
        XCTAssertEqual(result.invalid, 3)
        XCTAssertTrue(AppSourceFormat.preview(String(repeating: "https://example.org\n", count: 21), existing: []).tooMany)
        let sub = AppSourceSubscription(url: try XCTUnwrap(result.accepted.first))
        XCTAssertEqual(sub.displayName, "example.org")
        XCTAssertFalse(sub.rowID.contains("a=2"))
    }

    func testCatalogRetryOnlyForTransientTransportAndOriginalLandingPage() throws {
        let legacy = try XCTUnwrap(URL(string: "https://apps.altstore.io/"))
        let custom = try XCTUnwrap(URL(string: "https://apps.altstore.io/?a=2"))
        XCTAssertEqual(AppSourceReader.retryURL(legacy, after: URLError(.timedOut))?.absoluteString, AppSourceFormat.officialCatalog)
        XCTAssertEqual(AppSourceReader.retryURL(custom, after: URLError(.timedOut)), custom)
        XCTAssertEqual(AppSourceReader.retryURL(custom, after: AppSourceIssue.httpStatus(503)), custom)
        for error: Error in [URLError(.cancelled), URLError(.notConnectedToInternet),
                             URLError(.serverCertificateUntrusted), AppSourceIssue.httpStatus(403),
                             AppSourceIssue.httpStatus(429), CancellationError()] {
            XCTAssertNil(AppSourceReader.retryURL(legacy, after: error))
        }
        XCTAssertNil(AppSourceReader.retryURL(custom, after: AppSourceIssue.httpStatus(404)))
        XCTAssertNotEqual(AppSourceIssue.packageMessage(for: URLError(.timedOut)),
                          AppSourceIssue.message(for: URLError(.timedOut)))
    }

    func testCatalogIsolatesBadEntriesAndDoesNotTrustAnIdentifierPrefix() throws {
        let catalog = try parse("""
        {"apps":[12,{"name":"OK","bundleIdentifier":"esign.real","versions":[true,
        {"version":"1.0","size":1e33,"buildVersion":42,"downloadURL":"https://example.org/a.ipa"}]},
        {"name":"Locked","lock":"unknown","version":"1.2","downloadURL":"https://example.org/b.ipa"}]}
        """)
        XCTAssertEqual(catalog.skippedApps, 1)
        XCTAssertEqual(catalog.apps.count, 2)
        let first = try XCTUnwrap(catalog.apps.first)
        XCTAssertFalse(first.hasSyntheticBundleID)
        XCTAssertEqual(first.installableVersion?.buildVersion, "42")
        XCTAssertEqual(first.installableVersion?.size, 0)
        XCTAssertNil(catalog.apps.last?.installableVersion)
        XCTAssertThrowsError(try parse(#"{"apps":[{"name":false}]}"#))
    }

    func testCatalogPagingFindsTheTailWithoutA200ItemCutoff() throws {
        let apps = (0..<301).map { AppSourceApp(name: "Tool \($0)", bundleIdentifier: "example.app\($0)") }
        XCTAssertEqual(try AppSourceFilterCache.search(apps, query: "tool 300"), [300])
        XCTAssertEqual(AppSourceFilterCache.page(25, count: apps.count), 300..<301)
        XCTAssertEqual(AppSourceFilterCache.page(3, count: 0), 0..<0)
        XCTAssertEqual(AppSourceFilterCache.page(Int.max, count: 12), 0..<12)
    }

    func testCatalogDigestIsCheckedBeforeImport() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data("abc".utf8)
        try bytes.write(to: url)
        let hash = BackupEngine.sha256Hex(of: bytes)
        XCTAssertNoThrow(try AppSourceReader.verifyDigest(url, expected: hash.uppercased()))
        XCTAssertThrowsError(try AppSourceReader.verifyDigest(url, expected: String(repeating: "0", count: 64)))
        XCTAssertFalse(AppSourceVersion(version: "1", downloadURL: URL(string: "https://example.org/a.ipa"),
                                        sha256: "not-a-digest").isInstallable)
    }

    func testValidatedSourceURL() {
        XCTAssertNotNil(AppSourceFormat.validatedSourceURL(
            " https://example.com/apps.json "))
        XCTAssertNotNil(AppSourceFormat.validatedSourceURL(
            "https://example.com/apps.json?token=abc"))
        XCTAssertNil(AppSourceFormat.validatedSourceURL("http://example.com/apps.json"))
        XCTAssertNil(AppSourceFormat.validatedSourceURL("https://user:pw@example.com/a.json"))
        XCTAssertEqual(
            AppSourceFormat.validatedSourceURL("example.com/apps.json")?.absoluteString,
            "https://example.com/apps.json")
        // 91ios ESign source: bare host auto-completes to /appstore.
        XCTAssertEqual(
            AppSourceFormat.validatedSourceURL("apt.91ios.fun")?.absoluteString,
            "https://apt.91ios.fun/appstore")
        XCTAssertEqual(
            AppSourceFormat.validatedSourceURL("https://apt.91ios.fun")?.absoluteString,
            "https://apt.91ios.fun/appstore")
        XCTAssertEqual(
            AppSourceFormat.validatedSourceURL("https://apt.91ios.fun/appstore")?.absoluteString,
            "https://apt.91ios.fun/appstore")
        XCTAssertNil(AppSourceFormat.validatedSourceURL(""))
    }

    func testParsesESignSourceWithLockedEntries() throws {
        // Shape of https://apt.91ios.fun/appstore: no
        // bundleIdentifier, lock/downloadURL/size as strings,
        // empty-string URLs, sourceicon/message at top level.
        let catalog = try parse("""
        {"name":"91Sign官方源","message":"公告","identifier":"x",
         "sourceURL":"https://apt.91ios.fun/appstore",
         "sourceicon":"https://apt.91ios.fun/icon.png",
         "apps":[
          {"name":"微信","subtitle":"多开","type":"1","version":"8.0.81",
           "versionDate":"2026-12-09T02:56:00+00:00",
           "versionDescription":"notes","lock":"1","downloadURL":"",
           "isLanZouCloud":"0","iconURL":"https://example.com/wx.png",
           "tintColor":"","size":"504053266"},
          {"name":"微信","subtitle":"官替","type":"1","version":"8.0.81",
           "versionDate":"2026-12-09T02:55:38+00:00",
           "versionDescription":"notes2","lock":"0",
           "downloadURL":"https://example.com/wx.ipa",
           "iconURL":"","tintColor":"","size":"503577729"}
         ]}
        """)
        XCTAssertEqual(catalog.name, "91Sign官方源")
        XCTAssertEqual(catalog.message, "公告")
        XCTAssertEqual(catalog.iconURL?.absoluteString, "https://apt.91ios.fun/icon.png")
        XCTAssertEqual(catalog.apps.count, 2)
        let locked = try XCTUnwrap(catalog.apps.first)
        XCTAssertTrue(locked.isLocked)
        XCTAssertTrue(locked.hasSyntheticBundleID)
        XCTAssertEqual(locked.subtitle, "多开")
        XCTAssertNil(locked.installableVersion)
        XCTAssertEqual(locked.latestVersion?.size, 504053266)
        let open = try XCTUnwrap(catalog.apps.last)
        XCTAssertFalse(open.isLocked)
        XCTAssertEqual(open.installableVersion?.downloadURL?.absoluteString,
                       "https://example.com/wx.ipa")
        XCTAssertNotEqual(locked.bundleIdentifier, open.bundleIdentifier)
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
