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

    func testLegacyAndDeviceSpecificScreenshotsShareSafeGallery() throws {
        let catalog = try parse("""
        {"name":"Demo","apps":[
          {"name":"One","bundleIdentifier":"org.example.one","screenshotURLs":["https://example.org/legacy.png"],
           "screenshots":{"iphone":["https://example.org/phone.png",{"imageURL":"https://example.org/phone.png"},
                          {"imageURL":"https://example.org/wide.png","width":800,"height":400},null,{},34],
                          "ipad":[{"imageURL":"https://example.org/pad.png"}]}},
          {"name":"Two","bundleIdentifier":"org.example.two",
           "screenshots":[null,"file:///tmp/not-an-image","http://example.org/untrusted",
                          {"imageURL":"https://example.org/two.png"},false]},
          {"name":"Three","bundleIdentifier":"org.example.three","screenshots":123,
           "screenshotURLs":["https://example.org/legacy.png"]},
          {"name":"Tablet","bundleIdentifier":"org.example.tablet","screenshots":{"ipad":["https://example.org/pad.png"]}}
        ]}
        """)
        XCTAssertEqual(catalog.apps.count, 4)
        guard catalog.apps.count == 4 else { return }
        XCTAssertEqual(catalog.apps[0].screenshots(tablet: false).map(\.lastPathComponent), ["phone.png", "wide.png"])
        XCTAssertEqual(catalog.apps[0].screenshots(tablet: true).map(\.lastPathComponent), ["pad.png"])
        XCTAssertEqual(catalog.apps[1].screenshots(tablet: true).map(\.lastPathComponent), ["two.png"])
        XCTAssertEqual(catalog.apps[2].screenshots(tablet: false).map(\.lastPathComponent), ["legacy.png"])
        XCTAssertEqual(catalog.apps[3].screenshots(tablet: false).map(\.lastPathComponent), ["pad.png"])
    }

    func testLegacyTextSizeCodaStyleAndBoundedScreenshotCount() throws {
        let screens = (1...80).map { "https://example.org/\($0).png" }
        let data = try JSONSerialization.data(withJSONObject: [
            "name": "Demo",
            "apps": [["name": "Tool", "bundleIdentifier": "com.example.tool", "size": "4244297",
                      "version": "0.4.9", "downloadURL": "https://example.org/demo.ipa", "screenshots": screens]]
        ])
        let item = try XCTUnwrap(AppSourceFormat.parse(data).apps.first)
        XCTAssertEqual(item.installableVersion?.version, "0.4.9")
        XCTAssertEqual(item.installableVersion?.size, 4_244_297)
        XCTAssertEqual(item.screenshots(tablet: false).count, 32)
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

    private actor PackageStub {
        enum Reply: Sendable {
            case file(URL)
            case failure(URLError.Code)
        }
        private var replies: [Reply]
        private(set) var requests: [AppPackageTransfer.Request] = []

        init(_ replies: [Reply]) { self.replies = replies }

        func next(_ request: AppPackageTransfer.Request) throws -> URL {
            requests.append(request)
            guard !replies.isEmpty else { throw URLError(.unknown) }
            switch replies.removeFirst() {
            case .file(let url): return url
            case .failure(let code): throw URLError(code)
            }
        }

        nonisolated var transfer: AppPackageTransfer {
            AppPackageTransfer(backoff: {}, read: { try await self.next($0) })
        }
    }

    private func packageFixture(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func releaseRecord(_ original: URL, digest: String, size: Int = 3, draft: Bool = false) throws -> URL {
        let item: [String: Any] = [
            "id": 42, "state": "uploaded", "size": size, "name": "App.ipa",
            "browser_download_url": original.absoluteString, "digest": "sha256:" + digest
        ]
        return try packageFixture(JSONSerialization.data(withJSONObject: [
            "draft": draft, "tag_name": "v1", "assets": [item]
        ]))
    }

    @MainActor
    func testPackageTimeoutRetriesOriginalWithoutForwardingQuery() async throws {
        let origin = try XCTUnwrap(URL(string: "https://github.com/demo/app/releases/download/v1/App.ipa?variant=a"))
        let version = AppSourceVersion(version: "1", downloadURL: origin)
        let file = try packageFixture(Data("abc".utf8))
        let stub = PackageStub([.failure(.timedOut), .file(file)])
        var retries = 0
        let result = try await stub.transfer.fetch(version) { retries += 1 }
        let reads = await stub.requests
        XCTAssertEqual(result.url, file)
        XCTAssertEqual(retries, 1)
        XCTAssertEqual(reads.map(\.url), [origin, origin])
        XCTAssertTrue(reads.allSatisfy { $0.accept == nil && $0.limit == 1 << 30 })
        XCTAssertEqual(reads.map(\.budget.requestTimeout), [45, 60])
        XCTAssertLessThanOrEqual(try XCTUnwrap(reads.last?.budget.resourceTimeout), 600)
    }

    @MainActor
    func testPackageTimeoutUsesOnlyTheMatchingReleaseAsset() async throws {
        let origin = try XCTUnwrap(URL(string: "https://github.com/demo/app/releases/download/v1/App.ipa"))
        let payload = Data("abc".utf8)
        let sum = BackupEngine.sha256Hex(of: payload)
        let metadata = try releaseRecord(origin, digest: sum)
        let package = try packageFixture(payload)
        let stub = PackageStub([.failure(.timedOut), .file(metadata), .file(package)])
        let result = try await stub.transfer.fetch(AppSourceVersion(version: "1", downloadURL: origin)) {}
        let reads = await stub.requests
        XCTAssertEqual(reads.map(\.url.absoluteString), [
            origin.absoluteString, "https://api.github.com/repos/demo/app/releases/tags/v1",
            "https://api.github.com/repos/demo/app/releases/assets/42"
        ])
        XCTAssertEqual(reads.map(\.accept), [nil, "application/vnd.github+json", "application/octet-stream"])
        XCTAssertEqual(reads.map(\.limit), [1 << 30, 2 << 20, 1 << 30])
        XCTAssertEqual(result.digest, sum)
        XCTAssertFalse(FileManager.default.fileExists(atPath: metadata.path))
        XCTAssertNoThrow(try AppSourceReader.verifyDigest(result.url, expected: result.digest))
        let asset = try XCTUnwrap(reads.last)
        XCTAssertTrue(asset.allows(try XCTUnwrap(URL(string: "https://release-assets.githubusercontent.com/a?part=b"))))
        for text in ["https://example.org/a", "http://release-assets.githubusercontent.com/a",
                     "https://release-assets.githubusercontent.com.example.org/a",
                     "https://release-assets.githubusercontent.com:8080/a"] {
            XCTAssertFalse(asset.allows(try XCTUnwrap(URL(string: text))))
        }
    }

    func testPackageOfficialRouteExcludesAmbiguousAndPrivateLinks() throws {
        let path = "demo/app/releases/download/v1/App.ipa"
        for text in ["http://github.com/" + path, "https://github.com.example.org/" + path,
                     "https://github.com:443/" + path, "https://github.com/" + path + "?ref=x",
                     "https://github.com/" + path + "#x", "https://github.com/demo/app/releases/download/a%2Fb/App.ipa",
                     "https://github.com/demo/app/releases/download/../App.ipa",
                     "https://github.com/demo/app/releases/latest/download/App.ipa",
                     "https://example.org/" + path] {
            XCTAssertNil(AppPackageTransfer.PublicRelease(try XCTUnwrap(URL(string: text))))
        }
    }

    @MainActor
    func testPackageRetryStopsAtSecondFailureAndRetainsLastError() async throws {
        let version = AppSourceVersion(version: "1", downloadURL: URL(string: "https://example.org/app.ipa"))
        let stub = PackageStub([.failure(.networkConnectionLost), .failure(.timedOut)])
        do {
            _ = try await stub.transfer.fetch(version) {}
            XCTFail("a failed transfer may not be imported")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
            XCTAssertTrue(AppSourceIssue.packageMessage(for: error).contains("-1001"))
        }
        let requests = await stub.requests
        XCTAssertEqual(requests.count, 2)
    }

    func testPackageRejectsUnsafeOrNonTransientRetry() throws {
        for code in [URLError.Code.cancelled, .serverCertificateUntrusted, .secureConnectionFailed,
                     .notConnectedToInternet, .badURL, .userAuthenticationRequired] {
            XCTAssertFalse(AppPackageTransfer.canRetry(URLError(code)))
        }
        XCTAssertFalse(AppPackageTransfer.canRetry(BoundedDownloadError.unsafeURL))
        XCTAssertFalse(AppPackageTransfer.canRetry(BoundedDownloadError.tooLarge))
        XCTAssertFalse(AppPackageTransfer.canRetry(AppSourceIssue.badDigest))
        let url = try XCTUnwrap(URL(string: "https://example.org/app.ipa"))
        for code in [401, 403, 404, 408, 410, 429, 502, 503, 504] {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
            XCTAssertEqual(AppPackageTransfer.canRetry(BoundedDownloadError.httpStatus(response)),
                           [408, 502, 503, 504].contains(code))
        }
        let later = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil,
                                                 headerFields: ["Retry-After": "60"]))
        XCTAssertFalse(AppPackageTransfer.canRetry(BoundedDownloadError.httpStatus(later)))
    }

    @MainActor
    func testPackageRecoveryNeverOverridesCatalogDigest() async throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/demo/app/releases/download/v1/App.ipa"))
        let metadata = try releaseRecord(url, digest: String(repeating: "a", count: 64))
        let stub = PackageStub([.failure(.timedOut), .file(metadata)])
        let version = AppSourceVersion(version: "1", downloadURL: url, sha256: String(repeating: "b", count: 64))
        do {
            _ = try await stub.transfer.fetch(version) {}
            XCTFail("conflicting identities must stop recovery")
        } catch AppSourceIssue.badDigest {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: metadata.path))
        let requests = await stub.requests
        XCTAssertEqual(requests.count, 2)
    }

    @MainActor
    func testPackageRecoveredBytesMustMatchReleaseBeforeImport() async throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/demo/app/releases/download/v1/App.ipa"))
        let sum = BackupEngine.sha256Hex(of: Data("abc".utf8))
        for payload in ["ab", "def"] {
            let metadata = try releaseRecord(url, digest: sum)
            let file = try packageFixture(Data(payload.utf8))
            let stub = PackageStub([.failure(.timedOut), .file(metadata), .file(file)])
            let app = AppSourceApp(name: "App", bundleIdentifier: "example.app")
            do {
                _ = try await AppSourceReader().fetchIPA(app: app, version: AppSourceVersion(version: "1", downloadURL: url),
                                                         transfer: stub.transfer)
                XCTFail("truncated or modified IPA must stop before the inspector")
            } catch AppSourceIssue.badDigest {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: metadata.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    @MainActor
    func testPackageRetryCancellationAndDeadlineDoNotStartAnotherRequest() async throws {
        let version = AppSourceVersion(version: "1", downloadURL: URL(string: "https://example.org/app.ipa"))
        let stub = PackageStub([.failure(.timedOut)])
        var cancelled = stub.transfer
        cancelled.backoff = { throw CancellationError() }
        do {
            _ = try await cancelled.fetch(version) {}
            XCTFail("cancelled backoff must finish")
        } catch is CancellationError {}
        let requests = await stub.requests
        XCTAssertEqual(requests.count, 1)

        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var value: TimeInterval = 0
            func read() -> TimeInterval { lock.withLock { value } }
            func advance() { lock.withLock { value += 601 } }
        }
        let clock = Clock()
        let expired = PackageStub([.failure(.timedOut)])
        var transfer = expired.transfer
        transfer.now = { clock.read() }
        transfer.backoff = { clock.advance() }
        do {
            _ = try await transfer.fetch(version) {}
            XCTFail("a retry must not start a new ten-minute budget")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        let expiredRequests = await expired.requests
        XCTAssertEqual(expiredRequests.count, 1)
    }

    /// The mismatch definition is shared by both paths: the
    /// one-tap install throws on it, download-only reports it
    /// and keeps the file. Pin the truth table so neither path
    /// can quietly grow its own idea of "mismatch".
    func testAnnotationMismatchTruthTable() {
        let app = AppSourceApp(name: "Facet", bundleIdentifier: "com.facet.app")
        let version = AppSourceVersion(version: "0.4.9")
        func info(_ bundleID: String, _ version: String?, _ build: String? = nil) -> DVTIPAPackageInfo {
            DVTIPAPackageInfo(bundleID: bundleID, version: version, build: build, isFairPlayEncrypted: false)
        }
        // The Facet incident: source says com.facet.app, the
        // IPA is really com.huami.facet -> mismatch.
        XCTAssertTrue(AppSourceReader.annotationMismatch(
            app: app, version: version, info: info("com.huami.facet", "0.4.9")))
        // Exact agreement -> no mismatch.
        XCTAssertFalse(AppSourceReader.annotationMismatch(
            app: app, version: version, info: info("com.facet.app", "0.4.9")))
        // Version disagreement -> mismatch.
        XCTAssertTrue(AppSourceReader.annotationMismatch(
            app: app, version: version, info: info("com.facet.app", "0.4.8")))
        // A declared build that disagrees -> mismatch.
        let built = AppSourceVersion(version: "0.4.9", buildVersion: "41")
        XCTAssertTrue(AppSourceReader.annotationMismatch(
            app: app, version: built, info: info("com.facet.app", "0.4.9", "40")))
        XCTAssertFalse(AppSourceReader.annotationMismatch(
            app: app, version: built, info: info("com.facet.app", "0.4.9", "41")))
        // Missing version in the IPA -> mismatch.
        XCTAssertTrue(AppSourceReader.annotationMismatch(
            app: app, version: version, info: info("com.facet.app", nil)))
        // ESign (synthetic ID) entries skip only the identity
        // comparison: the IPA's own identity is authoritative
        // there. With a matching version that is no mismatch.
        let esign = AppSourceApp(name: "Facet", bundleIdentifier: "esign.facet", synthetic: true)
        XCTAssertFalse(AppSourceReader.annotationMismatch(
            app: esign, version: version, info: info("com.huami.facet", "0.4.9")))
        // But the version comparison still applies to them:
        // a synthetic entry whose IPA carries another version
        // is a mismatch like any other entry.
        XCTAssertTrue(AppSourceReader.annotationMismatch(
            app: esign, version: version, info: info("com.huami.facet", "0.4.8")))
    }

    func testAnnotationMismatchVerifiedCorrections() {
        // The coda catalog printed wrong annotations for six
        // entries; a full audit (2027-01-02) established each
        // IPA's real identity. Only the exact audited pairs,
        // and only from that catalog, are forgiven.
        let coda = URL(string: AppSourceCenter.codaCatalog)!
        func info(_ bundleID: String, _ version: String?) -> DVTIPAPackageInfo {
            DVTIPAPackageInfo(bundleID: bundleID, version: version, build: nil,
                              isFairPlayEncrypted: false)
        }
        let pairs: [(advertisedID: String, advertisedVersion: String,
                     actualID: String, actualVersion: String)] = [
            ("com.demo.app", "1.0", "com.example.dongmangongheguo", "1.0.0"),
            ("com.facet.app", "0.4.9", "com.huami.facet", "0.4.9"),
            ("com.reloc.app", "1.0.7", "dev.reloc.ios", "1.0.7"),
            ("com.wclab.app", "2.0.5", "com.huami.wclab", "2.0.5"),
            ("com.meow.player", "1.7.0", "com.meow.player.ios", "1.7.0"),
            ("org.ppsspp.ppsspp", "2.0.2", "org.ppsspp.ppsspp", "20000.2.0"),
        ]
        for pair in pairs {
            let app = AppSourceApp(name: "Entry", bundleIdentifier: pair.advertisedID)
            let version = AppSourceVersion(version: pair.advertisedVersion)
            // The audited IPA from the coda catalog: no mismatch.
            XCTAssertFalse(AppSourceReader.annotationMismatch(
                app: app, version: version,
                info: info(pair.actualID, pair.actualVersion), sourceURL: coda),
                pair.advertisedID)
            // The same pair with no source, or from any other
            // source, is still judged by the ordinary rules.
            XCTAssertTrue(AppSourceReader.annotationMismatch(
                app: app, version: version,
                info: info(pair.actualID, pair.actualVersion)),
                pair.advertisedID)
            XCTAssertTrue(AppSourceReader.annotationMismatch(
                app: app, version: version,
                info: info(pair.actualID, pair.actualVersion),
                sourceURL: URL(string: "https://example.com/apps.json")!),
                pair.advertisedID)
            // The same advertised error with a different actual
            // package behind it: still a mismatch.
            XCTAssertTrue(AppSourceReader.annotationMismatch(
                app: app, version: version,
                info: info("com.example.impostor", pair.actualVersion), sourceURL: coda),
                pair.advertisedID)
            // The right bundle at an unaudited version: still a
            // mismatch (covers both version-correction rows).
            XCTAssertTrue(AppSourceReader.annotationMismatch(
                app: app, version: version,
                info: info(pair.actualID, "9.9.9"), sourceURL: coda),
                pair.advertisedID)
        }
        // The key includes the advertised version: a newer
        // Facet listing is not covered by the 0.4.9 row.
        let facet = AppSourceApp(name: "Facet", bundleIdentifier: "com.facet.app")
        XCTAssertTrue(AppSourceReader.annotationMismatch(
            app: facet, version: AppSourceVersion(version: "0.5.0"),
            info: info("com.huami.facet", "0.4.9"), sourceURL: coda))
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

    /// Regression (6.4.10): the bundled 早早睡软件源 catalog
    /// (identifier com.feidudu.source) carries entries whose
    /// bundleIdentifier is an empty string （果多 / GestaltEdit).
    /// A fixture in that file's real shape — legacy
    /// single-version entries, string sizes, extra unknown
    /// fields — must parse as a whole: the two ID-less entries
    /// stay listed under synthetic IDs instead of failing the
    /// entire source.
    func testCodaSourceShapeParsesWithIDLessEntries() throws {
        let catalog = try parse("""
        {"name":"早早睡软件源","subtitle":"demo","message":"demo",
         "sourceicon":"https://example.org/source-icon.jpg",
         "identifier":"com.feidudu.source","headerURL":"",
         "website":"https://example.org","sourceURL":"https://example.org/coda-source.json",
         "apps":[
          {"name":"Coda","subtitle":"Coda 0.1.7","bundleIdentifier":"wow.caicai.i",
           "developerName":"Coda","version":"0.1.7","versionDate":"2026-12-14T06:31:00+08:00",
           "downloadURL":"https://example.org/Coda.ipa","localizedDescription":"music",
           "versionDescription":"music","iconURL":"https://example.org/coda.png",
           "size":"11253583","type":"1","lock":"0","isLanZouCloud":"0","tintColor":"007AFF"},
          {"name":"GestaltEdit","subtitle":"","bundleIdentifier":"",
           "developerName":"","version":"3.0.4","versionDate":"2026-12-31T06:31:00+08:00",
           "downloadURL":"https://example.org/GestaltEdit.ipa","localizedDescription":"presets",
           "versionDescription":"presets","iconURL":"https://example.org/gestalt.png",
           "size":"6031105","type":"1","lock":"0","isLanZouCloud":"0","tintColor":"007AFF"},
          {"name":"果多","subtitle":"","bundleIdentifier":"",
           "developerName":"","version":"2.3","versionDate":"2026-12-31T06:31:00+08:00",
           "downloadURL":"https://example.org/GuoDuo.ipa","localizedDescription":"video",
           "versionDescription":"video","iconURL":"https://example.org/guoduo.jpg",
           "size":"16661124","type":"1","lock":"0","isLanZouCloud":"0","tintColor":"007AFF"}
        ]}
        """)
        XCTAssertEqual(catalog.identifier, "com.feidudu.source")
        XCTAssertEqual(catalog.apps.count, 3)
        XCTAssertEqual(catalog.skippedApps, 0)
        let coda = try XCTUnwrap(catalog.apps.first { $0.name == "Coda" })
        XCTAssertEqual(coda.bundleIdentifier, "wow.caicai.i")
        XCTAssertFalse(coda.hasSyntheticBundleID)
        for name in ["GestaltEdit", "果多"] {
            let app = try XCTUnwrap(catalog.apps.first { $0.name == name })
            XCTAssertTrue(app.hasSyntheticBundleID, name)
            XCTAssertTrue(app.latestVersion?.isInstallable == true, name)
        }
    }

    func testStoreIsRegisteredOnHomeSigningSection() {
        // The store is filed exactly once, in the Tools
        // directory's signing group (the Home signing section was
        // retired by the 2027-01-01 layout ruling).
        // AuroraDesignSystemTests owns the whole-group ordering contract.
        XCTAssertEqual(LilaToolGroup.signing.orderedIDs.filter { $0 == "page.appSourceStore" }.count, 1)
        let feature = LilaFeatureRegistry.feature(id: "page.appSourceStore")
        XCTAssertNotNil(feature)
        XCTAssertEqual(feature?.auroraDestination, .official(.appSourceStore))
        XCTAssertFalse(LilaFeatureRegistry.search("应用源").isEmpty)
        XCTAssertFalse(LilaFeatureRegistry.search("altstore").isEmpty)
    }
}
