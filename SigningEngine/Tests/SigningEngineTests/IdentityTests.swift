// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import XCTest
@testable import SigningEngine

extension PolicyTests {
    func testInvalidArchivesAndUnsignedProfilesFailClosed() {
        XCTAssertThrowsError(try SigningIdentity(archive: Data([1, 2, 3]), password: ""))
        XCTAssertThrowsError(try SigningProfile(data: Data("<plist><dict/></plist>".utf8)))
    }
    func testTeamFieldsAreValidatedOneByOne() {
        let pem = P256.Signing.PrivateKey().pemRepresentation
        let issuer = UUID().uuidString
        let udid = "01234567-89ABCDEF01234567"
        XCTAssertNil(DeveloperTeam.validationError(
            issuer: issuer, keyID: "ABC123XYZ0", deviceUDID: udid, privateKeyPEM: pem))
        XCTAssertNil(DeveloperTeam.validationError(
            issuer: issuer, keyID: "ABC123XYZ0",
            deviceUDID: String(repeating: "a", count: 40), privateKeyPEM: pem))
        XCTAssertEqual(DeveloperTeam.validationError(
            issuer: "not-a-uuid", keyID: "ABC123XYZ0", deviceUDID: udid,
            privateKeyPEM: pem), .issuer)
        XCTAssertEqual(DeveloperTeam.validationError(
            issuer: issuer, keyID: "abc123xyz0", deviceUDID: udid,
            privateKeyPEM: pem), .keyID)
        XCTAssertEqual(DeveloperTeam.validationError(
            issuer: issuer, keyID: "ABC123XYZ", deviceUDID: udid,
            privateKeyPEM: pem), .keyID)
        XCTAssertEqual(DeveloperTeam.validationError(
            issuer: issuer, keyID: "ABC123XYZ0", deviceUDID: "01234567",
            privateKeyPEM: pem), .deviceUDID)
        XCTAssertEqual(DeveloperTeam.validationError(
            issuer: issuer, keyID: "ABC123XYZ0", deviceUDID: udid,
            privateKeyPEM: "-----BEGIN PRIVATE KEY-----\ninvalid\n-----END PRIVATE KEY-----"),
            .privateKey)
        XCTAssertTrue(DeveloperTeam.isValidDeviceUDID(udid))
        XCTAssertFalse(DeveloperTeam.isValidDeviceUDID(" " + udid))
        XCTAssertTrue(DeveloperTeam.isValidTeamKeyPEM(pem))
        XCTAssertFalse(DeveloperTeam.isValidTeamKeyPEM(""))
    }
}

extension FreeFullVariantTests {
    func testTeamSelectionPolicy() {
        let free = AppleTeam(id: "FREE123456", name: "Free", isFree: true)
        let paid = AppleTeam(id: "PAID123456", name: "Paid", isFree: false)
        // Explicit choice wins.
        XCTAssertEqual(AppleTeamSelection.select(
            teams: [free, paid], preferredTeamID: paid.id,
            installedTeamID: free.id), paid)
        // Installed copy's team next, even when it is paid and
        // a free team also exists.
        XCTAssertEqual(AppleTeamSelection.select(
            teams: [free, paid], preferredTeamID: nil,
            installedTeamID: paid.id), paid)
        // Lone team is used.
        XCTAssertEqual(AppleTeamSelection.select(
            teams: [free], preferredTeamID: nil, installedTeamID: nil), free)
        // Several teams, no match: user must choose; the free
        // team is never preferred just for being free.
        XCTAssertNil(AppleTeamSelection.select(
            teams: [free, paid], preferredTeamID: nil, installedTeamID: nil))
        XCTAssertNil(AppleTeamSelection.select(
            teams: [free, paid], preferredTeamID: "MISSING123",
            installedTeamID: "ALSOMISSIN"))
        XCTAssertNil(AppleTeamSelection.select(
            teams: [], preferredTeamID: nil, installedTeamID: nil))
    }

