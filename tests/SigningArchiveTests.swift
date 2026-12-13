// SPDX-License-Identifier: GPL-3.0-only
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

    func testSigningMaterialDoesNotPersistInUserDefaults() throws {
        let payload = SigningMaterial(archive: Data([1]), password: "ephemeral-test-input", profiles: [], team: nil)
        XCTAssertThrowsError(try payload.identity())
        XCTAssertNil(UserDefaults.standard.string(forKey: "aurora.signing.password"))
    }
}
