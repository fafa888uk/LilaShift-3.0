// SPDX-License-Identifier: GPL-3.0-only
// Memory-only fixtures. Never instantiate a live preferences backend.
import Foundation
import XCTest
@testable import GestaltX

final class PreferenceBackupTests: XCTestCase {
    private enum Failure: Error { case read, apply }

    func testReadFailureCannotReplacePriorBackup() throws {
        var prior = try PreferenceBackup(read: { nil })
        try prior.capture(["a"], current: ["a": false], owner: .systemAdjust)
        var bytes = try XCTUnwrap(prior.encoded())
        let before = bytes
        func edit(read: () throws -> Data?) throws {
            var backup = try PreferenceBackup(read: read)
            try backup.capture(["b"], current: ["b": 2], owner: .systemAdjust)
            bytes = try XCTUnwrap(backup.encoded())
        }
        XCTAssertThrowsError(try edit { throw Failure.read })
        XCTAssertThrowsError(try edit { Data("broken".utf8) })
        for invalid in [[String: [Int]](), ["a": [1, 2]]] {
            let data = try PropertyListSerialization.data(fromPropertyList: invalid, format: .binary, options: 0)
            XCTAssertThrowsError(try edit { data })
        }
        XCTAssertEqual(bytes, before)
        let recovered = try PreferenceBackup(read: { bytes })
        XCTAssertEqual(recovered.originals["a"]?.first as? Bool, false)
        XCTAssertNil(recovered.originals["b"])
    }

    func testRestoreUsesFirstValueAndPreservesOtherToolsInEitherOrder() throws {
        for first in [true, false] {
            var backup = try PreferenceBackup(read: { nil })
            try backup.capture(["hud"], current: ["hud": false], owner: .switches)
            try backup.capture(["build", "missing"], current: ["build": 0], owner: .systemAdjust)
            try backup.capture(["build"], current: ["build": 1], owner: .systemAdjust)
            var disk: [String: Any] = ["hud": true, "build": 2, "missing": true, "foreign": 42]
            let apply: ([String: Any?]) -> Void = { changes in
                for (key, value) in changes { disk[key] = value }
            }
            if first {
                XCTAssertTrue(try backup.restore(["build", "missing"], owner: .systemAdjust, apply: apply))
                XCTAssertEqual(disk["hud"] as? Bool, true)
                XCTAssertEqual(Set(backup.originals.keys), ["hud"])
            } else {
                XCTAssertTrue(try backup.restore(["hud"], owner: .switches, apply: apply))
                XCTAssertEqual(disk["build"] as? Int, 2)
                XCTAssertEqual(Set(backup.originals.keys), ["build", "missing"])
            }
            let remaining = try backup.encoded()
            let owners = backup.owners
            backup = try PreferenceBackup(read: { remaining }, owners: owners)
            XCTAssertTrue(try backup.restore(first ? ["hud"] : ["build", "missing"],
                                             owner: first ? .switches : .systemAdjust, apply: apply))
            XCTAssertEqual(disk["hud"] as? Bool, false)
            XCTAssertEqual(disk["build"] as? Int, 0)
            XCTAssertNil(disk["missing"])
            XCTAssertEqual(disk["foreign"] as? Int, 42)
            XCTAssertNil(try backup.encoded())
            XCTAssertTrue(backup.owners.isEmpty)
            XCTAssertFalse(try backup.restore(["hud"], owner: .switches) { _ in XCTFail("empty restore") })
        }
    }

    func testSharedSwitchIsNotOwnedBySecondPage() throws {
        var backup = try PreferenceBackup(read: { nil })
        try backup.capture(["clock"], current: ["clock": true], owner: .switches)
        let bytes = try backup.encoded()
        var next = try PreferenceBackup(read: { bytes }, owners: backup.owners)
        XCTAssertFalse(try next.restore(["clock"], owner: .systemAdjust) { _ in XCTFail("wrong owner") })
        XCTAssertThrowsError(try next.capture(["clock", "other"], current: [:], owner: .systemAdjust))
        XCTAssertEqual(Set(next.originals.keys), ["clock"])
        XCTAssertTrue(try next.restore(["clock"], owner: .switches) { changes in
            XCTAssertEqual(changes["clock"] as? Bool, true)
        })
        try next.capture(["clock"], current: ["clock": false], owner: .systemAdjust)
        XCTAssertEqual(next.originals["clock"]?.first as? Bool, false)
    }

    func testFailedRestoreDoesNotConsumeRecords() throws {
        var backup = try PreferenceBackup(read: { nil })
        try backup.capture(["a", "b"], current: [:], owner: .glass)
        XCTAssertThrowsError(try backup.restore(["a"], owner: .glass) { _ in throw Failure.apply })
        XCTAssertEqual(Set(backup.originals.keys), ["a", "b"])
        XCTAssertTrue(try backup.restore(["a"], owner: .glass) { changes in
            XCTAssertTrue(changes.keys.contains("a"))
            XCTAssertNil(changes["a"] ?? nil)
        })
        XCTAssertEqual(Set(backup.originals.keys), ["b"])
    }

    func testNameOnlyLegacyRecordsCannotAuthorizeGlassReset() throws {
        var backup = try PreferenceBackup(read: { nil })
        backup.includeLegacyKeys(["old"])
        XCTAssertFalse(try backup.restore(["old"], owner: .glass) { _ in XCTFail("wrong tool") })
        XCTAssertTrue(try backup.restore(["old"], owner: .springBoard) { changes in
            XCTAssertTrue(changes.keys.contains("old"))
            XCTAssertNil(changes["old"] ?? nil)
        })
    }

    func testLegacySnapshotIsScopedAndEmptyCollectionIsNotAbsence() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["old": [[]], "other": [false]] as [String: [Any]],
            format: .binary, options: 0)
        var backup = try PreferenceBackup(read: { data })
        XCTAssertFalse(try backup.restore(["unknown"], owner: .glass) { _ in XCTFail("no record") })
        XCTAssertTrue(try backup.restore(["old"], owner: .glass) { changes in
            XCTAssertEqual((changes["old"] as? [Any])?.count, 0)
        })
        XCTAssertEqual(backup.originals["other"]?.first as? Bool, false)
    }
}
