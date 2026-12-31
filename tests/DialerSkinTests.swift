import Foundation
import UIKit
import XCTest
@testable import GestaltX

/// Dialer skin tests (A18, Erosion-CN `KeypadManager`): the region
/// code is detected from existing filenames, PNG validation rejects
/// non-images, apply writes all six artwork files with backups
/// and restore returns the exact originals, and a theme ZIP with a
/// path-traversal entry is refused. No device is needed: a temp
/// directory stands in for the Phone container.
final class DialerSkinTests: XCTestCase {
    private func pngData(color: UIColor = .red) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10), format: format)
        return renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }.pngData()!
    }

    private func makeContainer(seeded: [String: Data] = [:]) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("DialerSkinTests_\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("Library/Caches/TelephonyUI-10", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, data) in seeded {
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
        return root
    }

    private func telephonyDir(in container: URL) -> URL {
        container.appendingPathComponent("Library/Caches/TelephonyUI-10", isDirectory: true)
    }

    func testRegCodeDetection() {
        XCTAssertEqual(DialerSkin.regCode(from: ["other-1---mask.png"]), "other")
        XCTAssertEqual(DialerSkin.regCode(from: ["LL-1---mask.png", "other-2---mask.png"]), "LL")
        XCTAssertEqual(DialerSkin.regCode(from: []), "other")
        XCTAssertEqual(DialerSkin.regCode(from: ["README.txt"]), "other")
    }

    func testLanguagePrefixDetectionKeepsScriptSubtag() {
        // The four upstream filename shapes: language prefix, key
        // fragment with its letter legend, appearance suffix.
        XCTAssertEqual(DialerSkin.regCode(from: ["en-2-A B C--mask.png"]), "en")
        XCTAssertEqual(DialerSkin.regCode(from: ["other-1---white.png"]), "other")
        XCTAssertEqual(DialerSkin.regCode(from: ["zh-Hans-2-A B C--mask.png"]), "zh-Hans")
        XCTAssertEqual(DialerSkin.regCode(from: ["zh-Hant-2-A B C--mask.png"]), "zh-Hant")
        // A Chinese prefix wins over the generic fallback set, and
        // generated names round-trip back to the same prefix.
        XCTAssertEqual(DialerSkin.regCode(from: ["other-1---white.png",
                                                 "zh-Hans-2-A B C--mask.png"]), "zh-Hans")
        let generated = DialerSkin.KeypadID.two.fileNames(withPrefix: "zh-Hans")
        XCTAssertTrue(generated.contains("zh-Hans-2-A B C--mask.png"))
        XCTAssertEqual(DialerSkin.regCode(from: generated), "zh-Hans")
        XCTAssertEqual(DialerSkin.KeypadID.one.accentedFileName(withPrefix: "other", dark: true),
                       "other-1---white.png")
    }

    func testFileNames() {
        let names = DialerSkin.KeypadID.one.fileNames(withPrefix: "other")
        XCTAssertEqual(names.count, 6)
        XCTAssertEqual(names[0], "other-1---mask.png")
        XCTAssertEqual(names[1], "other-1---white.png")
        XCTAssertEqual(DialerSkin.KeypadID.one.accentedFileName(withPrefix: "other", dark: false), "other-1---mask.png")
        XCTAssertEqual(DialerSkin.KeypadID.one.accentedFileName(withPrefix: "other", dark: true), "other-1---white.png")
        XCTAssertEqual(DialerSkin.KeypadID.star.keyNumber, "*")
        XCTAssertEqual(DialerSkin.KeypadID.pound.keyNumber, "#")
    }

    func testPNGValidation() {
        XCTAssertTrue(DialerSkin.isValidPNGData(pngData()))
        XCTAssertFalse(DialerSkin.isValidPNGData(Data()))
        XCTAssertFalse(DialerSkin.isValidPNGData(Data("not a png".utf8)))
        XCTAssertFalse(DialerSkin.isValidPNGData(Data(repeating: 0, count: 100)))
        // PNG signature but truncated/garbage body is not a decodable image.
        var sig = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        sig.append(Data(repeating: 0, count: 100))
        XCTAssertFalse(DialerSkin.isValidPNGData(sig))
    }

    func testApplyAndRestoreRoundTrip() throws {
        let original = pngData(color: .blue)
        let replacement = pngData(color: .red)
        let container = try makeContainer(seeded: ["other-1---mask.png": original])
        defer { try? FileManager.default.removeItem(at: container) }
        let result = try DialerSkin.apply(images: [.one: replacement], container: container)
        XCTAssertEqual(result.applied, 6)
        XCTAssertEqual(result.failed, 0)
        let dir = telephonyDir(in: container)
        // Apply re-renders at each variant's native pixel size
        // (clamped to 50–2500 px, Item 173), so the written file
        // is a 50×50 render of the 10×10 replacement, not a
        // byte-identical copy; what must hold is a decodable PNG
        // at the clamped native size.
        let writtenMask = try Data(contentsOf: dir.appendingPathComponent("other-1---mask.png"))
        XCTAssertEqual(UIImage(data: writtenMask)?.size, CGSize(width: 50, height: 50))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("other-1---mask.png.bak").path))
        let current = try DialerSkin.currentKeypads(container: container, dark: false)
        XCTAssertEqual(current[.one].flatMap { UIImage(data: $0)?.size }, CGSize(width: 50, height: 50))
        let restored = try DialerSkin.restore(container: container)
        XCTAssertEqual(restored, 6)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("other-1---mask.png")), original)
    }

    func testRestoreDeletesOriginallyAbsentFiles() throws {
        let replacement = pngData(color: .red)
        let container = try makeContainer()
        defer { try? FileManager.default.removeItem(at: container) }
        let result = try DialerSkin.apply(images: [.two: replacement], container: container)
        XCTAssertEqual(result.applied, 6)
        let dir = telephonyDir(in: container)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("other-2-A B C--mask.png").path))
        let restored = try DialerSkin.restore(container: container)
        XCTAssertEqual(restored, 6)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("other-2-A B C--mask.png").path))
    }

    func testInvalidImageIsSkipped() throws {
        let original = pngData(color: .blue)
        let container = try makeContainer(seeded: ["other-1---mask.png": original])
        defer { try? FileManager.default.removeItem(at: container) }
        let result = try DialerSkin.apply(images: [.one: Data("garbage".utf8)], container: container)
        XCTAssertEqual(result.applied, 0)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(try Data(contentsOf: telephonyDir(in: container).appendingPathComponent("other-1---mask.png")), original)
    }

    func testDualLayerClassification() {
        let plain = pngData(color: .red)
        let bold = pngData(color: .blue)
        let theme = DialerSkin.classifyDualLayer(files: [
            (name: "other-1---mask.png", data: plain),
            (name: "other-1---mask-bold.png", data: bold),
            (name: "other-1---white.png", data: bold),
            (name: "other-2---white.png", data: plain),
            (name: "notes.txt", data: plain),
        ])
        // Plain file wins over the bold variant in its layer.
        XCTAssertEqual(theme.light[.one], plain)
        XCTAssertEqual(theme.dark[.one], bold)
        XCTAssertEqual(theme.dark[.two], plain)
        XCTAssertNil(theme.light[.two])
    }

    func testDualLayerFolderImport() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory
            .appendingPathComponent("DialerFolder_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try pngData().write(to: folder.appendingPathComponent("other-3---mask.png"))
        try pngData().write(to: folder.appendingPathComponent("other-3---white.png"))
        let theme = try DialerSkin.dualLayerTheme(fromFolder: folder)
        XCTAssertNotNil(theme.light[.three])
        XCTAssertNotNil(theme.dark[.three])
        XCTAssertEqual(try DialerSkin.importTheme(fromFolder: folder, dark: true).count, 1)
    }

    func testResize() {
        let resized = DialerSkin.resize(pngData(), to: CGSize(width: 250, height: 250), circle: true)
        XCTAssertTrue(DialerSkin.isValidPNGData(resized))
        XCTAssertEqual(UIImage(data: resized)?.size, CGSize(width: 250, height: 250))
        let garbage = Data("nope".utf8)
        XCTAssertEqual(DialerSkin.resize(garbage, to: CGSize(width: 100, height: 100)), garbage)
    }

    // MARK: - Theme ZIP import

    private func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    /// A minimal ZIP with one stored (uncompressed) entry.
    private func storedZip(entryName: String, data: Data) -> Data {
        var out = Data()
        func u16(_ v: UInt16) { out.append(UInt8(v & 0xFF)); out.append(UInt8(v >> 8)) }
        func u32(_ v: UInt32) {
            out.append(UInt8(v & 0xFF)); out.append(UInt8((v >> 8) & 0xFF))
            out.append(UInt8((v >> 16) & 0xFF)); out.append(UInt8(v >> 24))
        }
        let nameData = Data(entryName.utf8)
        let crc = crc32(data)
        let localOffset = UInt32(out.count)
        out.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
        u16(20); u16(0); u16(0); u16(0); u16(0)
        u32(crc); u32(UInt32(data.count)); u32(UInt32(data.count))
        u16(UInt16(nameData.count)); u16(0)
        out.append(nameData)
        out.append(data)
        let cdOffset = UInt32(out.count)
        out.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
        u16(20); u16(20); u16(0); u16(0); u16(0); u16(0)
        u32(crc); u32(UInt32(data.count)); u32(UInt32(data.count))
        u16(UInt16(nameData.count)); u16(0); u16(0); u16(0); u16(0)
        u32(0); u32(localOffset)
        out.append(nameData)
        let cdSize = UInt32(out.count) - cdOffset
        out.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        u16(0); u16(0); u16(1); u16(1)
        u32(cdSize); u32(cdOffset); u16(0)
        return out
    }

    func testThemeImportHappyPath() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("DialerTheme_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let mask = pngData(color: .green)
        try mask.write(to: folder.appendingPathComponent("other-1---mask.png"), options: .atomic)
        try pngData(color: .yellow).write(to: folder.appendingPathComponent("other-1---white.png"), options: .atomic)
        let zipURL = fm.temporaryDirectory.appendingPathComponent("DialerTheme_\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: zipURL) }
        try fm.zipItem(at: folder, to: zipURL, shouldKeepParent: false)
        let matched = try DialerSkin.importTheme(from: zipURL, dark: false)
        XCTAssertEqual(matched[.one], mask)
    }

    func testThemeImportTraversalIsRefused() throws {
        let fm = FileManager.default
        let zipURL = fm.temporaryDirectory.appendingPathComponent("DialerEvil_\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: zipURL) }
        try storedZip(entryName: "../evil.txt", data: Data("evil".utf8))
            .write(to: zipURL, options: .atomic)
        XCTAssertThrowsError(try DialerSkin.importTheme(from: zipURL, dark: false)) { error in
            guard case DialerSkin.DialerSkinError.invalidTheme(let reason) = error else {
                return XCTFail("Expected invalidTheme, got \(error)")
            }
            XCTAssertTrue(reason.contains("illegal path"), "Traversal entry must be refused as an illegal path: \(reason)")
        }
    }

    func testThemeImportWithoutPNGsFails() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("DialerEmpty_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "hello".write(to: folder.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
        let zipURL = fm.temporaryDirectory.appendingPathComponent("DialerEmpty_\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: zipURL) }
        try fm.zipItem(at: folder, to: zipURL, shouldKeepParent: false)
        XCTAssertThrowsError(try DialerSkin.importTheme(from: zipURL, dark: false)) { error in
            XCTAssertTrue(error is DialerSkin.DialerSkinError)
        }
    }
}

/// Source contract for the dialer access path (P0-1): the Phone
/// container is another app's data container, so it can never pass
/// the lexical home/group path check — the gate must be gone from
/// the code (not merely bypassed), and the read/apply/restore work
/// must run while holding the device-access lease, the same shape
/// as `LeaseHeldAccessTests` for the three stores fixed in 55000018.
final class DialerSkinAccessContractTests: XCTestCase {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func codeText(_ relativePath: String) -> String {
        let url = Self.repoRoot.appendingPathComponent(relativePath)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            XCTFail("Cannot read \(relativePath)")
            return ""
        }
        return text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    func testDialerSkinDoesNotGateOnLexicalPath() {
        let code = codeText("LilaShift/DialerSkin.swift")
        XCTAssertFalse(code.contains("ContainerAccess.grantAccess"),
                       "DialerSkin must not gate the Phone container on the lexical path check")
        XCTAssertTrue(code.contains("GXCustomizationAccess.withLease(for:"),
                      "DialerSkin must run its container work while holding a lease")
    }
}
