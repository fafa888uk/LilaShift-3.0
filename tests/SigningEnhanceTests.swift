// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import XCTest
@testable import GestaltX

final class SigningEnhanceTests: XCTestCase {
    func testEnhancementFailuresAreExplicitAndDistinct() {
        let messages = [
            signingDescription(SigningEnhancementError.invalidDisplayName),
            signingDescription(SigningEnhancementError.invalidIcon(reason: "notPNG")),
            signingDescription(SigningEnhancementError.invalidIcon(reason: "notSquare")),
            signingDescription(SigningEnhancementError.protectedKey("CFBundleIdentifier")),
            signingDescription(SigningEnhancementError.invalidKey("a/b")),
            signingDescription(SigningEnhancementError.duplicateKey("A")),
            signingDescription(SigningEnhancementError.invalidValue(key: "A", reason: "expected an integer")),
            signingDescription(SigningEnhancementError.memoryLimitNotGranted),
            signingDescription(SigningEnhancementError.notApplicableToSelf),
            signingDescription(SigningEnhancementError.readbackFailed)
        ]
        XCTAssertEqual(Set(messages).count, messages.count)
        for message in messages {
            XCTAssertFalse(message.isEmpty)
        }
        // The memory failure must say the profile lacks the
        // grant and that nothing was installed.
        let memory = signingDescription(
            SigningEnhancementError.memoryLimitNotGranted)
        XCTAssertTrue(memory.contains("increased-memory-limit"), memory)
    }

    func testDraftConversionTrimsNameAndKeepsEdits() {
        var draft = SigningEnhanceDraft()
        XCTAssertTrue(draft.isEmpty)
        draft.enable120Hz = true
        draft.displayName = "  新名字  "
        draft.plistEdits = [SigningPlistEdit(key: "Flag", value: .bool(true))]
        let enhancements = draft.enhancements
        XCTAssertTrue(enhancements.enable120Hz)
        XCTAssertEqual(enhancements.displayName, "新名字")
        XCTAssertEqual(enhancements.plistEdits.count, 1)
        draft.displayName = "   "
        XCTAssertNil(draft.enhancements.displayName)
    }

    func testSignedAppRecordDecodesOlderShapeAndKeepsMemoryFlag() throws {
        // Records saved before the enhancement module have no
        // increasedMemory field and must still decode. The
        // registry is a property list, so the legacy shape is
        // built as one.
        let legacy: [[String: Any]] = [[
            "bundleID": "example.app", "version": "1.0", "build": "1",
            "expiry": Date(timeIntervalSince1970: 1_893_456_000),
            "signedAt": Date(timeIntervalSince1970: 1_767_225_600)]]
        let legacyData = try PropertyListSerialization.data(
            fromPropertyList: legacy, format: .binary, options: 0)
        let decoded = try PropertyListDecoder().decode(
            [SignedAppRecord].self, from: legacyData)
        XCTAssertEqual(decoded.first?.bundleID, "example.app")
        XCTAssertNil(decoded.first?.increasedMemory)
        var record = try XCTUnwrap(decoded.first)
        record.increasedMemory = true
        let roundTrip = try PropertyListDecoder().decode(
            [SignedAppRecord].self,
            from: PropertyListEncoder().encode([record]))
        XCTAssertEqual(roundTrip.first?.increasedMemory, true)
    }
}
