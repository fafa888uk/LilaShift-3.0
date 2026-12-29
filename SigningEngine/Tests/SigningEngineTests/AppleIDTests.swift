// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import SigningEngine

/// Vectors below were computed independently (Python hashlib / openssl),
/// not captured from this implementation, so a protocol mistake cannot
/// silently agree with itself.
final class AppleIDTests: XCTestCase {
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    func testSRPPrivateKeyDerivation() {
        // x = H(salt || H(":" || P)), P the PBKDF2 output. The
        // inner hash is the whole point: without it every proof
        // is wrong and Apple answers -22406 for the correct
        // password (57000009). Vectors computed with Python
        // hashlib from the protocol formula, not from this code.
        let salt = Data(hex: "00112233445566778899aabbccddeeff")
        let x = SRP.privateKey(password: "correct horse battery staple", salt: salt, iterations: 1000)
        XCTAssertEqual(hex(x), "7ec9ff6141dad08fb0f6df75ea6977769056cd6431e20d6811fe0a8bddd0e847")
        let xFo = SRP.privateKey(password: "correct horse battery staple", salt: salt,
                                 iterations: 1000, protocolName: "s2k_fo")
        XCTAssertEqual(hex(xFo), "b07058c4fc1fe4b6dcb55afc834d38795318021121ea29cc31f369371e422da0")
    }

    func testSRPProofVector() throws {
        let salt = Data(hex: "00112233445566778899aabbccddeeff")
        let x = SRP.privateKey(password: "correct horse battery staple", salt: salt, iterations: 1000)
        let a = Data((1...32).map { UInt8($0) })
        let publicA = Data(hex: "6563a6d33681c72349224f8a6ec5644b867a54975e86a9ff8ff63658acfa7371ba6485153a64183208427d70f58ff37bae5ac9c45e50312ca4c039470b79731b2d28054b9e5add94ce2c306a8eac4b50341682bc1ff2fd5056eb80e9175cd1e5564263635d9a2edacfd7ed6e5eec96c3de8bf67a3a31ea45b2e247c6fa88b46171faa839c56afe6c7a954c64fec3a4a95cc50fba229bc816e8f835ec6ee047bfd516eee4ac1e8fd5cd842bba86014b3b52b07f0373c8ddfa37eae90b2890d007aceec37632bbc884c45f7b7c220c2e772fc10fc8694854528476db078394d5b67a7d70e794b49525d64dc0ec7a08c0c18e9e91cbb2c893bb84e29ee07655610f")
        let publicB = Data(hex: "913d30447dc13784f1fff97da3a1a101199137fed1543074a4c0979bc0941314b25100dacfdc1606870a1169b2ed5bc299d0c06df427515e3c49f55c2e7681c97c7f0a6edb3f977d2b75333daf555927595d761a379899cfe3e65cafa6547e05799849da956979146fe60dbbb52cf98beb8087753cff99db8403f7a784e888ad179cb00135909772b6530886767b2c7575e5ab0d44e7b397fae0e694834fda95d51a6f9d5300afc13375db6abde41c83f152cbe44d0eb18f93e157a5694e4bb784da2b73d8f70f2553cf0cd9a1ec005b4940d4c6f8d6720c530fc1daecdaa2520ab02f579e838079f393eb913015f1b11f2d162883e7a6526203f37f4af3a9b7")
        let proof = try SRP.proof(username: "user@example.com", salt: salt, privateKey: x,
                                  serverPublic: publicB, privateEphemeral: a, publicEphemeral: publicA)
        XCTAssertEqual(hex(proof.sessionKey),
                       "b0ad82f974abc1faa74bf84c9a32ee02e5b6a74f71cbf46b520b18cd0ce9dd01")
        XCTAssertEqual(hex(proof.clientProof),
                       "a88fd34c9c661145067d22bc5e6cf8e34b659649cc726749ef002f27caaba7ee")
        XCTAssertEqual(hex(proof.expectedServerProof),
                       "72fa96a070a2c97e01786040f95cdbf5836b14f659c532e2b4dbfb9f55f3a9c1")
    }

