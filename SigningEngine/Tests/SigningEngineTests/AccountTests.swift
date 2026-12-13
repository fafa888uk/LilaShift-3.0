// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import XCTest
@testable import SigningEngine

final class AccountTests: XCTestCase {
    func testShortLivedTokenIsSignedByTheChosenTeamKey() throws {
        let key = P256.Signing.PrivateKey()
        let account = try DeveloperTeam(issuer: UUID().uuidString, keyID: "ABCDEF1234",
                                        deviceUDID: "00000000-0000000000000001", privateKeyPEM: key.pemRepresentation)
        let parts = try account.token(at: Date(timeIntervalSince1970: 1800000000)).components(separatedBy: ".")
        XCTAssertEqual(parts.count, 3)
        func decode(_ raw: String) throws -> Data {
            let base = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return try XCTUnwrap(Data(base64Encoded: base + String(repeating: "=", count: (4 - base.count % 4) % 4)))
        }
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: decode(parts[1])) as? [String: Any])
        XCTAssertEqual(payload["iss"] as? String, account.issuer)
        XCTAssertEqual(payload["aud"] as? String, "appstoreconnect-v1")
        XCTAssertEqual(payload["exp"] as? Int, 1800000300)
        XCTAssertNil(payload["deviceUDID"])
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decode(parts[2]))
        XCTAssertTrue(key.publicKey.isValidSignature(signature, for: Data(parts.prefix(2).joined(separator: ".").utf8)))
    }
    func testMalformedAccountIsRejectedLocally() {
        XCTAssertThrowsError(try DeveloperTeam(issuer: "bad", keyID: "bad", deviceUDID: "", privateKeyPEM: ""))
    }
}
