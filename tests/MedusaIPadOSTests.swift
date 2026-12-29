// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import GestaltX

/// Offline tests for the Medusa / iPadOS mode port (GestaltEdit
/// v3.0.4, GPL-3.0 or later): the seven-key CacheExtra write set
/// and the CacheData device-class marker patch — location,
/// guards, atomicity, the validator explanation and the restore
/// round trip. The CacheData fixture is synthetic: a zeroed cache
/// with a planted regex capture at hex offset 1700, which puts
/// the marker's left point at 1633 (byte 816, low nibble) and the
/// right point at 1713 (byte 856, low nibble), both holding the
/// iPhone class character "1" flanked by "0" neighbours.
final class MedusaIPadOSTests: XCTestCase {
    struct Failure: Error { let message: String }

    static func fixture() throws -> GestaltDocument {
        let layout = MobileGestaltCacheLayout.originalProfile
        var cache = Data(count: layout.byteCount)
        cache[816] = 0x01   // left point: hex 1633 = "1"
        cache[850] = 0x12   // capture "1234" at hex 1700..<1704
        cache[851] = 0x34
        cache[856] = 0x01   // right point: hex 1713 = "1"
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cache,
            "CacheExtra": [GestaltKeys.productType: "iPhone18,1", GestaltKeys.regionCode: "CH"],
        ], format: .binary, options: 0))
    }

    static func document(cacheData: Data) throws -> GestaltDocument {
        let layout = MobileGestaltCacheLayout.originalProfile
        return try GestaltDocument(data: PropertyListSerialization.data(fromPropertyList: [
            "CacheVersion": "24C5037i", "CacheUUID": layout.uuid,
            "CacheData": cacheData,
            "CacheExtra": [GestaltKeys.productType: "iPhone18,1", GestaltKeys.regionCode: "CH"],
        ], format: .binary, options: 0))
    }

    func testMarkerLocatesAndPatches() throws {
        let document = try Self.fixture()
        let data = try XCTUnwrap(document.cacheData)
        let marker = try MedusaIPadOS.locate(in: data)
        XCTAssertEqual(marker.hexOffset, 1633)
        XCTAssertEqual(marker.byteOffset, 816)
        XCTAssertFalse(marker.isIPad)

        let patched = try MedusaIPadOS.patched(data)
        XCTAssertEqual(patched.count, data.count)
        XCTAssertEqual(try MedusaIPadOS.locate(in: patched).value, "3")
        // Exactly one byte differs, and only in the marker nibble.
        let changed = zip(data, patched).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        XCTAssertEqual(changed, [816])
        XCTAssertEqual(patched[816], 0x03)
    }

    func testGuardsRejectAtomically() throws {
        let layout = MobileGestaltCacheLayout.originalProfile
        // No capture with three non-zero digits anywhere: not found.
        XCTAssertThrowsError(try MedusaIPadOS.patched(Data(count: layout.byteCount)))
        // Far below the slice start: too short.
        XCTAssertThrowsError(try MedusaIPadOS.patched(Data(count: 100)))
        // A marker point holding an unexpected character: invalid.
        var bad = Data(count: layout.byteCount)
        bad[816] = 0x02
        bad[850] = 0x12
        bad[851] = 0x34
        bad[856] = 0x01
        XCTAssertThrowsError(try MedusaIPadOS.patched(bad))
        // The document entry point leaves the document untouched on failure.
        var document = try Self.document(cacheData: Data(count: layout.byteCount))
        let before = document.cacheData
        XCTAssertThrowsError(try document.applyMedusaIPadOSPatch())
        XCTAssertEqual(document.cacheData, before)
    }

    func testValidatorExplainsMarkerPatchAndNothingElse() throws {
        let original = try Self.fixture()
        var patched = original
        try patched.applyMedusaIPadOSPatch()
        XCTAssertEqual(patched.medusaMarkerValue(), true)
        // The staged patch passes the CacheData write validator.
        try DeviceCacheOptions.validateEdit(from: original, to: patched)
        // The diff explains the marker byte.
        let change = MedusaIPadOS.markerChange(from: original, to: patched)
        XCTAssertEqual(change?.byteOffset, 816)
        XCTAssertEqual(change?.before, false)
        XCTAssertEqual(change?.after, true)
        // Tampering with the marker byte's other nibble is not explained.
        var root = patched.root
        var cache = root["CacheData"] as! Data
        cache[816] = 0x43
        root["CacheData"] = cache
        let tampered = try GestaltDocument(data: PropertyListSerialization.data(
            fromPropertyList: root, format: .binary, options: 0))
        XCTAssertNil(MedusaIPadOS.markerChange(from: original, to: tampered))
        XCTAssertThrowsError(try DeviceCacheOptions.validateEdit(from: original, to: tampered))
    }

    func testRestoreRoundTrip() throws {
        let original = try Self.fixture()
        let record = try MedusaMarkerOriginal(document: original)
        XCTAssertFalse(record.wasIPad)
        XCTAssertEqual(record.byteOffset, 816)

        var patched = original
        try patched.applyMedusaIPadOSPatch()
        XCTAssertEqual(patched.medusaMarkerValue(), true)
        try patched.restoreMedusaMarker(record)
        XCTAssertEqual(patched.medusaMarkerValue(), false)
        XCTAssertEqual(patched.cacheData, original.cacheData)

        // A record from a drifted offset refuses rather than writing blind.
        // The production type exposes init(document:) and Codable, not
        // a memberwise initializer. Exercise the persisted-record path.
        let fixture: [String: Any] = ["layoutUUID": record.layoutUUID,
                                      "byteOffset": record.byteOffset + 8,
                                      "wasIPad": record.wasIPad]
        let bytes = try PropertyListSerialization.data(fromPropertyList: fixture, format: .binary, options: 0)
        let drifted = try PropertyListDecoder().decode(MedusaMarkerOriginal.self, from: bytes)
        XCTAssertEqual(drifted.byteOffset, record.byteOffset + 8)
        var again = original
        XCTAssertThrowsError(try again.restoreMedusaMarker(drifted))
    }

    func testWriteSetMatchesGestaltEdit() throws {
        let capability = try XCTUnwrap(Capability.all.first { $0.id == "stageManager" })
        XCTAssertEqual(capability.keys, MedusaIPadOS.capabilityKeys)
        XCTAssertEqual(capability.keys.count, 7)
        for key in capability.keys {
            XCTAssertEqual(key.count, 22, "Obfuscated keys are 22 characters: \(key)")
            XCTAssertTrue(SecurityEngine.writeAllowlist.contains(key),
                          "Write allowlist covers \(key)")
        }
        XCTAssertEqual(capability.values[MedusaIPadOS.stageManagerKey] as? NSNumber, NSNumber(value: 1))
        XCTAssertEqual(capability.values[MedusaIPadOS.deviceIsIPadKey] as? NSNumber, NSNumber(value: 1))
        XCTAssertEqual(capability.values[MedusaIPadOS.iPadAppsKey] as? [Int], [1, 2])
    }
}
