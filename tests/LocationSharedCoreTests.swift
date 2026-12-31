// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// Core-engine tests for the shared location pieces kept from
/// the Reloc port (`LilaShift/LocationShared/`): GPX import/export
/// only. The Reloc-only tests (NMEA sentences, GCJ-02, Reloc
/// JSON backup codec, MFi credential store) are deleted with the
/// Reloc MFi route (LilaShift 5.1.2 stage 2) — the code they
/// covered no longer exists.
final class LocationSharedCoreTests: XCTestCase {

    // MARK: - GPXCodec round-trip

    func testGPXExportParseRoundTrip() throws {
        let points = [
            RoutePoint(latitude: 37.334606, longitude: -122.009102, altitude: 20.0),
            RoutePoint(latitude: 37.335506, longitude: -122.009102, altitude: 21.0),
        ]
        let data = GPXCodec.exportRoute(
            name: "Apple Park Loop",
            points: points,
            startDate: Date(timeIntervalSince1970: 1_767_225_600)
        )
        let parsed = try GPXCodec.parse(data: data)
        XCTAssertEqual(parsed.name, "Apple Park Loop")
        XCTAssertEqual(parsed.points.count, 2)
        XCTAssertEqual(parsed.points[0].latitude, 37.334606, accuracy: 0.000001)
        XCTAssertEqual(parsed.points[0].longitude, -122.009102, accuracy: 0.000001)
        XCTAssertEqual(parsed.points[1].latitude, 37.335506, accuracy: 0.000001)
        XCTAssertFalse(parsed.isClosedLoop)
    }

    func testGPXSingleWaypointRoundTrip() throws {
        let data = GPXCodec.exportWaypoint(
            name: "Apple Park",
            location: TargetLocation(latitude: 37.334606, longitude: -122.009102, altitude: 20.0)
        )
        let parsed = try GPXCodec.parse(data: data)
        XCTAssertTrue(parsed.isSinglePoint)
        XCTAssertEqual(parsed.points.count, 1)
        XCTAssertEqual(parsed.points[0].latitude, 37.334606, accuracy: 0.000001)
    }

    func testGPXRejectsEmptyInvalidAndCoordinateFreeInput() {
        XCTAssertThrowsError(try GPXCodec.parse(data: Data())) { error in
            guard case GPXCodecError.unreadableFile = error else {
                return XCTFail("Expected unreadableFile, got \(error)")
            }
        }
        XCTAssertThrowsError(try GPXCodec.parse(data: Data("not xml at all".utf8))) { error in
            guard case GPXCodecError.invalidXML = error else {
                return XCTFail("Expected invalidXML, got \(error)")
            }
        }
        XCTAssertThrowsError(try GPXCodec.parse(data: Data(#"<gpx version="1.1"></gpx>"#.utf8))) { error in
            guard case GPXCodecError.noCoordinates = error else {
                return XCTFail("Expected noCoordinates, got \(error)")
            }
        }
        XCTAssertThrowsError(try GPXCodec.parse(data: Data(count: GPXCodec.maxImportBytes + 1))) { error in
            guard case GPXCodecError.fileTooLarge = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
        }
    }
}
