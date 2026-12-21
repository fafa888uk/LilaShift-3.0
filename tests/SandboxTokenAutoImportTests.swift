import Foundation
import XCTest
@testable import GestaltX

/// Clipboard auto-recognition for blobswap sandbox tokens:
/// success is silent, only malformed token-like text prompts,
/// ordinary clipboard content and duplicates never prompt.
final class SandboxTokenAutoImportTests: XCTestCase {
    private let mac = String(repeating: "a1", count: 32)
    private var validToken: String {
        mac + ";00;00000000;00000000;00000000;"
            + "0000000000000020;com.apple.app-sandbox.read-write;"
            + "01;0100000c;0000000000000294;0e;"
            + "/private/var/mobile/Containers/Data/Application"
    }

    func testValidTokenIsReady() {
        XCTAssertEqual(
            Hotd0g.clipboardTokenVerdict(validToken, saved: []),
            .ready(tokens: [validToken]))
    }

    func testValidTokenWithSurroundingTextIsReady() {
        let raw = "token:\n" + validToken + "\n"
        XCTAssertEqual(
            Hotd0g.clipboardTokenVerdict(raw, saved: []),
            .ready(tokens: [validToken]))
    }

    func testTruncatedTokenIsInvalid() {
        let truncated = String(validToken.dropLast(30))
        guard case .invalid = Hotd0g.clipboardTokenVerdict(
            truncated, saved: []) else {
            return XCTFail("truncated token must be invalid")
        }
    }

    func testMissingContainerPathIsInvalid() {
        let noPath = mac + ";00;com.apple.app-sandbox.read-write;"
            + "01;/private/var/mobile/Library"
        guard case .invalid = Hotd0g.clipboardTokenVerdict(
            noPath, saved: []) else {
            return XCTFail("token without Containers/Data must be invalid")
        }
    }

    func testPlainTextStaysSilent() {
        XCTAssertEqual(
            Hotd0g.clipboardTokenVerdict("hello world", saved: []),
            .none)
        XCTAssertEqual(
            Hotd0g.clipboardTokenVerdict("", saved: []), .none)
        XCTAssertEqual(
            Hotd0g.clipboardTokenVerdict(nil, saved: []), .none)
    }

    func testAlreadySavedTokenIsDuplicate() {
        XCTAssertEqual(
            Hotd0g.clipboardTokenVerdict(
                validToken, saved: [validToken]),
            .duplicate)
    }

    func testWellFormedCheckRejectsRandomHex() {
        XCTAssertFalse(Hotd0g.isWellFormedSandboxToken(mac))
        XCTAssertTrue(Hotd0g.isWellFormedSandboxToken(validToken))
    }

    /// Custom-icon restore failed on device with only
    /// "could not remove <id>.webclip": removal swallowed every
    /// errno and never unlinked known children when listing was
    /// denied. The detailed path must remove a clip-shaped
    /// directory and report a reason when it cannot.
    func testWebClipRemovalDetailed() throws {
        let fm = FileManager.default
        let clip = fm.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".webclip")
        try fm.createDirectory(at: clip, withIntermediateDirectories: true)
        try Data([0x89]).write(to: clip.appendingPathComponent("icon.png"))
        try Data([0x62]).write(to: clip.appendingPathComponent("Info.plist"))
        let result = Hotd0g.removeDirectoryRecursiveDetailed(
            clip.path, knownChildren: ["icon.png", "Info.plist"])
        XCTAssertTrue(result.removed, result.detail)
        XCTAssertFalse(fm.fileExists(atPath: clip.path))

        let missing = Hotd0g.removeDirectoryRecursiveDetailed(clip.path)
        XCTAssertTrue(missing.removed, missing.detail)
    }
}
