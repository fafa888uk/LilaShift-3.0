// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import XCTest
@testable import GestaltX

final class SigningArchiveTests: XCTestCase {
    func testRejectsEscapingOrAmbiguousPaths() throws {
        for value in ["../", "/Payload/app", "Payload//x", "Payload/../file", "Payload/./app",
                      "Payload/a\\b", "Payload/file\0x", String(repeating: "a/", count: 60)] {
            XCTAssertThrowsError(try SigningArchive.validatePath(value, directory: true), value)
        }
        XCTAssertEqual(try SigningArchive.validatePath("Payload/A.app/", directory: true), "Payload/A.app")
        XCTAssertEqual(try SigningArchive.validatePath("Payload/A.app/Info.plist", directory: false), "Payload/A.app/Info.plist")
    }

    func testExactImportSizeLimitAndEmptyFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        XCTAssertThrowsError(try SigningArchive.read(file))
        let sample = Data([1, 2, 3])
        try sample.write(to: file)
        XCTAssertThrowsError(try SigningArchive.read(file, limit: 2))
        XCTAssertEqual(try SigningArchive.read(file, limit: 3), sample)
    }

    /// Generic signing errors must never surface raw English
    /// enum tokens or error domains to the user.
    func testSigningDescriptionsNeverLeakRawTokens() {
        let failures: [SigningFailure] = [
            .untrustedProfile, .invalidIdentity, .profileMismatch,
            .missingCapability, .invalidPackage, .expired,
            .duplicateBundle, .signingFailed, .readbackFailed, .noExtension,
        ]
        for failure in failures {
            let text = signingDescription(failure)
            XCTAssertFalse(text.isEmpty)
            XCTAssertNotEqual(text, failure.rawValue)
            XCTAssertFalse(text.contains(failure.rawValue), text)
        }
        for error: Error in [
            ProvisioningError.configuration, ProvisioningError.device,
            ProvisioningError.certificate, ProvisioningError.bundle,
            ProvisioningError.invalidResponse, ProvisioningError.apple(401, "NOT_AUTHORIZED"),
            SigningLocalError.keychain(-25300),
            NSError(domain: "NSCocoaErrorDomain", code: 260),
        ] {
            let text = signingDescription(error)
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains("NSCocoaErrorDomain"), text)
            XCTAssertFalse(text.contains("NOT_AUTHORIZED"), text)
            XCTAssertFalse(text.contains("configuration"), text)
        }
    }

    /// Topping up profiles merges with the saved set instead of
    /// replacing it; duplicates collapse, new entries win order.
    func testMergedProfilesKeepExistingAndDedupe() {
        let a = Data([1]), b = Data([2]), c = Data([3])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [a, b], adding: [c]),
                       [c, a, b])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [a, b], adding: [b]),
                       [b, a])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [a, b], adding: []),
                       [a, b])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [], adding: [a, a]),
                       [a])
    }

    func testSigningMaterialDoesNotPersistInUserDefaults() throws {
        let payload = SigningMaterial(archive: Data([1]), password: "ephemeral-test-input", profiles: [], team: nil)
        XCTAssertThrowsError(try payload.identity())
        XCTAssertNil(UserDefaults.standard.string(forKey: "aurora.signing.password"))
    }
}