    func testFreeTeamRequestsOnlyActualComponents() {
        let ids = SigningPolicy.componentIDs(variant: .full).sorted()
        XCTAssertEqual(AppleTeamSelection.requestableBundleIDs(ids, teamIsFree: true),
                       SigningPolicy.componentIDs(variant: .free).sorted())
        XCTAssertEqual(AppleTeamSelection.requestableBundleIDs(ids, teamIsFree: false),
                       ids)
        XCTAssertEqual(AppleTeamSelection.requestableBundleIDs(
            ["com.example.app"], teamIsFree: true), ["com.example.app"])
    }

    func testBareCertificateInfoRejectsGarbage() {
        XCTAssertThrowsError(try SigningCertificateInfo(data: Data([1, 2, 3])))
        XCTAssertThrowsError(try SigningCertificateInfo(data: Data()))
    }
}

#if os(macOS)
final class IdentityArchiveTests: XCTestCase {
    func testPKCS12WithEmptyAndRandomPasswordsAndMissingKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        func generate(_ arguments: [String]) throws {
            let tool = Process()
            tool.currentDirectoryURL = dir
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            tool.arguments = arguments
            try tool.run()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0 else { throw SigningFailure.invalidIdentity }
        }
        try generate(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                      "-subj", "/CN=Ephemeral Test", "-keyout", "key.pem", "-out", "cert.pem"])
        let archive = dir.appendingPathComponent("ephemeral.p12")
        let args = ["pkcs12", "-export", "-in", "cert.pem", "-out", archive.lastPathComponent]
        for secret in ["", UUID().uuidString] {
            try generate(args + ["-inkey", "key.pem", "-passout", "pass:" + secret])
            let data = try Data(contentsOf: archive)
            let identity = try SigningIdentity(archive: data, password: secret)
            XCTAssertGreaterThan(identity.validUntil, Date())
            XCTAssertThrowsError(try SigningIdentity(archive: data, password: UUID().uuidString)) {
                XCTAssertEqual($0 as? IdentityImportError, .password)
            }
        }
        try generate(args + ["-nokeys", "-passout", "pass:"])
        let publicOnly = try Data(contentsOf: archive)
        XCTAssertThrowsError(try SigningIdentity(archive: publicOnly, password: ""))
    }

    func testBareCertificateParsesMatchesIdentityAndCannotSign() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        func generate(_ arguments: [String]) throws {
            let tool = Process()
            tool.currentDirectoryURL = dir
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            tool.arguments = arguments
            try tool.run()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0 else { throw SigningFailure.invalidIdentity }
        }
        func makeCert(_ name: String, subject: String) throws {
            try generate(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                          "-subj", subject, "-keyout", "\(name)-key.pem", "-out", "\(name).pem"])
        }
        try makeCert("one", subject: "/CN=Ephemeral One")
        try makeCert("two", subject: "/CN=Ephemeral Two")
        let archive = dir.appendingPathComponent("one.p12")
        try generate(["pkcs12", "-export", "-in", "one.pem", "-inkey", "one-key.pem",
                      "-out", archive.lastPathComponent, "-passout", "pass:"])
        let identity = try SigningIdentity(archive: Data(contentsOf: archive), password: "")
        let viewed = try SigningCertificateInfo(data: Data(contentsOf: dir.appendingPathComponent("one.pem")))
        XCTAssertTrue(viewed.subject.contains("Ephemeral One"), viewed.subject)
        XCTAssertFalse(viewed.issuer.isEmpty)
        XCTAssertGreaterThan(viewed.validUntil, Date())
        // A bare certificate has no private key: it must
        // never present itself as signing material.
        XCTAssertFalse(viewed.hasPrivateKey)
        XCTAssertFalse(viewed.canSign)
        // Matching is by exact certificate bytes: the viewed
        // certificate matches the identity it belongs to and
        // no other, and fingerprints use the identity format.
        XCTAssertEqual(viewed.fingerprint, identity.fingerprint)
        XCTAssertTrue(viewed.matches(identity))
        let other = try SigningCertificateInfo(data: Data(contentsOf: dir.appendingPathComponent("two.pem")))
        XCTAssertFalse(other.matches(identity))
        XCTAssertNotEqual(other.fingerprint, viewed.fingerprint)
    }
}
#endif
