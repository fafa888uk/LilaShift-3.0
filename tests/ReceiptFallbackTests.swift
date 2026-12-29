// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import XCTest

/// C1: reading the expiry of a certificate-identifier
/// full-signed package failed closed because its single
/// profile is embedded in the main app only — the extensions
/// carry no `embedded.mobileprovision`, and the profile's
/// identifier (the main identifier) did not match the
/// extension identifiers under sign-time rules. These tests
/// pin the receipt-time resolution: components without a
/// profile of their own fall back to the main app's profile,
/// sub-components of the profile identifier are covered by
/// it, and nothing about the fallback weakens verification.
final class ReceiptFallbackTests: XCTestCase {
    /// Certificate-style single identifier and the component
    /// identifiers beneath it, as a full-sign rename produces.
    private let mainID = "app.test9051.single2468"
    private var shareID: String { mainID + ".ShareExtension" }
    private var tunnelID: String { mainID + ".PacketTunnel" }

    private var tempRoots: [URL] = []

    override func tearDown() {
        for root in tempRoots { try? FileManager.default.removeItem(at: root) }
        tempRoots = []
        super.tearDown()
    }

    // MARK: - Receipt matching rules

    func testReceiptMatchesAcceptsExactWildcardAndSubComponents() {
        XCTAssertTrue(SigningPolicy.receiptMatches(pattern: mainID, id: mainID))
        XCTAssertTrue(SigningPolicy.receiptMatches(pattern: "*", id: shareID))
        XCTAssertTrue(SigningPolicy.receiptMatches(pattern: "app.test9051.*", id: tunnelID))
        // The full-sign shape: extensions are sub-components
        // of the single profile's identifier.
        XCTAssertTrue(SigningPolicy.receiptMatches(pattern: mainID, id: shareID))
        XCTAssertTrue(SigningPolicy.receiptMatches(pattern: mainID, id: tunnelID))
    }

    func testReceiptMatchesRejectsSiblingPrefixesParentsAndUnrelated() {
        // A sibling sharing a string prefix is not a
        // sub-component: the boundary is a dot.
        XCTAssertFalse(SigningPolicy.receiptMatches(pattern: mainID, id: mainID + "x.ShareExtension"))
        XCTAssertFalse(SigningPolicy.receiptMatches(pattern: mainID, id: "app.test9051.other9999"))
        // Coverage runs downward only: a profile bound to an
        // extension does not cover the main app.
        XCTAssertFalse(SigningPolicy.receiptMatches(pattern: shareID, id: mainID))
        XCTAssertFalse(SigningPolicy.receiptMatches(pattern: "com.example.app", id: tunnelID))
    }

    func testSignTimeMatchingStaysExactOrWildcard() {
        // The relaxation is receipt-only. Signing must still
        // refuse to derive extension profiles from an explicit
        // main-app profile.
        XCTAssertFalse(SigningPolicy.matches(pattern: mainID, id: shareID))
        XCTAssertFalse(SigningPolicy.matches(pattern: mainID, id: tunnelID))
        XCTAssertTrue(SigningPolicy.matches(pattern: mainID, id: mainID))
    }

    // MARK: - Resolution (which profile covers which component)

    func testSingleProfileResolutionCoversExtensionsWithMainProfile() throws {
        let components: [(componentID: String, embedded: String?)] = [
            (mainID, mainID), (shareID, nil), (tunnelID, nil),
        ]
        let resolved = try components.map {
            try SigningPolicy.receiptProfileIdentifier(
                mainIdentifier: mainID, componentID: $0.componentID,
                embeddedIdentifier: $0.embedded)
        }
        XCTAssertEqual(resolved, [mainID, mainID, mainID])
        // Receipt expiry is the minimum over the covering
        // profiles; with every component resolved to the main
        // profile, the extensions read the main profile's
        // expiry verbatim — readable, and identical to the
        // main app's.
        let mainExpiry = Date(timeIntervalSince1970: 1_795_104_000)
        let expirations = [mainID: mainExpiry]
        XCTAssertEqual(resolved.map { expirations[$0]! }.min(), mainExpiry)
    }

    func testThreeProfileResolutionKeepsPerComponentProfiles() throws {
        // Direct-install shape: every component embeds its own
        // profile bound to its own identifier. Resolution is
        // unchanged from before the fallback existed.
        let components: [(componentID: String, embedded: String?)] = [
            (mainID, mainID), (shareID, shareID), (tunnelID, tunnelID),
        ]
        let resolved = try components.map {
            try SigningPolicy.receiptProfileIdentifier(
                mainIdentifier: mainID, componentID: $0.componentID,
                embeddedIdentifier: $0.embedded)
        }
        XCTAssertEqual(resolved, [mainID, shareID, tunnelID])
        let expirations = [mainID: Date(timeIntervalSince1970: 1_800_000_000),
                            shareID: Date(timeIntervalSince1970: 1_790_000_000),
                            tunnelID: Date(timeIntervalSince1970: 1_795_104_000)]
        XCTAssertEqual(resolved.map { expirations[$0]! }.min(),
                       Date(timeIntervalSince1970: 1_790_000_000))
    }

