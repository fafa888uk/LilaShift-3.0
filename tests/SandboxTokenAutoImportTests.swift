import Darwin
import Foundation
import UIKit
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

    /// SpringBoard marks webclip contents immutable; removal
    /// must clear the flag (and report errno when it cannot)
    /// instead of failing unlink with a bare EPERM.
    func testWebClipRemovalClearsImmutableChild() throws {
        let fm = FileManager.default
        let clip = fm.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".webclip")
        try fm.createDirectory(at: clip, withIntermediateDirectories: true)
        let icon = clip.appendingPathComponent("icon.png")
        try Data([0x89]).write(to: icon)
        XCTAssertEqual(chflags(icon.path, UInt32(UF_IMMUTABLE)), 0)
        defer { _ = chflags(icon.path, 0) }
        let result = Hotd0g.removeDirectoryRecursiveDetailed(
            clip.path, knownChildren: ["icon.png", "Info.plist"])
        XCTAssertTrue(result.removed, result.detail)
        XCTAssertFalse(fm.fileExists(atPath: clip.path))
    }

    /// Records saved before pendingCleanup existed must still
    /// decode, and a marked record must round-trip.
    func testThemedIconRecordPendingCleanupCoding() throws {
        let legacy = "[{\"id\":\"\(UUID().uuidString)\","
            + "\"bundleID\":\"com.tencent.xin\",\"webclipID\":\"ABC\","
            + "\"title\":\"WeChat\",\"hideOriginal\":true,\"createdAt\":0}]"
        let decoded = try JSONDecoder().decode(
            [ThemedIconRecord].self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.first?.pendingCleanup)

        var marked = try XCTUnwrap(decoded.first)
        marked.pendingCleanup = true
        let roundTrip = try JSONDecoder().decode(
            [ThemedIconRecord].self,
            from: JSONEncoder().encode([marked]))
        XCTAssertEqual(roundTrip.first?.pendingCleanup, true)
    }
}

/// Wallet card entry crash guards (58000058 点钱包闪退): the scan
/// must never full-decode unbounded artwork, render an uncapped
/// PDF box, or build a zero-size thumbnail.
final class WalletCardCrashGuardTests: XCTestCase {
    func testThumbnailRejectsEmptyAndOversizedArt() {
        XCTAssertNil(Skins.thumbnail(fromArtData: Data()))
        XCTAssertNil(Skins.image(fromArt: Data()))
        let oversized = Data(count: Skins.maxArtBytes + 1)
        XCTAssertNil(Skins.thumbnail(fromArtData: oversized))
        XCTAssertNil(Skins.image(fromArt: oversized))
    }

    func testThumbnailDownsamplesWithoutFullDecode() throws {
        let image = Skins.testImage()
        let png = try XCTUnwrap(image.pngData())
        let thumb = try XCTUnwrap(Skins.thumbnail(fromArtData: png))
        let decoded = try XCTUnwrap(UIImage(data: thumb))
        XCTAssertLessThanOrEqual(max(decoded.size.width, decoded.size.height), 480)
    }

    func testThumbnailExtremeAspectKeepsPositiveSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let tall = UIGraphicsImageRenderer(
            size: CGSize(width: 2, height: 4000), format: format
        ).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 4000))
        }
        let thumb = try XCTUnwrap(Skins.thumbnail(fromImage: tall))
        let decoded = try XCTUnwrap(UIImage(data: thumb))
        XCTAssertGreaterThan(decoded.size.width, 0)
        XCTAssertGreaterThan(decoded.size.height, 0)
    }

    func testPDFArtRenderIsCapped() throws {
        // A PDF whose mediaBox is far larger than any real card:
        // rendering must scale down to the cap, not allocate the
        // raw box.
        let huge = CGSize(width: 20000, height: 12000)
        let format = UIGraphicsPDFRendererFormat()
        let pdf = UIGraphicsPDFRenderer(
            bounds: CGRect(origin: .zero, size: huge), format: format
        ).pdfData { ctx in
            ctx.beginPage()
            UIColor.blue.setFill()
            ctx.fill(CGRect(origin: .zero, size: huge))
        }
        let image = try XCTUnwrap(Skins.image(fromArt: pdf))
        XCTAssertLessThanOrEqual(
            max(image.size.width, image.size.height),
            Skins.maxRenderDimension)
        XCTAssertNotNil(Skins.thumbnail(fromArtData: pdf))
    }

    func testGarbageArtReturnsNil() {
        XCTAssertNil(Skins.thumbnail(fromArtData: Data("not an image".utf8)))
        XCTAssertNil(Skins.image(fromArt: Data("not an image".utf8)))
    }
}
