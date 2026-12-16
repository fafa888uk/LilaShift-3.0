// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import XCTest
@testable import SigningEngine

final class PolicyTests: XCTestCase {
    private let team = "TEAM123456"
    private let bundle = SigningPolicy.aurora
    private let group = "com.apple.security.application-groups"
    private let network = "com.apple.developer.networking.networkextension"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func allowed(_ id: String) -> [String: Any] {
        ["application-identifier": team + "." + id, "com.apple.developer.team-identifier": team,
         group: ["group." + bundle, "group.other"], network: ["packet-tunnel-provider", "dns-proxy"],
         "keychain-access-groups": [team + ".*"], "unused": true]
    }

    func testInvalidArchivesAndUnsignedProfilesFailClosed() {
        XCTAssertThrowsError(try SigningIdentity(archive: Data([1, 2, 3]), password: ""))
        XCTAssertThrowsError(try SigningProfile(data: Data("<plist><dict/></plist>".utf8)))
    }
    func testOnlyExactBundleIdentifiers() {
        XCTAssertTrue(SigningPolicy.validID("app.test-X.42"))
        for id in ["", "../foo", "a/b", "a..b", ".a", "xyz.", "a*", "x\0y", "x\\y"] {
            XCTAssertFalse(SigningPolicy.validID(id))
        }
        XCTAssertNoThrow(try SigningPolicy.entitlements(allowed: allowed("*"), team: team, id: bundle))
        XCTAssertTrue(SigningPolicy.matches(pattern: "com.fafa.*", id: bundle))
        XCTAssertFalse(SigningPolicy.matches(pattern: "com.other.*", id: bundle))
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: allowed("com.other.app"), team: team, id: bundle))
    }
    func testGroupAndTunnelAreRequiredForAurora() throws {
        for id in SigningPolicy.requiredIDs {
            var source = allowed(id)
            let rights = try SigningPolicy.entitlements(allowed: source, team: team, id: id)
            XCTAssertEqual(rights[group] as? [String], ["group." + bundle])
            XCTAssertEqual(rights["keychain-access-groups"] as? [String], [team + "." + id])
            XCTAssertNil(rights["unused"])
            XCTAssertEqual(rights[network] as? [String], id.hasSuffix(".ShareExtension") ? nil : ["packet-tunnel-provider"])
            source[group] = ["group.other"]
            XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: source, team: team, id: id))
        }
        var values = allowed(bundle)
        values[network] = ["dns-proxy"]
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: values, team: team, id: bundle))
    }
    func testNoUnrequestedRightsOnOtherApps() throws {
        let rights = try SigningPolicy.entitlements(allowed: allowed("example.app"), team: team, id: "example.app")
        XCTAssertNil(rights[group])
        XCTAssertNil(rights[network])
    }
    func testReinstallingSameProfileIsNotRenewal() {
        let expiry = now.addingTimeInterval(60)
        XCTAssertThrowsError(try SigningPolicy.checkRenewal(current: expiry, proposed: expiry, now: now))
        XCTAssertThrowsError(try SigningPolicy.checkRenewal(current: expiry, proposed: now, now: now))
        XCTAssertNoThrow(try SigningPolicy.checkRenewal(current: expiry, proposed: expiry.addingTimeInterval(60), now: now))
    }
    func testReminderNeverStartsAfterExpiration() {
        XCTAssertNil(SigningPolicy.futureReminder(expiry: now, now: now))
        XCTAssertEqual(SigningPolicy.futureReminder(expiry: now.addingTimeInterval(2), now: now), now.addingTimeInterval(1))
        XCTAssertEqual(SigningPolicy.futureReminder(expiry: now.addingTimeInterval(5 * 86400), now: now), now.addingTimeInterval(2 * 86400))
    }
    func testExpiredCertificateIsRefusedAtSaveTime() {
        XCTAssertThrowsError(try SigningPolicy.checkIdentityNotExpired(
            validUntil: now.addingTimeInterval(-1), now: now)) {
            XCTAssertEqual($0 as? SigningFailure, .expired)
        }
        XCTAssertThrowsError(try SigningPolicy.checkIdentityNotExpired(validUntil: now, now: now))
        XCTAssertNoThrow(try SigningPolicy.checkIdentityNotExpired(
            validUntil: now.addingTimeInterval(60), now: now))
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
    func testProfileImportGateTeamAndDevice() {
        let udid = "01234567-89ABCDEF01234567"
        let mine = SigningPolicy.ProfileScope(
            team: team, devices: ["0123456789abcdef01234567"], provisionsAllDevices: false)
        let otherDevice = SigningPolicy.ProfileScope(
            team: team, devices: ["ffffffff-ffffffffffffffff"], provisionsAllDevices: false)
        let otherTeam = SigningPolicy.ProfileScope(
            team: "OTHERTEAM1", devices: [udid], provisionsAllDevices: false)
        let allDevices = SigningPolicy.ProfileScope(
            team: team, devices: [], provisionsAllDevices: true)
        XCTAssertEqual(SigningPolicy.checkProfiles([], deviceUDID: nil), .ok)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine, mine], deviceUDID: udid), .ok)
        // Dashed/bare and case differences still match.
        XCTAssertTrue(SigningPolicy.coversDevice(mine, deviceUDID: udid))
        XCTAssertEqual(SigningPolicy.checkProfiles([mine, otherTeam], deviceUDID: udid),
                       .teamMismatch)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine, otherDevice], deviceUDID: udid),
                       .deviceMismatch)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine], deviceUDID: nil), .deviceUnknown)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine], deviceUDID: "not-a-udid"),
                       .deviceUnknown)
        // All-device profiles need no UDID.
        XCTAssertEqual(SigningPolicy.checkProfiles([allDevices], deviceUDID: nil), .ok)
        XCTAssertEqual(SigningPolicy.checkProfiles([allDevices, mine], deviceUDID: udid), .ok)
    }
    func testReceiptRequiresEveryExtensionAndExactBuild() {
        let expected = SignedReceipt(identifiers: ["app": "hash", "share": "new"], expiry: now, team: team, version: "5.7.0", build: "57000001")
        let stale = SignedReceipt(identifiers: ["app": "hash"], expiry: now, team: team, version: "5.7.0", build: "57000001")
        XCTAssertFalse(expected.validates(stale, previous: now.addingTimeInterval(-1)))
        XCTAssertFalse(expected.validates(expected, previous: now))
        XCTAssertTrue(expected.validates(expected, previous: now.addingTimeInterval(-1)))
    }
}