    func testResolutionRejectsUncoveredComponents() {
        // An extension embedding a profile bound elsewhere is
        // still a mismatch, fallback or not.
        XCTAssertThrowsError(try SigningPolicy.receiptProfileIdentifier(
            mainIdentifier: mainID, componentID: shareID,
            embeddedIdentifier: "com.example.other")) { error in
            XCTAssertEqual(error as? SigningFailure, .profileMismatch)
        }
        // No own profile and a main profile bound elsewhere:
        // the fallback must not invent coverage.
        XCTAssertThrowsError(try SigningPolicy.receiptProfileIdentifier(
            mainIdentifier: "com.example.other", componentID: shareID,
            embeddedIdentifier: nil)) { error in
            XCTAssertEqual(error as? SigningFailure, .profileMismatch)
        }
        // A sibling-prefix identifier does not cover either.
        XCTAssertThrowsError(try SigningPolicy.receiptProfileIdentifier(
            mainIdentifier: mainID + "x", componentID: shareID,
            embeddedIdentifier: nil)) { error in
            XCTAssertEqual(error as? SigningFailure, .profileMismatch)
        }
    }

    // MARK: - Bundle fixtures (fail-closed paths)

    /// An unsigned plist payload: shaped like a profile, but
    /// CMS verification must reject it, exactly as the existing
    /// profile tests rely on.
    private var unverifiedProfile: Data { Data("<plist><dict/></plist>".utf8) }

    private func makeComponent(root: URL, id: String, executable: String,
                               profile: Data?) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": id,
            "CFBundleExecutable": executable,
            "CFBundleShortVersionString": "6.3.0",
            "CFBundleVersion": "60000036",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Info.plist"))
        try Data().write(to: root.appendingPathComponent(executable))
        if let profile {
            try profile.write(to: root.appendingPathComponent("embedded.mobileprovision"))
        }
    }

    private func makeBundle(mainProfile: Data?, shareProfile: Data?,
                            tunnelProfile: Data?) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReceiptFallback-\(UUID().uuidString)", isDirectory: true)
        tempRoots.append(root)
        let app = root.appendingPathComponent("Fixture.app")
        try makeComponent(root: app, id: mainID, executable: "Fixture", profile: mainProfile)
        let plugIns = app.appendingPathComponent("PlugIns")
        try makeComponent(root: plugIns.appendingPathComponent("ShareExtension.appex"),
                          id: shareID, executable: "ShareExtension", profile: shareProfile)
        try makeComponent(root: plugIns.appendingPathComponent("PacketTunnel.appex"),
                          id: tunnelID, executable: "PacketTunnel", profile: tunnelProfile)
        return app
    }

    func testReceiptRejectsUnverifiedMainProfileInSingleProfileShape() throws {
        // The full-sign shape (profile in the main app only,
        // extensions carry none) with a main profile that
        // fails CMS verification: the fallback reads that same
        // profile, so the read still fails closed instead of
        // trusting an unverified payload.
        let app = try makeBundle(mainProfile: unverifiedProfile,
                                 shareProfile: nil, tunnelProfile: nil)
        XCTAssertThrowsError(try BundleSigner.receipt(in: app)) { error in
            XCTAssertEqual(error as? SigningFailure, .untrustedProfile)
        }
        XCTAssertThrowsError(try BundleSigner.embeddedProfiles(in: app)) { error in
            XCTAssertEqual(error as? SigningFailure, .untrustedProfile)
        }
    }

    func testReceiptFailsClosedWithoutAnyVerifiedProfile() throws {
        // Three-profile shape, every embedded profile
        // unverified: still rejected.
        let allUnverified = try makeBundle(mainProfile: unverifiedProfile,
                                           shareProfile: unverifiedProfile,
                                           tunnelProfile: unverifiedProfile)
        XCTAssertThrowsError(try BundleSigner.receipt(in: allUnverified)) { error in
            XCTAssertEqual(error as? SigningFailure, .untrustedProfile)
        }
        // No profiles anywhere: the main profile anchors the
        // read, so its absence fails the read as before.
        let none = try makeBundle(mainProfile: nil, shareProfile: nil, tunnelProfile: nil)
        XCTAssertThrowsError(try BundleSigner.receipt(in: none))
    }
}
