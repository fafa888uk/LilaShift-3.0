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
        let data = try GPXCodec.exportRoute(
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
        let data = try GPXCodec.exportWaypoint(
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

    func testTrackGapsSurviveExportWithoutAddingTimeOrDistance() throws {
        let xml = """
        <gpx version="1.1"><trk><name>Lake &amp; River</name>
          <trkseg><trkpt lat="0" lon="0"/><trkpt lat="0.001" lon="0"/></trkseg>
          <trkseg/>
          <trkseg><trkpt lat="45" lon="60"/><trkpt lat="45.001" lon="60"/></trkseg>
        </trk>
        <trk><trkseg><trkpt lat="0" lon="0"/></trkseg></trk></gpx>
        """
        let parsed = try GPXCodec.parse(data: Data(xml.utf8))
        XCTAssertEqual(parsed.name, "Lake & River")
        XCTAssertEqual(parsed.segmentCount, 3)
        XCTAssertEqual(parsed.points.map(\.latitude), [0, 0.001, 45, 45.001, 0])
        XCTAssertEqual(parsed.points.map(\.boundary), [nil, nil, .segment, nil, .track])
        // Two 0.001-degree northbound edges; no jumps across the ocean.
        XCTAssertEqual(parsed.totalDistance, 6_371_000 * 0.002 * Double.pi / 180, accuracy: 1e-7)
        XCTAssertFalse(parsed.isClosedLoop)

        let data = try GPXCodec.exportRoute(name: XCTUnwrap(parsed.name), points: parsed.points,
                                            speedMetersPerSecond: 10, startDate: Date(timeIntervalSince1970: 0))
        let output = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(output.components(separatedBy: "<trk>").count - 1, 2)
        XCTAssertEqual(output.components(separatedBy: "<trkseg>").count - 1, 3)
        XCTAssertEqual(output.components(separatedBy: "<time>1970-01-01T00:00:11Z</time>").count - 1, 2)
        XCTAssertEqual(output.components(separatedBy: "<time>1970-01-01T00:00:22Z</time>").count - 1, 2)
        let decoded = try GPXCodec.parse(data: data)
        XCTAssertEqual(decoded.name, parsed.name)
        XCTAssertEqual(decoded.points, parsed.points)
        XCTAssertEqual(decoded.totalDistance, parsed.totalDistance)
    }

    func testDistinctRoutesAndSinglePointSegmentsHaveNoImaginaryEdges() throws {
        let xml = """
        <gpx><rte><rtept lat="10" lon="1"/></rte>
        <rte><rtept lat="30" lon="9"/></rte></gpx>
        """
        let parsed = try GPXCodec.parse(data: Data(xml.utf8))
        XCTAssertEqual(parsed.points.map(\.boundary), [nil, .track])
        XCTAssertEqual(parsed.totalDistance, 0)
        XCTAssertFalse(parsed.isClosedLoop)
        let data = try GPXCodec.exportRoute(name: "Two points", points: parsed.points)
        XCTAssertEqual(try GPXCodec.parse(data: data).points, parsed.points)
    }

    func testDuplicateAndSubMeterSamplesAreNotDiscardedOrRoundedAway() throws {
        let points = [
            RoutePoint(latitude: -0.000000012345, longitude: 0.00000000025, altitude: 0.000005),
            RoutePoint(latitude: -0.000000012345, longitude: 0.00000000025, altitude: 0.000005),
            RoutePoint(latitude: -0.000000012345, longitude: 0.00000000025, boundary: .segment),
            RoutePoint(latitude: -0.000000012344, longitude: 0.00000000026)
        ]
        let encoded = try GPXCodec.exportRoute(name: "Precision", points: points)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("e-0"))
        let decoded = try GPXCodec.parse(data: encoded)
        XCTAssertEqual(decoded.points, points)
        XCTAssertGreaterThan(decoded.totalDistance, 0)
        XCTAssertLessThan(decoded.totalDistance, 0.001)
        XCTAssertTrue(decoded.hasElevation)
    }

    func testTrackPointWinsOverUnrelatedWaypointsAndExtensionFields() throws {
        let xml = """
        <g:gpx xmlns:g="http://www.topografix.com/GPX/1/1">
        <g:wpt lat="1" lon="1"/><g:wpt lat="2" lon="2"/>
        <g:trk><g:trkseg><g:trkpt lat="3" lon="-4">
          <g:name><![CDATA[Marker <A>]]></g:name><g:ele>12.5</g:ele>
          <g:extensions><g:ele>99</g:ele><g:trkpt lat="50" lon="40"/></g:extensions>
        </g:trkpt></g:trkseg></g:trk></g:gpx>
        """
        let parsed = try GPXCodec.parse(data: Data(xml.utf8))
        XCTAssertTrue(parsed.isSinglePoint)
        XCTAssertEqual(parsed.name, "Marker <A>")
        XCTAssertEqual(parsed.points, [RoutePoint(latitude: 3, longitude: -4, altitude: 12.5)])
        XCTAssertEqual(parsed.waypoints.count, 2)
    }

    func testRejectsBrokenPointInsteadOfConnectingItsNeighbours() {
        for bad in [
            "lat=\"90.1\" lon=\"0\"", "lat=\"-91\" lon=\"0\"", "lat=\"0\" lon=\"181\"",
            "lat=\"0\" lon=\"-181\"", "lat=\"NaN\" lon=\"0\"", "lat=\"0\" lon=\"inf\"", "lat=\"0\""
        ] {
            let xml = """
            <gpx><trk><trkseg>
            <trkpt lat="1" lon="2"/><trkpt \(bad)/><trkpt lat="4" lon="5"/>
            </trkseg></trk></gpx>
            """
            XCTAssertThrowsError(try GPXCodec.parse(data: Data(xml.utf8)))
        }
        for xml in ["<other><wpt lat=\"1\" lon=\"1\"/></other>", "<gpx><wpt lat=\"1\" lon=\"2\"/>",
                    "<gpx><trkpt lat=\"1\" lon=\"2\"/></gpx>"] {
            XCTAssertThrowsError(try GPXCodec.parse(data: Data(xml.utf8)))
        }
        XCTAssertThrowsError(try GPXCodec.exportRoute(name: "Invalid", points: [.init(latitude: .nan, longitude: 1)]))
        XCTAssertThrowsError(try GPXCodec.exportWaypoint(name: "Invalid", location: .init(latitude: 1, longitude: -181)))
        XCTAssertThrowsError(try GPXCodec.exportRoute(name: "Empty", points: []))
    }

    func testLongRouteKeepsEveryVertexOnDiskAndSeparatesSameNameExports() throws {
        let points = (0..<5_001).map { index in
            RoutePoint(latitude: 1, longitude: Double(index) / 10_000, boundary: index == 2_000 ? .segment : nil)
        }
        let data = try GPXCodec.exportRoute(name: "Long", points: points)
        let first = try GPXCodec.temporaryExport(name: "Trip", data: data)
        defer { first.cleanUp() }
        let other = try GPXCodec.temporaryExport(name: "Trip", data: Data("not a route".utf8))
        defer { other.cleanUp() }
        XCTAssertNotEqual(first.url, other.url)
        XCTAssertEqual(try GPXCodec.parse(fileURL: first.url).points, points)
        XCTAssertThrowsError(try GPXCodec.parse(fileURL: other.url))
        other.cleanUp()
        XCTAssertEqual(try Data(contentsOf: first.url), data)
    }

    func testWaypointOnlyRecordsRetainOrderAltitudeAndNamesBeyondThirtyTwo() throws {
        let waypoints = (0..<40).map { index in
            RouteWaypoint(name: "Point \(index)", latitude: 0, longitude: Double(index), altitude: Double(index))
        }
        let data = try GPXCodec.exportRoute(name: "A & B", points: [], waypoints: waypoints)
        let parsed = try GPXCodec.parse(data: data)
        XCTAssertEqual(parsed.points, waypoints.map(\.routePoint))
        XCTAssertEqual(parsed.waypoints.map(\.name), waypoints.map(\.name))
        XCTAssertEqual(parsed.segmentCount, 1)
        XCTAssertTrue(parsed.hasElevation)
        XCTAssertEqual(parsed.totalDistance, RouteGeometry.totalDistance(of: parsed.points))
    }

    func testPreCancelledGPXWorkStopsBeforeParsingOrEncoding() async {
        let worker = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            var cancelled = 0
            do {
                _ = try GPXCodec.parse(data: Data(#"<gpx><wpt lat="0" lon="0"/></gpx>"#.utf8))
            } catch is CancellationError { cancelled += 1 } catch { return -1 }
            do {
                _ = try GPXCodec.exportRoute(name: "Cancelled", points: [.init(latitude: 0, longitude: 0)])
            } catch is CancellationError { cancelled += 1 } catch { return -1 }
            return cancelled
        }
        let cancellations = await worker.value
        XCTAssertEqual(cancellations, 2)
    }

    func testSinglePointAltitude888SurvivesCodecRoundTrip() throws {
        let xml = #"<gpx version="1.1"><wpt lat="31.2" lon="121.5"><ele>888</ele><name>Peak</name></wpt></gpx>"#
        let parsed = try GPXCodec.parse(data: Data(xml.utf8))
        XCTAssertTrue(parsed.isSinglePoint)
        XCTAssertEqual(parsed.points.first?.altitude, 888)
        let exported = try GPXCodec.exportWaypoint(
            name: "Peak",
            location: TargetLocation(latitude: 31.2, longitude: 121.5, altitude: 888))
        XCTAssertEqual(try GPXCodec.parse(data: exported).points.first?.altitude, 888)
    }
}

@MainActor
final class DVTLocationViewModelGPXTests: XCTestCase {
    private func waitUntilIdle(_ viewModel: DVTLocationViewModel) async {
        for _ in 0..<200 where viewModel.gpxBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(viewModel.gpxBusy)
    }

    private func temporaryGPX(_ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("vm-gpx-\(UUID().uuidString).gpx")
        try Data(contents.utf8).write(to: url)
        return url
    }

    func testSinglePointImportKeepsAltitudeThroughExportAndFailureKeepsData() async throws {
        let viewModel = DVTLocationViewModel()
        let good = try temporaryGPX(
            #"<gpx version="1.1"><wpt lat="31.2" lon="121.5"><ele>888</ele><name>Peak</name></wpt></gpx>"#)
        defer { try? FileManager.default.removeItem(at: good) }
        viewModel.importGPX(from: good)
        await waitUntilIdle(viewModel)
        XCTAssertEqual(viewModel.selectedAltitude, 888)
        XCTAssertEqual(viewModel.selectedPlaceName, "Peak")

        viewModel.exportGPX()
        await waitUntilIdle(viewModel)
        let exported = try XCTUnwrap(viewModel.gpxExport)
        defer { exported.cleanUp() }
        XCTAssertEqual(try GPXCodec.parse(fileURL: exported.url).points.first?.altitude, 888)

        // A failed import must not replace the last valid pin.
        let bad = try temporaryGPX("not xml")
        defer { try? FileManager.default.removeItem(at: bad) }
        viewModel.importGPX(from: bad)
        await waitUntilIdle(viewModel)
        XCTAssertEqual(viewModel.selectedAltitude, 888)
        XCTAssertEqual(viewModel.selectedCoordinate?.latitude, 31.2)
        XCTAssertNotNil(viewModel.gpxMessage)
    }

    func testDuplicateOnlyRouteIsNotPlayableAndChangingSpeedInvalidatesExport() async throws {
        let viewModel = DVTLocationViewModel()
        let duplicate = try temporaryGPX(
            #"<gpx><trk><trkseg><trkpt lat="1" lon="2"/><trkpt lat="1" lon="2"/></trkseg></trk></gpx>"#)
        defer { try? FileManager.default.removeItem(at: duplicate) }
        viewModel.importGPX(from: duplicate)
        await waitUntilIdle(viewModel)
        XCTAssertEqual(viewModel.routePoints.count, 2)
        XCTAssertFalse(viewModel.validMotion)

        let route = try temporaryGPX(
            #"<gpx><trk><name>Walk</name><trkseg><trkpt lat="1" lon="2"><ele>5</ele></trkpt><trkpt lat="1.001" lon="2"><ele>6</ele></trkpt></trkseg></trk></gpx>"#)
        defer { try? FileManager.default.removeItem(at: route) }
        viewModel.importGPX(from: route)
        await waitUntilIdle(viewModel)
        XCTAssertTrue(viewModel.validMotion)
        viewModel.exportGPX()
        await waitUntilIdle(viewModel)
        XCTAssertNotNil(viewModel.gpxExport)
        viewModel.invalidateGPX()
        XCTAssertNil(viewModel.gpxExport)
    }
}