    func testAnisetteIdentityDerivation() {
        var state = AnisetteState(server: "https://example.invalid")
        state.identifier = Data((0..<16).map { UInt8($0) })
        XCTAssertEqual(state.deviceID, "00010203-0405-0607-0809-0A0B0C0D0E0F")
        XCTAssertEqual(state.localUserID,
                       "BE45CB2605BF36BEBDE684841A28F0FD43C69850A3DCE5FEDBA69928EE3A8991")
    }

    func testAppTokenChecksumVector() {
        let key = Data((0..<32).map { UInt8($0) })
        let checksum = GrandSlam.appTokenChecksum(sessionKey: key, adsid: "1234567890",
                                                 apps: ["com.apple.gs.xcode.auth"])
        XCTAssertEqual(hex(checksum),
                       "cf9b2fea59a64053b08ef919e1b17dfde36ed4f7bee391ab5047653dc2b1563c")
    }

    /// Ciphertext produced by OpenSSL EVP with a 16-byte IV (the shape
    /// Apple's `et` blob uses), key 00..1f, AAD 01 02 03, IV 00..0f.
    /// This validates the decryption path, not Apple's live response.
    func testAppTokenDecryptionVector() throws {
        var blob = Data([1, 2, 3])
        blob.append(Data((0..<16).map { UInt8($0) }))
        blob.append(Data(hex: "5b53d81b55c43c4def8cb2463b990e827a83498102e3b02c205723b2b3db999e2e52b1d6427edaf2c36d7915b56fb53777002633ff6060d1f5ffea52a20b60ab3cc43ad4b008e2b01015f472522f19fd88d7269dc00d60adc32000ddf5d67d6028dff7633f796b625f96ccb43b421bd1a001a1f34701260fe76fce75473b3b8dd55f29c6ef31adbed9d625fccb0f94c9f30211ddb86bcef880d9659b0679fd4e00aceb4a78d6c278d2025c5e6501a28bf087e76dd58ecf4b54054cb9fc5a4bfa2bef69e0509eb0af4c48409bc1d7aebb9fe6c5b9729142ab29b097b6d91528daa561571ee343c4084cb27b43c99e77b64a5ff233c7787519b0ddae8ef21d8f2f45a40e4afffd43c0c3678613ed26"))
        blob.append(Data(hex: "5feffbc04bdae8bce459a2a94e584142"))
        let opened = try GrandSlam.decryptAppToken(blob, sessionKey: Data((0..<32).map { UInt8($0) }))
        let entry = opened["com.apple.gs.xcode.auth"] as? [String: Any]
        XCTAssertEqual(entry?["token"] as? String, "abc123")
        // A tampered tag must be rejected, not silently accepted.
        var tampered = blob
        tampered[tampered.count - 1] ^= 0xff
        XCTAssertThrowsError(try GrandSlam.decryptAppToken(
            tampered, sessionKey: Data((0..<32).map { UInt8($0) })))
    }

    func testGrandSlamErrorClassification() {
        // -22406 is a wrong password, identity codes are not.
        XCTAssertEqual(AppleIDError.classifyGrandSlam(code: -22406, message: ""),
                       .invalidCredentials(-22406))
        XCTAssertEqual(AppleIDError.classifyGrandSlam(code: -20101, message: ""),
                       .invalidCredentials(-20101))
        for code in [-23782, -22410, -80009, -80044, -80045, -80046] {
            XCTAssertEqual(AppleIDError.classifyGrandSlam(code: code, message: "x"),
                           .anisetteIdentity(code))
        }
        XCTAssertEqual(AppleIDError.classifyGrandSlam(code: -9999, message: "x"),
                       .grandSlam(-9999, "x"))
        // -29004 is singled out as the environment-mismatch case
        // (the one rotated-identity retry hangs off it); -20970 is
        // singled out as unclassified, never as a known cause.
        XCTAssertEqual(AppleIDError.classifyGrandSlam(code: -29004, message: "x"),
                       .environmentMismatch(-29004))
        XCTAssertEqual(AppleIDError.classifyGrandSlam(code: -20970, message: "x"),
                       .unclassifiedRejection(-20970, "x"))
    }

