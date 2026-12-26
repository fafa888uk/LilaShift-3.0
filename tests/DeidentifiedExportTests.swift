// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// De-identified export (Stage 6, audit R-3; allowlist rewrite
/// for LS-AUDIT-0001): the report is allowlist-first — only
/// known, non-identifying diagnostic fields survive the round
/// trip, identity keys are removed at every depth, unknown
/// fields are dropped by default, and a non-dictionary plist
/// is refused.
final class DeidentifiedExportTests: XCTestCase {
    private func plistData(_ dict: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private func decoded(_ data: Data) throws -> [String: Any] {
        guard let dict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            XCTFail("Expected a dictionary plist")
            return [:]
        }
        return dict
    }

    func testStripsObfuscatedIdentityKeys() throws {
        let input = try plistData([
            "re6Zb+zwFKJNlkQTUeT+/w": "00008150-000C0C5A14D2401C",
            "VasUgeSzVyHdB27g2XpN0g": "F17LXXXXXX",
            "TF31PAB6aO8KAbPyNKSxKA": "T8030",
            "h63QSdBCiT/z0WU6rdQv6Q": "LL",
            "+3Uf0Pm5F8Xy7Onyvko0vA": "iPhone",
            "someOtherKey": "kept",
        ])
        let stripped = try DeidentifiedExport.strip(input)
        // LS-AUDIT-0001 contract change: an unknown key is no
        // longer passed through — it is dropped and reported.
        XCTAssertEqual(Set(stripped.removed), [
            "re6Zb+zwFKJNlkQTUeT+/w", "VasUgeSzVyHdB27g2XpN0g", "TF31PAB6aO8KAbPyNKSxKA",
            "someOtherKey",
        ])
        let dict = try decoded(stripped.data)
        XCTAssertNil(dict["re6Zb+zwFKJNlkQTUeT+/w"])
        XCTAssertNil(dict["VasUgeSzVyHdB27g2XpN0g"])
        XCTAssertNil(dict["TF31PAB6aO8KAbPyNKSxKA"])
        XCTAssertEqual(dict["h63QSdBCiT/z0WU6rdQv6Q"] as? String, "LL")
        XCTAssertEqual(dict["+3Uf0Pm5F8Xy7Onyvko0vA"] as? String, "iPhone")
        XCTAssertNil(dict["someOtherKey"])
    }

    func testStripsReadableIdentityNames() throws {
        let input = try plistData([
            "UniqueDeviceID": "00008150-000C0C5A14D2401C",
            "SerialNumber": "F17LXXXXXX",
            "UniqueChipID": "T8030",
            "RegionCode": "LL",
        ])
        let stripped = try DeidentifiedExport.strip(input)
        XCTAssertEqual(Set(stripped.removed), ["UniqueDeviceID", "SerialNumber", "UniqueChipID"])
        let dict = try decoded(stripped.data)
        XCTAssertNil(dict["UniqueDeviceID"])
        XCTAssertNil(dict["SerialNumber"])
        XCTAssertNil(dict["UniqueChipID"])
        XCTAssertEqual(dict["RegionCode"] as? String, "LL")
    }

    func testNoIdentityKeysMeansNothingRemoved() throws {
        let input = try plistData(["h63QSdBCiT/z0WU6rdQv6Q": "LL"])
        let stripped = try DeidentifiedExport.strip(input)
        XCTAssertTrue(stripped.removed.isEmpty)
        let dict = try decoded(stripped.data)
        XCTAssertEqual(dict["h63QSdBCiT/z0WU6rdQv6Q"] as? String, "LL")
    }

    func testThrowsForNonDictionaryPlist() throws {
        let arrayPlist = try PropertyListSerialization.data(
            fromPropertyList: ["a", "b"], format: .binary, options: 0)
        XCTAssertThrowsError(try DeidentifiedExport.strip(arrayPlist)) { error in
            XCTAssertEqual(error as? DeidentifiedExportError, .notADictionaryPlist)
        }
    }

    func testDeidentifiedFileName() {
        XCTAssertTrue(DeidentifiedExport.fileName.hasSuffix("-deidentified.plist"))
        XCTAssertNotEqual(DeidentifiedExport.fileName, "MobileGestalt-LilaShift.plist")
    }
}

