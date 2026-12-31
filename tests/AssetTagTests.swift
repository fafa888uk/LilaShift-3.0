import Foundation
import XCTest
@testable import GestaltX

/// Asset tag tests (A19, Erosion-CN `ConfigView`): the field is
/// set, read back, and removed on a temp plist standing in for
/// `SharedDeviceConfiguration.plist`. Other keys are preserved,
/// and removing the last key removes the file — exactly the
/// device behavior, without touching the real system file.
final class AssetTagTests: XCTestCase {
    private func tempPlist() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AssetTagTests_\(UUID().uuidString).plist")
    }

    func testApplyAndReadRoundTrip() {
        let url = tempPlist()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(AssetTag.read(at: url))
        XCTAssertTrue(AssetTag.apply("IF FOUND CALL 555-1234", at: url))
        XCTAssertEqual(AssetTag.read(at: url), "IF FOUND CALL 555-1234")
    }

    func testApplyTrimsWhitespace() {
        let url = tempPlist()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(AssetTag.apply("  Lab iPhone  ", at: url))
        XCTAssertEqual(AssetTag.read(at: url), "Lab iPhone")
    }

    func testEmptyValueRemovesFieldAndFile() {
        let url = tempPlist()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(AssetTag.apply("Some tag", at: url))
        XCTAssertTrue(AssetTag.apply("", at: url))
        XCTAssertNil(AssetTag.read(at: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testOtherKeysArePreserved() throws {
        let url = tempPlist()
        defer { try? FileManager.default.removeItem(at: url) }
        let seed: [String: Any] = ["LockScreenFootnote": "Keep this", "SomeOtherKey": 42]
        let data = try PropertyListSerialization.data(fromPropertyList: seed, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
        XCTAssertTrue(AssetTag.apply("My tag", at: url))
        let back = NSDictionary(contentsOf: url) as? [String: Any]
        XCTAssertEqual(back?["LockScreenFootnote"] as? String, "Keep this")
        XCTAssertEqual(back?["SomeOtherKey"] as? Int, 42)
        XCTAssertEqual(back?[AssetTag.key] as? String, "My tag")
        // Removing the tag leaves the other keys in place.
        XCTAssertTrue(AssetTag.apply("", at: url))
        let after = NSDictionary(contentsOf: url) as? [String: Any]
        XCTAssertNil(after?[AssetTag.key])
        XCTAssertEqual(after?["LockScreenFootnote"] as? String, "Keep this")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
}

/// Source contract for the asset-tag write (P1-4): the apply path
/// must not gate on the lexical path check — the real directory is
/// a SystemGroup path that can never pass it — and must run the
/// write while holding the device-access lease when the directory
/// is not directly writable. `read(at:)` keeps its discarded
/// best-effort grant (that is P2-2, out of this batch), so the
/// contract is scoped to the `apply` function body, the last
/// function in the file.
final class AssetTagAccessContractTests: XCTestCase {
    func testApplyWritesUnderLeaseWithoutLexicalGate() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("LilaShift/AssetTag.swift"),
                              encoding: .utf8)
        guard let start = text.range(of: "static func apply") else {
            XCTFail("AssetTag.apply not found")
            return
        }
        let code = String(text[start.lowerBound...])
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertFalse(code.contains("ContainerAccess.grantAccess"),
                       "AssetTag.apply must not gate on the lexical path check")
        XCTAssertTrue(code.contains("GXCustomizationAccess.withLease(for:"),
                      "AssetTag.apply must write while holding a lease")
    }
}