    func testSerialNumberFallbackAndRotatedIdentity() {
        // No serial source exists in this package, so an unset
        // serial falls back to the historical "0"; a supplied
        // real value is presented as-is.
        var state = AnisetteState(server: "https://example.invalid")
        XCTAssertNil(state.serialNumber)
        XCTAssertEqual(state.effectiveSerialNumber, "0")
        state.serialNumber = "C02XL0ABJ1H0"
        XCTAssertEqual(state.effectiveSerialNumber, "C02XL0ABJ1H0")

        // Rotation replaces the one-time identifier and clears
        // the provisioned blob, and keeps a supplied serial (it
        // belongs to the device, not the one-time identity).
        let client = AnisetteClient(state: state) { _ in }
        let identifier = client.state.identifier
        client.rotateIdentity()
        XCTAssertNotEqual(client.state.identifier, identifier)
        XCTAssertNil(client.state.adiPb)
        XCTAssertEqual(client.state.effectiveSerialNumber, "C02XL0ABJ1H0")
        XCTAssertEqual(AppleIDProvisioner.maxEnvironmentMismatchRetries, 1)
    }

    func testClientInfoSanitizingAndLegacyDetection() {
        let stale = "<MacBookPro11,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.dt.Xcode/3594.4.19)>"
        let cleaned = AnisetteClient.sanitizedClientInfo(stale)
        XCTAssertFalse(cleaned.contains("com.apple.dt.Xcode"), cleaned)
        XCTAssertTrue(cleaned.contains("com.apple.akd/1.0"), cleaned)
        XCTAssertTrue(cleaned.contains("10.12.6"), cleaned)
        XCTAssertTrue(AnisetteClient.isLegacyMacClientInfo(stale))
        XCTAssertFalse(AnisetteClient.isLegacyMacClientInfo(AnisetteClient.modernClientInfo))
        XCTAssertFalse(AnisetteClient.isLegacyMacClientInfo(
            "<PC> <Windows;10.0;19045> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"))
        XCTAssertFalse(AnisetteClient.isLegacyMacClientInfo("garbage"))
    }

    func testModernIdentityAdoptionPersistsAndOldStateDecodes() throws {
        let client = AnisetteClient(state: AnisetteState(server: "https://example.invalid")) { _ in }
        client.adoptModernIdentity()
        XCTAssertEqual(client.state.effectiveClientInfo, AnisetteClient.modernClientInfo)
        let identifier = client.state.identifier
        client.resetIdentity()
        XCTAssertNotEqual(client.state.identifier, identifier)
        XCTAssertNil(client.state.adiPb)
        XCTAssertEqual(client.state.effectiveClientInfo, AnisetteClient.modernClientInfo)
        // State persisted before clientInfoOverride existed.
        let legacy: [String: Any] = ["server": "https://example.invalid",
                                     "identifier": Data(repeating: 1, count: 16),
                                     "clientInfo": "old", "userAgent": "agent"]
        let data = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
        let decoded = try PropertyListDecoder().decode(AnisetteState.self, from: data)
        XCTAssertNil(decoded.clientInfoOverride)
        XCTAssertEqual(decoded.effectiveClientInfo, "old")
    }

    func testSRPRejectsZeroServerPublic() {
        let salt = Data(hex: "00112233445566778899aabbccddeeff")
        let x = SRP.privateKey(password: "pw", salt: salt, iterations: 10)
        XCTAssertThrowsError(try SRP.proof(
            username: "user@example.com", salt: salt, privateKey: x,
            serverPublic: Data(repeating: 0, count: 256),
            privateEphemeral: Data(repeating: 1, count: 32),
            publicEphemeral: Data(repeating: 2, count: 256)))
    }

