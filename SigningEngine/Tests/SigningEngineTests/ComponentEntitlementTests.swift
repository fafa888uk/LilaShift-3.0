// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import SigningEngine

final class ComponentEntitlementTests: XCTestCase {
    private func words(_ values: [UInt32], little: Bool = false) -> Data {
        var result = Data()
        for value in values {
            var encoded = little ? value.littleEndian : value.bigEndian
            withUnsafeBytes(of: &encoded) { result.append(contentsOf: $0) }
        }
        return result
    }

    private func slice(_ flag: Bool, slot: UInt32 = 5) throws -> Data {
        let payload = try PropertyListSerialization.data(fromPropertyList: ["future": flag],
                                                          format: .xml, options: 0)
        let size = UInt32(28 + payload.count)
        var bytes = words([0xfeedfacf, 0, 0, 2, 1, 16, 0, 0, 0x1d, 16, 48, size], little: true)
        bytes.append(words([0xfade0cc0, size, 1, slot, 20, 0xfade7171, size - 20]))
        bytes.append(payload)
        return bytes
    }

    func testReadsEverySliceAndRejectsDisagreement() throws {
        let first = try slice(true)
        let count = UInt32(first.count)
        func fat(_ second: Data) -> Data {
            words([0xcafebabe, 2, 0, 0, 48, count, 0, 0, 0, 48 + count, UInt32(second.count), 0])
                + first + second
        }
        XCTAssertEqual(try ComponentEntitlements.decode(fat(first))["future"] as? Bool, true)
        XCTAssertThrowsError(try ComponentEntitlements.decode(fat(slice(false))))
    }

    func testTruncatedOrDEROnlyIsNotEmpty() throws {
        let valid = try slice(true)
        for n in 0..<valid.count {
            XCTAssertThrowsError(try ComponentEntitlements.decode(Data(valid.prefix(n))))
        }
        XCTAssertThrowsError(try ComponentEntitlements.decode(slice(true, slot: 7)))
    }

    func testValueTypeAndWildcardScope() {
        XCTAssertTrue(EntitlementMatch.permits(["T.a"], grant: ["T.*"], key: "keychain-access-groups"))
        XCTAssertFalse(EntitlementMatch.permits(["T.*"], grant: ["T.*"], key: "keychain-access-groups"))
        XCTAssertFalse(EntitlementMatch.permits(["T.a"], grant: ["T.*"], key: "restricted"))
        XCTAssertFalse(EntitlementMatch.permits(true, grant: 1, key: "restricted"))
        XCTAssertFalse(EntitlementMatch.permits(["a", "b"], grant: ["a"], key: "restricted"))
        XCTAssertTrue(EntitlementMatch.permits(["applinks:example.org"], grant: "*",
                                              key: "com.apple.developer.associated-domains"))
    }
}