/// LS-AUDIT-0001 regression coverage for the allowlist rewrite.
/// The old denylist passed everything except three top-level
/// keys; every test in this class describes data the old
/// implementation leaked into the shared file (identity values
/// nested in arrays and deep dictionaries, unknown fields,
/// Data blobs, known-but-identifying fields) or a fail-closed
/// behaviour the rewrite must keep.
final class DeidentifiedExportAllowlistTests: XCTestCase {
    private let regionCode = "h63QSdBCiT/z0WU6rdQv6Q"
    private let deviceClass = "+3Uf0Pm5F8Xy7Onyvko0vA"
    private let productType = "h9jDsbgj7xIVeIQ8S3/X3Q"
    private let udidKey = "re6Zb+zwFKJNlkQTUeT+/w"
    private let udid = "00008150-000C0C5A14D2401C"
    private let screenSerialKey = "0D3qCmmfJ/i1mpmjOsV7EA"
    private let deviceNameKey = "+VIu65zA5EW4ztayJXvOUg"

    private func plistData(_ dict: [String: Any], format: PropertyListSerialization.PropertyListFormat = .binary) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)
    }

    private func decoded(_ data: Data) throws -> [String: Any] {
        guard let dict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            XCTFail("Expected a dictionary plist")
            return [:]
        }
        return dict
    }

    func testIdentityInsideArrayOfDictionariesIsRemoved() throws {
        let input = try plistData([
            "CacheExtra": [
                deviceClass: [
                    [udidKey: udid, regionCode: "LL"],
                    [regionCode: "CH"],
                ],
            ],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        let extra = try XCTUnwrap(try decoded(stripped.data)["CacheExtra"] as? [String: Any])
        let rows = try XCTUnwrap(extra[deviceClass] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertNil(rows[0][udidKey])
        XCTAssertEqual(rows[0][regionCode] as? String, "LL")
        XCTAssertEqual(rows[1][regionCode] as? String, "CH")
        XCTAssertTrue(stripped.removed.contains(udidKey))
    }

    func testIdentityDeepInsideCacheExtraIsRemoved() throws {
        let input = try plistData([
            "CacheExtra": [
                productType: [
                    regionCode: "LL",
                    udidKey: udid,
                ],
            ],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        let extra = try XCTUnwrap(try decoded(stripped.data)["CacheExtra"] as? [String: Any])
        let nested = try XCTUnwrap(extra[productType] as? [String: Any])
        XCTAssertEqual(nested[regionCode] as? String, "LL")
        XCTAssertNil(nested[udidKey])
        XCTAssertTrue(stripped.removed.contains(udidKey))
    }

    func testUnknownKeysAreDroppedAtEveryLevel() throws {
        let input = try plistData([
            "zzzUnknown": "top",
            "CacheExtra": [
                "synthetic": "middle",
                productType: [
                    "innerUnknown": "deep",
                    regionCode: "LL",
                ],
            ],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        let root = try decoded(stripped.data)
        XCTAssertNil(root["zzzUnknown"])
        let extra = try XCTUnwrap(root["CacheExtra"] as? [String: Any])
        XCTAssertNil(extra["synthetic"])
        let nested = try XCTUnwrap(extra[productType] as? [String: Any])
        XCTAssertNil(nested["innerUnknown"])
        XCTAssertEqual(nested[regionCode] as? String, "LL")
        XCTAssertTrue(Set(stripped.removed).isSuperset(of: ["zzzUnknown", "synthetic", "innerUnknown"]))
    }

    func testDataValuesNeverReachTheReport() throws {
        let input = try plistData([
            "CacheData": Data([1, 2, 3]),
            "CacheExtra": [
                regionCode: Data([9, 9, 9]),
                deviceClass: "iPhone",
            ],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        let root = try decoded(stripped.data)
        XCTAssertNil(root["CacheData"])
        let extra = try XCTUnwrap(root["CacheExtra"] as? [String: Any])
        XCTAssertNil(extra[regionCode])
        XCTAssertEqual(extra[deviceClass] as? String, "iPhone")
        XCTAssertTrue(stripped.removed.contains(regionCode))
    }

    func testKnownButIdentifyingFieldsAreDropped() throws {
        let input = try plistData([
            "CacheExtra": [
                screenSerialKey: "C39XXXXXXXXX",
                deviceNameKey: "A Phone",
                regionCode: "LL",
            ],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        let extra = try XCTUnwrap(try decoded(stripped.data)["CacheExtra"] as? [String: Any])
        XCTAssertNil(extra[screenSerialKey])
        XCTAssertNil(extra[deviceNameKey])
        XCTAssertEqual(extra[regionCode] as? String, "LL")
        XCTAssertTrue(Set(stripped.removed).isSuperset(of: [screenSerialKey, deviceNameKey]))
    }

    func testStructuralKeysAreClassified() throws {
        let input = try plistData([
            "CacheVersion": 3,
            "CacheUUID": "12345678-1234-1234-1234-1234567890AB",
            "CacheData": Data([4, 5, 6]),
            "CacheExtra": [regionCode: "LL"],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        let root = try decoded(stripped.data)
        XCTAssertEqual(root["CacheVersion"] as? Int, 3)
        XCTAssertNil(root["CacheUUID"])
        XCTAssertNil(root["CacheData"])
        XCTAssertEqual(root[DeidentifiedExport.markerKey] as? Bool, true)
    }

    func testIdentityValueRepeatedUnderAllowedKeyFailsClosed() throws {
        // The filter keeps the allowed field; the independent
        // verification must notice the identity value in the
        // finished bytes and refuse the share entirely.
        let input = try plistData([
            udidKey: udid,
            productType: udid,
        ])
        XCTAssertThrowsError(try DeidentifiedExport.strip(input)) { error in
            XCTAssertEqual(error as? DeidentifiedExportError, .verificationFailed)
        }
    }

    func testExcessivelyDeepInputFailsSafely() throws {
        var nested: [String: Any] = [regionCode: "LL"]
        for _ in 0..<40 {
            nested = ["CacheExtra": nested]
        }
        let input = try plistData(nested)
        XCTAssertThrowsError(try DeidentifiedExport.strip(input)) { error in
            XCTAssertEqual(error as? DeidentifiedExportError, .nestingTooDeep)
        }
    }

    func testTooManyNodesFailsSafely() throws {
        var wide: [String: Any] = [:]
        for index in 0..<5000 {
            wide["key\(index)"] = index
        }
        let input = try plistData(wide)
        XCTAssertThrowsError(try DeidentifiedExport.strip(input)) { error in
            XCTAssertEqual(error as? DeidentifiedExportError, .tooManyNodes)
        }
    }

    func testOversizedInputFailsSafely() throws {
        let input = Data(repeating: 0, count: DeidentifiedExport.maximumInputBytes + 1)
        XCTAssertThrowsError(try DeidentifiedExport.strip(input)) { error in
            XCTAssertEqual(error as? DeidentifiedExportError, .inputTooLarge)
        }
    }

    func testXMLInputIsFilteredTheSameWay() throws {
        let input = try plistData([
            "CacheExtra": [
                udidKey: udid,
                regionCode: "LL",
            ],
        ], format: .xml)
        let stripped = try DeidentifiedExport.strip(input)
        let extra = try XCTUnwrap(try decoded(stripped.data)["CacheExtra"] as? [String: Any])
        XCTAssertNil(extra[udidKey])
        XCTAssertEqual(extra[regionCode] as? String, "LL")
    }

    func testVerifyPublicReportRejectsPlantedIdentityKey() throws {
        let planted = try plistData([
            regionCode: "LL",
            udidKey: udid,
        ])
        XCTAssertThrowsError(try DeidentifiedExport.verifyPublicReport(planted, forbiddenValues: [])) { error in
            XCTAssertEqual(error as? DeidentifiedExportError, .verificationFailed)
        }
    }

    func testVerifyPublicReportAcceptsACleanReport() throws {
        let input = try plistData([
            "CacheExtra": [regionCode: "LL", deviceClass: "iPhone"],
        ])
        let stripped = try DeidentifiedExport.strip(input)
        XCTAssertNoThrow(try DeidentifiedExport.verifyPublicReport(stripped.data, forbiddenValues: []))
    }

    func testStripIsRepeatableAndLeavesInputAlone() throws {
        let input = try plistData([
            udidKey: udid,
            "CacheExtra": [regionCode: "LL"],
        ])
        let first = try DeidentifiedExport.strip(input)
        let second = try DeidentifiedExport.strip(input)
        XCTAssertEqual(first.data, second.data)
        XCTAssertEqual(first.removed, second.removed)
        // The parsed input still holds its identity key: the
        // filter builds a new graph instead of mutating.
        XCTAssertEqual(try decoded(input)[udidKey] as? String, udid)
    }

    func testPlainNameClassification() {
        XCTAssertTrue(DeidentifiedExport.isSensitivePlainName("ScreenSerialNumber"))
        XCTAssertTrue(DeidentifiedExport.isSensitivePlainName("UniqueChipID"))
        XCTAssertTrue(DeidentifiedExport.isSensitivePlainName("device-name-localized"))
        XCTAssertFalse(DeidentifiedExport.isSensitivePlainName("DeviceClass"))
        XCTAssertFalse(DeidentifiedExport.isSensitivePlainName("RegionCode"))
        XCTAssertFalse(DeidentifiedExport.isSensitivePlainName("HWModelStr"))
        XCTAssertTrue(DeidentifiedExport.isAllowedKey(regionCode))
        XCTAssertTrue(DeidentifiedExport.isAllowedKey("CacheExtra"))
        XCTAssertFalse(DeidentifiedExport.isAllowedKey(udidKey))
        XCTAssertFalse(DeidentifiedExport.isAllowedKey(screenSerialKey))
        XCTAssertFalse(DeidentifiedExport.isAllowedKey("someOtherKey"))
    }
}
