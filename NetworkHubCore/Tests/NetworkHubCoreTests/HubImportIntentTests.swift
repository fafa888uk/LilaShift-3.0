// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubImportIntentTests: XCTestCase {
    func testSingleLineHTTPSWithoutCredentialsIsAmbiguous() {
        XCTAssertEqual(HubImportClassifier.classify("https://example.test/sub?token=abc"), .ambiguousHTTPS)
        XCTAssertEqual(HubImportClassifier.classify("  HTTPS://example.test:8443/list \n"), .ambiguousHTTPS)
    }

    func testHTTPSNodeWithCredentialsOrNameIsLocalText() {
        XCTAssertEqual(HubImportClassifier.classify("https://user:secret@example.test:8443"), .localText)
        XCTAssertEqual(HubImportClassifier.classify("https://user@example.test:8443"), .localText)
        XCTAssertEqual(HubImportClassifier.classify("https://example.test:8443#MyNode"), .localText)
    }

    func testSubSchemeIsRemoteAndNodeTextIsLocal() {
        XCTAssertEqual(HubImportClassifier.classify("sub://aHR0cHM6Ly9leGFtcGxlLnRlc3Q="), .remoteSubscription)
        XCTAssertEqual(HubImportClassifier.classify("vless://example.test:443"), .localText)
        XCTAssertEqual(HubImportClassifier.classify("proxies:\n  - {name: A}"), .localText)
        XCTAssertEqual(HubImportClassifier.classify("https://example.test/a\nhttps://example.test/b"), .localText)
        XCTAssertEqual(HubImportClassifier.classify(""), .localText)
        XCTAssertEqual(HubImportClassifier.classify("   \n "), .localText)
    }

    /// The four shapes a QR scan (camera or Photos) can deliver, all of
    /// which must route through the one classifier the import view's
    /// accept() uses: a subscription address asks remote-vs-node only
    /// when it is a bare HTTPS line, sub:// and one-click links are
    /// remote, single-node links (including anytls://) and whole
    /// configuration documents are local text.
    func testScannedShapesRouteThroughTheClassifier() throws {
        XCTAssertEqual(HubImportClassifier.classify("https://example.test/sub?token=abc"), .ambiguousHTTPS)
        XCTAssertEqual(HubImportClassifier.classify("sub://aHR0cHM6Ly9leGFtcGxlLnRlc3Q="), .remoteSubscription)
        XCTAssertEqual(HubImportClassifier.classify("clash://install-config?url=https%3A%2F%2Fexample.test%2Fsub"), .remoteSubscription)
        XCTAssertEqual(HubImportClassifier.classify("anytls://fixture-password@example.test:443?sni=tls.example.test#Scanned"), .localText)
        XCTAssertEqual(HubImportClassifier.classify("proxies:\n  - {name: A, type: anytls, server: example.test, port: 443, password: fixture}"), .localText)
        // The scanned anytls link then parses through the normal
        // local pipeline, not a scanner-only path.
        let parsed = try HubSubscriptionParser.parse(Data("anytls://fixture-password@example.test:443?sni=tls.example.test#Scanned".utf8))
        XCTAssertEqual(parsed.nodes.first?.scheme, "anytls")
        XCTAssertEqual(parsed.nodes.first?.name, "Scanned")
    }

    func testHTTPSNodeParsesLocallyButIsNotASubscriptionURL() throws {
        let node = "https://user:secret@example.test:8443#Example"
        let parsed = try HubSubscriptionParser.parse(Data(node.utf8))
        XCTAssertEqual(parsed.nodes.first?.scheme, "https")
        XCTAssertEqual(parsed.nodes.first?.host, "example.test")
        XCTAssertEqual(parsed.nodes.first?.port, 8443)
        XCTAssertThrowsError(try HubSubscriptionParser.subscriptionURL(node)) {
            XCTAssertEqual($0 as? HubError, .invalidURL)
        }
    }

    func testDuplicateLocalImportDetection() throws {
        let text = "https://user:secret@example.test:8443#Example\ntrojan://secret@example.org:443#Other"
        let parsed = try HubSubscriptionParser.parse(Data(text.utf8))
        var library = HubLibrary()
        XCTAssertFalse(library.containsEquivalentLocalImport(parsed.nodes))
        library.subscriptions.append(HubSubscription(name: "First", source: nil, nodes: parsed.nodes))
        // Same nodes in a different order under a different name still match.
        XCTAssertTrue(library.containsEquivalentLocalImport(Array(parsed.nodes.reversed())))
        // A subset is a different collection, and empty imports never match.
        XCTAssertFalse(library.containsEquivalentLocalImport(Array(parsed.nodes.prefix(1))))
        XCTAssertFalse(library.containsEquivalentLocalImport([]))
        // Remote subscriptions de-duplicate on source URL, not node identity.
        var remoteOnly = HubLibrary()
        remoteOnly.subscriptions.append(HubSubscription(
            name: "Remote",
            source: try HubSubscriptionParser.subscriptionURL("https://example.test/sub"),
            nodes: parsed.nodes))
        XCTAssertFalse(remoteOnly.containsEquivalentLocalImport(parsed.nodes))
        // Duplicate identities are a different collection: an
        // import carrying the same node twice is not equivalent
        // to the single-node collection already stored.
        var single = HubLibrary()
        single.subscriptions.append(HubSubscription(
            name: "Single", source: nil, nodes: [parsed.nodes[0]]))
        XCTAssertFalse(single.containsEquivalentLocalImport([parsed.nodes[0], parsed.nodes[0]]))
        XCTAssertTrue(single.containsEquivalentLocalImport([parsed.nodes[0]]))
    }
}
