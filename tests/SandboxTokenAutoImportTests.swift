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
    private var mediaToken: String {
        String(repeating: "b2", count: 32)
            + ";00;00000000;00000000;00000000;"
            + "0000000000000020;com.apple.app-sandbox.read-write;"
            + "01;0100000c;0000000000000294;0e;"
            + "/private/var/mobile/Media"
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

    // MARK: Multi-token extraction (60000002 regression)

    func testExtractTokensFindsBothSpaceSeparatedTokens() {
        // The helper hands over one token per root, pasted side
        // by side. Flattening the input before matching glued
        // the second token's MAC onto the first token's path, so
        // only the first root was ever consumed and the second
        // token silently vanished.
        let found = Hotd0g.extractTokens(
            from: validToken + " " + mediaToken)
        XCTAssertTrue(found.contains(validToken))
        XCTAssertTrue(found.contains(mediaToken))
    }

    func testExtractTokensFindsBothNewlineSeparatedTokens() {
        let found = Hotd0g.extractTokens(
            from: mediaToken + "\n" + validToken)
        XCTAssertTrue(found.contains(validToken))
        XCTAssertTrue(found.contains(mediaToken))
    }

    func testExtractTokensReassemblesTokenWrappedAcrossLines() {
        // The flattened fallback still exists for a single token
        // wrapped mid-field across lines.
        let mid = validToken.index(validToken.startIndex, offsetBy: 80)
        let wrapped = String(validToken[..<mid]) + "\n"
            + String(validToken[mid...])
        XCTAssertTrue(
            Hotd0g.extractTokens(from: wrapped).contains(validToken))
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

/// Wallet card behaviour, pinned to the upstream Facet v0.2.3
/// implementation restored on codex/wallet-upstream-port: scan
/// thumbnails come from image(fromArt:) -> thumbnail(fromImage:),
/// raster art decodes with UIImage(data:), PDF art renders at its
/// media-box size, and garbage art yields nil.
final class WalletCardUpstreamBehaviorTests: XCTestCase {
    func testImageFromArtDecodesRasterArt() throws {
        let png = try XCTUnwrap(Skins.testImage().pngData())
        let image = try XCTUnwrap(Skins.image(fromArt: png))
        XCTAssertEqual(image.size, Skins.cardSize)
    }

    func testThumbnailFromImageDownsamples() throws {
        let thumb = try XCTUnwrap(Skins.thumbnail(fromImage: Skins.testImage()))
        let decoded = try XCTUnwrap(UIImage(data: thumb))
        XCTAssertLessThanOrEqual(max(decoded.size.width, decoded.size.height), 480)
    }

    func testImageFromArtRendersPDFArt() throws {
        let box = CGSize(width: 512, height: 323)
        let format = UIGraphicsPDFRendererFormat()
        let pdf = UIGraphicsPDFRenderer(
            bounds: CGRect(origin: .zero, size: box), format: format
        ).pdfData { ctx in
            ctx.beginPage()
            UIColor.blue.setFill()
            ctx.fill(CGRect(origin: .zero, size: box))
        }
        let image = try XCTUnwrap(Skins.image(fromArt: pdf))
        XCTAssertEqual(image.size, box)
    }

    func testGarbageArtReturnsNil() {
        XCTAssertNil(Skins.image(fromArt: Data("not an image".utf8)))
        XCTAssertNil(Skins.image(fromArt: Data()))
    }

    // MARK: Token liveness across both ledgers (60000010, fix 5)

    func testTokenLivenessMergesGXAndHotd0gLedgers() {
        // Nothing saved at all.
        XCTAssertEqual(
            FacetAccessTier.tokenLiveness(savedCount: 0,
                                          hotd0gPaths: [], gxPaths: []),
            .noneSaved)
        // The regression: the GX layer consumed the saved token
        // at launch, so the Hotd0g ledger is empty while the
        // token is live. Judging from the Hotd0g ledger alone
        // reported this as "rejected by the system (stale after
        // reboot)" and sent the user to regenerate a token that
        // could not change anything.
        XCTAssertEqual(
            FacetAccessTier.tokenLiveness(
                savedCount: 1, hotd0gPaths: [],
                gxPaths: ["/private/var/mobile/Containers"]),
            .live)
        // Symmetric case: Hotd0g consumed, GX ledger empty.
        XCTAssertEqual(
            FacetAccessTier.tokenLiveness(
                savedCount: 1,
                hotd0gPaths: ["/private/var/mobile/Library"],
                gxPaths: []),
            .live)
        // Saved, but neither ledger holds a consumed path: the
        // token really is dead (the reboot case).
        XCTAssertEqual(
            FacetAccessTier.tokenLiveness(savedCount: 2,
                                          hotd0gPaths: [], gxPaths: []),
            .savedButDead)
    }
}
