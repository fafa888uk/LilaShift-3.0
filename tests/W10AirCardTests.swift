// SPDX-License-Identifier: GPL-3.0-only
// Tests for W10 AirCard (LilaShift 5.0.0 Wave 2): the AID →
// network table, card-id cleanup, nickname rule, card sizes,
// poster slicing, .passthm build/inspect round-trip (including
// the path-traversal refusal), and pairing-file structure
// validation. Preview-only: no test writes to Wallet, the lock
// screen, or a device — every check runs on temp files.
import Foundation
import UIKit
import XCTest
import ZIPFoundation
@testable import GestaltX

final class W10AirCardTests: XCTestCase {
    private func testImage(color: UIColor = .red, size: CGSize = CGSize(width: 100, height: 50)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func pngData(color: UIColor = .red) -> Data {
        testImage(color: color, size: CGSize(width: 10, height: 10)).pngData()!
    }

    private func tempURL(name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("W10AirCardTests-\(UUID().uuidString)-\(name)")
    }

    private func unzip(_ zipData: Data) throws -> URL {
        let zipURL = tempURL(name: "archive.zip")
        let dirURL = tempURL(name: "out")
        try zipData.write(to: zipURL)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: zipURL, to: dirURL)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: zipURL)
            try? FileManager.default.removeItem(at: dirURL)
        }
        return dirURL
    }

    private func zipEntryNames(_ zipData: Data) throws -> [String] {
        let zipURL = tempURL(name: "list.zip")
        try zipData.write(to: zipURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: zipURL) }
        guard let archive = try? Archive(url: zipURL, accessMode: .read) else {
            XCTFail("Could not open the ZIP for listing")
            return []
        }
        return archive.map(\.path)
    }

    /// A minimal stored (uncompressed) ZIP writer, so the tests
    /// can craft an archive ZIPFoundation would never produce —
    /// one with a `../` entry — without depending on another
    /// writer's validation.
    private func rawStoredZip(entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        var count: UInt16 = 0
        func append16(_ value: UInt16, to data: inout Data) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        func append32(_ value: UInt32, to data: inout Data) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        func crc32(_ data: Data) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in data {
                var value = UInt32(byte)
                for _ in 0..<8 {
                    let mixed = (crc ^ value) & 1
                    crc >>= 1
                    if mixed != 0 { crc ^= 0xEDB8_8320 }
                    value >>= 1
                }
            }
            return ~crc
        }
        for entry in entries {
            let name = entry.name.data(using: .utf8)!
            let offset = UInt32(out.count)
            append32(0x04034b50, to: &out)
            append16(20, to: &out)
            append16(0x0800, to: &out)
            append16(0, to: &out)
            append16(0, to: &out)
            append16(0, to: &out)
            append32(crc32(entry.data), to: &out)
            append32(UInt32(entry.data.count), to: &out)
            append32(UInt32(entry.data.count), to: &out)
            append16(UInt16(name.count), to: &out)
            append16(0, to: &out)
            out.append(name)
            out.append(entry.data)
            append32(0x02014b50, to: &central)
            append16(20, to: &central)
            append16(20, to: &central)
            append16(0x0800, to: &central)
            append16(0, to: &central)
            append16(0, to: &central)
            append16(0, to: &central)
            append32(crc32(entry.data), to: &central)
            append32(UInt32(entry.data.count), to: &central)
            append32(UInt32(entry.data.count), to: &central)
            append16(UInt16(name.count), to: &central)
            append16(0, to: &central)
            append16(0, to: &central)
            append16(0, to: &central)
            append16(0, to: &central)
            append32(0, to: &central)
            append32(offset, to: &central)
            central.append(name)
            count += 1
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        append32(0x06054b50, to: &out)
        append16(0, to: &out)
        append16(0, to: &out)
        append16(count, to: &out)
        append16(count, to: &out)
        append32(UInt32(central.count), to: &out)
        append32(cdOffset, to: &out)
        append16(0, to: &out)
        return out
    }

    private func pairingPlistData(missing: [String] = [], empty: [String] = []) throws -> Data {
        var record: [String: Any] = [
            "HostCertificate": Data(repeating: 1, count: 8),
            "HostPrivateKey": Data(repeating: 2, count: 8),
            "DeviceCertificate": Data(repeating: 3, count: 8),
            "SystemBUID": "test-system-buid",
            "HostID": "test-host-id",
            "RootCertificate": Data(repeating: 4, count: 8),
            "EscrowBag": Data(repeating: 5, count: 8),
        ]
        for key in missing { record.removeValue(forKey: key) }
        for key in empty {
            if key == "SystemBUID" {
                record[key] = ""
            } else {
                record[key] = Data()
            }
        }
        return try PropertyListSerialization.data(
            fromPropertyList: record, format: .xml, options: 0)
    }

    // MARK: - Wallet network and card id

    func testNetworkDetectionFromAID() {
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("A0000000031010"), .visa)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("a0000000041010"), .mastercard)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("A00000002501"), .amex)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("A0000003330101"), .unionPay)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("A000000152"), .discover)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("A0000000651010"), .jcb)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID("A000000099"), .unknown)
        XCTAssertEqual(W10AirCard.WalletCardNetwork.fromAID(""), .unknown)
    }

    func testCleanCardID() {
        XCTAssertEqual(W10AirCard.cleanCardID("0123456789ABCDEF0123"), "0123456789ABCDEF0123")
        XCTAssertEqual(W10AirCard.cleanCardID("card.pkpass"), nil)
        XCTAssertEqual(
            W10AirCard.cleanCardID("0123456789ABCDEF0123.pkpass"), "0123456789ABCDEF0123")
        XCTAssertNil(W10AirCard.cleanCardID("550E8400-E29B-41D4-A716-446655440000"))
        XCTAssertNil(W10AirCard.cleanCardID("short"))
        XCTAssertNil(W10AirCard.cleanCardID("0123456789ABCDEF0123/x"))
    }

    func testNicknameValidation() {
        XCTAssertTrue(W10AirCard.isValidNickname("My Card"))
        XCTAssertTrue(W10AirCard.isValidNickname(String(repeating: "x", count: 40)))
        XCTAssertFalse(W10AirCard.isValidNickname(""))
        XCTAssertFalse(W10AirCard.isValidNickname("   "))
        XCTAssertFalse(W10AirCard.isValidNickname(String(repeating: "x", count: 41)))
    }

    // MARK: - Card artwork

    func testCardScales() {
        XCTAssertEqual(W10AirCard.CardScale.threeX.size, CGSize(width: 1536, height: 969))
        XCTAssertEqual(W10AirCard.CardScale.twoX.size, CGSize(width: 1024, height: 646))
        XCTAssertEqual(W10AirCard.CardScale.threeX.fileName, "cardBackgroundCombined@3x.png")
        XCTAssertEqual(W10AirCard.CardScale.twoX.fileName, "cardBackgroundCombined@2x.png")
    }

    func testRenderCardArtworkSizes() {
        let image = testImage()
        XCTAssertEqual(
            W10AirCard.renderCardArtwork(image, scale: .threeX).size,
            CGSize(width: 1536, height: 969))
        XCTAssertEqual(
            W10AirCard.renderCardArtwork(image, scale: .twoX).size,
            CGSize(width: 1024, height: 646))
    }

    func testExportWalletSkinRoundTrip() throws {
        let original = pngData()
        let source = testImage(color: .blue, size: CGSize(width: 200, height: 120))
        let zip = try W10AirCard.exportWalletSkin(
            source: source, original: original, nickname: "Trip Card",
            network: .visa)
        let dir = try unzip(zip)
        let fm = FileManager.default
        let threeX = try Data(contentsOf: dir.appendingPathComponent("cardBackgroundCombined@3x.png"))
        XCTAssertTrue(DialerSkin.isValidPNGData(threeX))
        XCTAssertEqual(UIImage(data: threeX)?.size, CGSize(width: 1536, height: 969))
        let twoX = try Data(contentsOf: dir.appendingPathComponent("cardBackgroundCombined@2x.png"))
        XCTAssertEqual(UIImage(data: twoX)?.size, CGSize(width: 1024, height: 646))
        XCTAssertEqual(
            try Data(contentsOf: dir.appendingPathComponent("original.png")), original)
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("cardBackgroundCombined.pdf").path))
        let summary = try JSONSerialization.jsonObject(
            with: Data(contentsOf: dir.appendingPathComponent("card.json")))
            as? [String: Any]
        XCTAssertEqual(summary?["nickname"] as? String, "Trip Card")
        XCTAssertEqual(summary?["network"] as? String, "Visa")
    }

    // MARK: - Keypad layout and slicing

    func testKeypadLayoutButtons() {
        let buttons = W10AirCard.KeypadLayout.allButtons
        XCTAssertEqual(buttons.count, 10)
        XCTAssertEqual(Set(buttons.map(\.digit)),
                       Set(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]))
        let zero = buttons.first { $0.digit == "0" }
        XCTAssertEqual(zero?.row, 3)
        XCTAssertEqual(zero?.col, 1)
        XCTAssertEqual(zero?.letters, "+")
        XCTAssertEqual(buttons.first { $0.digit == "2" }?.letters, "A B C")
    }

    func testSubtexts() {
        XCTAssertEqual(W10AirCard.KeypadLayout.subtext(for: "2", language: .en), "A B C")
        XCTAssertEqual(W10AirCard.KeypadLayout.subtext(for: "0", language: .en), "+")
        XCTAssertEqual(W10AirCard.KeypadLayout.subtext(for: "1", language: .en), "")
        XCTAssertEqual(W10AirCard.KeypadLayout.subtext(for: "2", language: .ru), "А Б В Г")
        XCTAssertEqual(W10AirCard.KeypadLayout.subtext(for: "4", language: .uk), "І Ї Й К")
        XCTAssertEqual(W10AirCard.KeypadLayout.subtext(for: "9", language: .uk), "Ю Я")
    }

    func testSlicePosterTileSizes() {
        let image = testImage(color: .green, size: CGSize(width: 915, height: 1148))
        let poster = W10AirCard.slicePoster(image, circles: false)
        XCTAssertEqual(poster.count, 10)
        XCTAssertEqual(poster["1"]?.size, CGSize(width: 305, height: 287))
        XCTAssertEqual(poster["0"]?.size, CGSize(width: 915, height: 287))
        let circles = W10AirCard.slicePoster(image, circles: true)
        XCTAssertEqual(circles.count, 10)
        XCTAssertEqual(circles["1"]?.size, CGSize(width: 225, height: 225))
        XCTAssertEqual(circles["0"]?.size, CGSize(width: 225, height: 225))
    }

    func testPreviewKeypadSize() {
        let image = testImage(color: .green, size: CGSize(width: 915, height: 1148))
        let tiles = W10AirCard.slicePoster(image, circles: false)
        XCTAssertEqual(
            W10AirCard.previewKeypad(tiles: tiles, circles: false)?.size,
            CGSize(width: 915, height: 1148))
        XCTAssertNil(W10AirCard.previewKeypad(tiles: [:], circles: false))
    }

    func testNormalizeDownsamples() {
        let huge = testImage(size: CGSize(width: 4000, height: 4000))
        let normalized = W10AirCard.normalize(huge, maxDimension: 2048)
        XCTAssertEqual(normalized.size, CGSize(width: 2048, height: 2048))
        let small = testImage(size: CGSize(width: 100, height: 50))
        XCTAssertEqual(W10AirCard.normalize(small, maxDimension: 2048).size, small.size)
    }

    // MARK: - .passthm

    private func tenKeys() -> [String: Data] {
        var keys: [String: Data] = [:]
        for digit in ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"] {
            keys[digit] = pngData()
        }
        return keys
    }

    func testBuildPassthmEntryNames() throws {
        let zip = try W10AirCard.buildPassthm(keys: tenKeys(), language: .en)
        let names = try zipEntryNames(zip)
        XCTAssertTrue(names.contains("TelephonyUI-10/_big"))
        XCTAssertTrue(names.contains("TelephonyUI-10/en-2-A B C--white.png"))
        XCTAssertTrue(names.contains("TelephonyUI-10/en-2-A B C--white-bold.png"))
        XCTAssertTrue(names.contains("TelephonyUI-10/other-0---white.png"))
        XCTAssertFalse(names.contains(where: { $0.hasPrefix("TelephonyUI-9/") }))
        XCTAssertFalse(names.contains(where: { $0.hasPrefix("TelephonyUI-8/") }))
    }

    func testPassthmRoundTrip() throws {
        let zip = try W10AirCard.buildPassthm(keys: tenKeys(), language: .ru)
        let zipURL = tempURL(name: "theme.passthm")
        try zip.write(to: zipURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: zipURL) }
        let imported = try W10AirCard.inspectPassthm(at: zipURL)
        XCTAssertEqual(imported.keys.count, 10)
        XCTAssertTrue(imported.keys["2"] != nil)
        XCTAssertTrue(imported.languages.contains("ru"))
        XCTAssertTrue(imported.languages.contains("other"))
        XCTAssertEqual(imported.versions, ["TelephonyUI-10"])
        XCTAssertGreaterThanOrEqual(imported.fileCount, 10)
    }

    func testExtractDigit() {
        XCTAssertEqual(W10AirCard.extractDigit(from: "en-2-A B C--white.png"), "2")
        XCTAssertEqual(W10AirCard.extractDigit(from: "uk-9-Ю Я--white-bold.png"), "9")
        XCTAssertEqual(W10AirCard.extractDigit(from: "other-0---white.png"), "0")
        XCTAssertEqual(W10AirCard.extractDigit(from: "key-5.png"), "5")
        XCTAssertNil(W10AirCard.extractDigit(from: "nondigit.png"))
    }

    func testInspectPassthmRejectsTraversal() throws {
        let zip = rawStoredZip(entries: [
            ("TelephonyUI-10/en-1---white.png", pngData()),
            ("../evil.png", pngData()),
        ])
        let zipURL = tempURL(name: "evil.passthm")
        try zip.write(to: zipURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: zipURL) }
        XCTAssertThrowsError(try W10AirCard.inspectPassthm(at: zipURL)) { error in
            XCTAssertTrue("\(error)".contains("illegal path"))
        }
    }

    func testInspectPassthmRejectsEmptyArchive() throws {
        let zip = try W10AirCard.zipData(entries: [("README.txt", Data("hello".utf8))])
        let zipURL = tempURL(name: "empty.passthm")
        try zip.write(to: zipURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: zipURL) }
        XCTAssertThrowsError(try W10AirCard.inspectPassthm(at: zipURL))
    }

    func testInspectPassthmRejectsNonZip() throws {
        let zipURL = tempURL(name: "notzip.passthm")
        try Data("not a zip".utf8).write(to: zipURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: zipURL) }
        XCTAssertThrowsError(try W10AirCard.inspectPassthm(at: zipURL))
    }

    // MARK: - Pairing files

    func testPairingValidationValid() throws {
        let data = try pairingPlistData()
        let url = tempURL(name: "pair.mobiledevicepairing")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let report = try W10AirCard.validatePairingFile(at: url)
        XCTAssertTrue(report.isStructurallyValid)
        XCTAssertEqual(report.hostID, "test-host-id")
        XCTAssertEqual(report.systemBUID, "test-system-buid")
        XCTAssertTrue(report.hasEscrowBag)
        XCTAssertTrue(report.missingKeys.isEmpty)
    }

    func testPairingValidationMissingKeys() throws {
        let data = try pairingPlistData(missing: ["HostPrivateKey", "SystemBUID"])
        let url = tempURL(name: "pair.plist")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let report = try W10AirCard.validatePairingFile(at: url)
        XCTAssertFalse(report.isStructurallyValid)
        XCTAssertEqual(report.missingKeys, ["HostPrivateKey", "SystemBUID"])
    }

    func testPairingValidationRejectsEmptyValues() throws {
        let data = try pairingPlistData(empty: ["HostCertificate"])
        let url = tempURL(name: "pair.mobilepair")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let report = try W10AirCard.validatePairingFile(at: url)
        XCTAssertFalse(report.isStructurallyValid)
        XCTAssertEqual(report.missingKeys, ["HostCertificate"])
    }

    func testPairingValidationRejectsNonPlist() throws {
        let url = tempURL(name: "pair.plist")
        try Data("hello".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try W10AirCard.validatePairingFile(at: url))
    }

    func testPairingValidationRejectsWrongExtension() throws {
        let data = try pairingPlistData()
        let url = tempURL(name: "pair.txt")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try W10AirCard.validatePairingFile(at: url))
    }
}
