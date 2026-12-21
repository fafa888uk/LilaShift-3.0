// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import SigningEngine

final class EnhancementTests: XCTestCase {
    private let team = "TEAM123456"

    /// Minimal PNG header: signature + IHDR with the given
    /// size. The enhancement code reads dimensions from the
    /// header and never decodes the image.
    private func fakePNG(width: Int, height: Int) -> Data {
        var data = Data([137, 80, 78, 71, 13, 10, 26, 10])
        data.append(contentsOf: [0, 0, 0, 13])
        data.append(Data("IHDR".utf8))
        for value in [width, height] {
            data.append(contentsOf: [
                UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff),
                UInt8((value >> 8) & 0xff), UInt8(value & 0xff)])
        }
        data.append(contentsOf: [8, 6, 0, 0, 0, 0, 0, 0, 0])
        return data
    }

    private func baseInfo() -> [String: Any] {
        ["CFBundleIdentifier": "example.app",
         "CFBundleExecutable": "Example",
         "CFBundleDisplayName": "Example",
         "CFBundleShortVersionString": "1.0",
         "CFBundleVersion": "1",
         "ExistingFlag": false,
         "ExistingCount": 3]
    }

    func test120HzAndRenamePreviewAndApply() throws {
        let enhancements = SigningEnhancements(
            enable120Hz: true, displayName: "新名字")
        let preview = try enhancements.preview(infoPlist: baseInfo())
        XCTAssertEqual(preview.map(\.key).sorted(),
                       ["CADisableMinimumFrameDurationOnPhone",
                        "CFBundleDisplayName"])
        let applied = try enhancements.applied(toInfoPlist: baseInfo())
        XCTAssertEqual(
            applied.info["CADisableMinimumFrameDurationOnPhone"] as? Bool,
            true)
        XCTAssertEqual(applied.info["CFBundleDisplayName"] as? String, "新名字")
        // Preview and apply describe the same change set.
        XCTAssertEqual(applied.changes, preview)
    }

    func testPlistEditsSetDeleteAndToggleWins() throws {
        let enhancements = SigningEnhancements(
            enable120Hz: true,
            plistEdits: [
                SigningPlistEdit(key: "ExistingFlag", value: .bool(true)),
                SigningPlistEdit(key: "ExistingCount", value: nil),
                SigningPlistEdit(key: "NewKey", value: .stringArray(["a", "b"])),
                // The named toggle wins over an edit of its key.
                SigningPlistEdit(
                    key: "CADisableMinimumFrameDurationOnPhone",
                    value: .bool(false))
            ])
        let applied = try enhancements.applied(toInfoPlist: baseInfo())
        XCTAssertEqual(applied.info["ExistingFlag"] as? Bool, true)
        XCTAssertNil(applied.info["ExistingCount"])
        XCTAssertEqual(applied.info["NewKey"] as? [String], ["a", "b"])
        XCTAssertEqual(
            applied.info["CADisableMinimumFrameDurationOnPhone"] as? Bool,
            true)
        let deletion = applied.changes.first { $0.key == "ExistingCount" }
        XCTAssertEqual(deletion?.before, "3")
        XCTAssertNil(deletion?.after)
    }

    func testProtectedDuplicateAndInvalidKeysFail() {
        for key in ["CFBundleIdentifier", "CFBundleExecutable",
                    "CFBundlePackageType"] {
            XCTAssertThrowsError(try SigningEnhancements(plistEdits: [
                SigningPlistEdit(key: key, value: .string("x"))
            ]).validate()) { error in
                XCTAssertEqual(error as? SigningEnhancementError,
                               .protectedKey(key))
            }
        }
        XCTAssertThrowsError(try SigningEnhancements(plistEdits: [
            SigningPlistEdit(key: "A", value: .int(1)),
            SigningPlistEdit(key: "A", value: .int(2))
        ]).validate()) { error in
            XCTAssertEqual(error as? SigningEnhancementError,
                           .duplicateKey("A"))
        }
        for key in ["", "a/b", " padded "] {
            XCTAssertThrowsError(try SigningEnhancements(plistEdits: [
                SigningPlistEdit(key: key, value: .int(1))
            ]).validate())
        }
    }

    func testValueParsingChecksFormat() throws {
        XCTAssertEqual(try SigningPlistValue.parse("true", kind: .bool, key: "K"),
                       .bool(true))
        XCTAssertEqual(try SigningPlistValue.parse("42", kind: .int, key: "K"),
                       .int(42))
        XCTAssertEqual(try SigningPlistValue.parse("1.5", kind: .double, key: "K"),
                       .double(1.5))
        XCTAssertEqual(
            try SigningPlistValue.parse("a\n b \n\nc", kind: .stringArray, key: "K"),
            .stringArray(["a", "b", "c"]))
        XCTAssertThrowsError(
            try SigningPlistValue.parse("maybe", kind: .bool, key: "K"))
        XCTAssertThrowsError(
            try SigningPlistValue.parse("1.5", kind: .int, key: "K"))
        XCTAssertThrowsError(
            try SigningPlistValue.parse("nan", kind: .double, key: "K"))
    }

    func testPlistValueRoundTripsThroughPlist() throws {
        // Bool and int must not blur through NSNumber bridging.
        let values: [SigningPlistValue] = [
            .string("x"), .bool(true), .bool(false), .int(1), .int(0),
            .double(2.5), .stringArray(["a"])
        ]
        for value in values {
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["K": value.plistObject],
                format: .binary, options: 0)
            let read = try PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: Any]
            XCTAssertEqual(
                SigningPlistValue(plistObject: read?["K"] as Any), value)
        }
        XCTAssertNil(SigningPlistValue(plistObject: ["nested": 1]))
    }

    func testDisplayNameAndIconValidation() {
        XCTAssertThrowsError(
            try SigningEnhancements(displayName: "  ").validate())
        XCTAssertThrowsError(try SigningEnhancements(
            displayName: String(repeating: "长", count: 61)).validate())
        XCTAssertNoThrow(
            try SigningEnhancements(displayName: "好名字").validate())
        XCTAssertNoThrow(try SigningEnhancements(
            iconPNG: fakePNG(width: 512, height: 512)).validate())
        XCTAssertThrowsError(try SigningEnhancements(
            iconPNG: fakePNG(width: 512, height: 256)).validate()) { error in
            XCTAssertEqual(error as? SigningEnhancementError,
                           .invalidIcon(reason: "notSquare"))
        }
        XCTAssertThrowsError(try SigningEnhancements(
            iconPNG: Data("not a png at all........".utf8)).validate()) { error in
            XCTAssertEqual(error as? SigningEnhancementError,
                           .invalidIcon(reason: "notPNG"))
        }
        XCTAssertThrowsError(try SigningEnhancements(
            iconPNG: fakePNG(width: 60, height: 60)).validate())
    }

    func testIconRewriteRemovesAssetCatalogName() throws {
        var info = baseInfo()
        info["CFBundleIcons"] = ["CFBundlePrimaryIcon": [
            "CFBundleIconName": "AppIcon",
            "CFBundleIconFiles": ["Old60x60"]]]
        let applied = try SigningEnhancements(
            iconPNG: fakePNG(width: 1024, height: 1024))
            .applied(toInfoPlist: info)
        let icons = applied.info["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        XCTAssertNil(primary?["CFBundleIconName"])
        XCTAssertEqual(primary?["CFBundleIconFiles"] as? [String],
                       ["LilaShiftSignIcon60x60", "LilaShiftSignIcon76x76"])
    }

    private func allowed(memory: Bool, extended: Bool = false)
        -> [String: Any] {
        var values: [String: Any] = [
            "application-identifier": team + ".example.app",
            "com.apple.developer.team-identifier": team]
        if memory {
            values[SigningEnhancements.increasedMemoryKey] = true
        }
        if extended {
            values[SigningEnhancements.extendedVirtualAddressingKey] = true
        }
        return values
    }

    func testMemoryInjectedOnlyWhenGranted() throws {
        let enhancements = SigningEnhancements(increasedMemory: true)
        let granted = try SigningPolicy.entitlements(
            allowed: allowed(memory: true, extended: true),
            team: team, id: "example.app", enhancements: enhancements)
        XCTAssertEqual(
            granted[SigningEnhancements.increasedMemoryKey] as? Bool, true)
        XCTAssertEqual(
            granted[SigningEnhancements.extendedVirtualAddressingKey] as? Bool,
            true)
        // Extended addressing is a companion, not a requirement.
        let memoryOnly = try SigningPolicy.entitlements(
            allowed: allowed(memory: true),
            team: team, id: "example.app", enhancements: enhancements)
        XCTAssertEqual(
            memoryOnly[SigningEnhancements.increasedMemoryKey] as? Bool, true)
        XCTAssertNil(
            memoryOnly[SigningEnhancements.extendedVirtualAddressingKey])
        // No grant: explicit failure, never a silent skip.
        XCTAssertThrowsError(try SigningPolicy.entitlements(
            allowed: allowed(memory: false),
            team: team, id: "example.app",
            enhancements: enhancements)) { error in
            XCTAssertEqual(error as? SigningEnhancementError,
                           .memoryLimitNotGranted)
        }
        // Not requested: nothing injected even when granted.
        let plain = try SigningPolicy.entitlements(
            allowed: allowed(memory: true), team: team, id: "example.app")
        XCTAssertNil(plain[SigningEnhancements.increasedMemoryKey])
    }

    func testApplyToAppWritesIconAndStripsLocalizedName() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let app = root.appendingPathComponent("Example.app", isDirectory: true)
        let lproj = app.appendingPathComponent("zh-Hans.lproj",
                                               isDirectory: true)
        try fm.createDirectory(at: lproj, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try PropertyListSerialization.data(
            fromPropertyList: baseInfo(), format: .binary, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleDisplayName": "旧名字",
                               "Other": "保留"],
            format: .xml, options: 0)
            .write(to: lproj.appendingPathComponent("InfoPlist.strings"))
        let icon = fakePNG(width: 512, height: 512)
        let changes = try SigningEnhancements(
            enable120Hz: true, displayName: "新名字", iconPNG: icon)
            .apply(toAppAt: app)
        XCTAssertFalse(changes.isEmpty)
        let written = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: app.appendingPathComponent("Info.plist")),
            format: nil) as? [String: Any]
        XCTAssertEqual(written?["CFBundleDisplayName"] as? String, "新名字")
        XCTAssertEqual(
            written?["CADisableMinimumFrameDurationOnPhone"] as? Bool, true)
        XCTAssertEqual(
            try Data(contentsOf: app.appendingPathComponent(
                "LilaShiftSignIcon60x60.png")), icon)
        let strings = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: lproj.appendingPathComponent(
                "InfoPlist.strings")), format: nil) as? [String: Any]
        XCTAssertNil(strings?["CFBundleDisplayName"])
        XCTAssertEqual(strings?["Other"] as? String, "保留")
    }

    func testBatchDisplayNameTemplate() throws {
        XCTAssertEqual(
            try SigningEnhancements.batchDisplayName(
                template: "{name} 副本", originalName: "微信", index: 1),
            "微信 副本")
        XCTAssertEqual(
            try SigningEnhancements.batchDisplayName(
                template: "统一名 {n}", originalName: "微信", index: 3),
            "统一名 3")
        XCTAssertEqual(
            try SigningEnhancements.batchDisplayName(
                template: "全都一样", originalName: "微信", index: 2),
            "全都一样")
        XCTAssertThrowsError(try SigningEnhancements.batchDisplayName(
            template: "  ", originalName: "微信", index: 1))
    }

    func testEmptyEnhancementsChangeNothing() throws {
        XCTAssertTrue(SigningEnhancements.none.isEmpty)
        let applied = try SigningEnhancements.none
            .applied(toInfoPlist: baseInfo())
        XCTAssertTrue(applied.changes.isEmpty)
        XCTAssertEqual(applied.info["CFBundleDisplayName"] as? String,
                       "Example")
    }
}