    func testNegotiationProofVector() {
        // np is its own HMAC transcript, not M2. Session key is
        // the proof vector's K; spd = 00..0f, sc absent/present.
        let key = Data(hex: "b0ad82f974abc1faa74bf84c9a32ee02e5b6a74f71cbf46b520b18cd0ce9dd01")
        let spd = Data((0..<16).map { UInt8($0) })
        XCTAssertEqual(hex(GrandSlam.negotiationProof(
            sessionKey: key, protocols: ["s2k", "s2k_fo"], selected: "s2k", spd: spd, sc: nil)),
            "36a130131368e1accb369239496a34f16588b4981a760ce7003a298e3de93e01")
        XCTAssertEqual(hex(GrandSlam.negotiationProof(
            sessionKey: key, protocols: ["s2k", "s2k_fo"], selected: "s2k", spd: spd,
            sc: Data(hex: "aabb"))),
            "97a92268aa028b6b13bd2958069970f1b6a55cc8d8b72ddaaec3c82b9fdb92a2")
    }

    func testClientProvidedDataCarriesAnisetteIdentity() {
        let headers = ["X-Apple-I-MD": "md", "X-Apple-I-MD-M": "mdm",
                       "X-Apple-I-MD-RINFO": "17106176", "X-Apple-I-MD-LU": "LU",
                       "X-Mme-Device-Id": "device", "X-Apple-Locale": "en_US",
                       "X-MMe-Client-Info": "<Mac> <Mac OS X;13.6.7;22G720> <com.apple.akd/1.0>",
                       "User-Agent": "akd/1.0"]
        let cpd = GrandSlam.clientProvidedData(headers: headers)
        XCTAssertEqual(cpd["X-Apple-I-MD"] as? String, "md")
        XCTAssertEqual(cpd["X-Apple-I-MD-M"] as? String, "mdm")
        XCTAssertEqual(cpd["X-Apple-I-MD-RINFO"] as? String, "17106176")
        XCTAssertEqual(cpd["X-Apple-I-MD-LU"] as? String, "LU")
        XCTAssertEqual(cpd["X-Mme-Device-Id"] as? String, "device")
        XCTAssertEqual(cpd["loc"] as? String, "en_US")
        XCTAssertEqual(cpd["svct"] as? String, "iCloud")
        XCTAssertEqual(cpd["bootstrap"] as? Bool, true)
        XCTAssertEqual(cpd["pbe"] as? Bool, false)
        // Header identity never rides in cpd (-80044 mismatch).
        XCTAssertNil(cpd["X-MMe-Client-Info"])
        XCTAssertNil(cpd["User-Agent"])
    }

    func testAnisetteFailoverOrder() {
        let defaults = AnisetteClient.defaultServers
        XCTAssertEqual(AnisetteClient.failoverOrder(current: defaults[0]), defaults)
        XCTAssertEqual(AnisetteClient.failoverOrder(current: defaults[1]),
                       [defaults[1], defaults[0], defaults[2]])
        // A custom server is never silently replaced.
        XCTAssertEqual(AnisetteClient.failoverOrder(current: "https://ani.example.com"),
                       ["https://ani.example.com"])
    }

    func testProvisionRejectsBadInputsLocally() async {
        for (username, password, udid, field) in [("", "x", "00000000-0000000000000001", "username"),
                                           ("user@example.com", "", "00000000-0000000000000001", "password"),
                                           ("user@example.com", "x", "not-a-udid", "udid")] {
            do {
                _ = try await AppleIDProvisioner.provision(
                    username: username, password: password, deviceUDID: udid,
                    bundleIDs: ["com.example.app"], appGroup: nil,
                    state: AnisetteState(server: "https://example.invalid"),
                    onState: { _ in }, twoFactor: { _ in "000000" }, progress: { _ in })
                XCTFail("expected local rejection for \(username)/\(udid)")
            } catch let error as AppleIDError {
                XCTAssertEqual(error, .localValidation(field))
            } catch {
                XCTFail("unexpected error \(error)")
            }
        }
    }
}
