// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// Core-engine tests for the Reloc port (GestaltX/RelocPort/Core/).
/// No real credential is used anywhere: the credential tests only ever feed
/// fake bytes down the invalid path.
final class RelocPortCoreTests: XCTestCase {
    private var credentialStore: RLLocationCredentialStore!

    override func setUp() {
        super.setUp()
        credentialStore = RLLocationCredentialStore()
        credentialStore.clearCredentials()
    }

    override func tearDown() {
        credentialStore.clearCredentials()
        credentialStore = nil
        super.tearDown()
    }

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

    // MARK: - NMEAGenerator format

    func testNMEACoordinateFormatting() throws {
        let (lat, latHemi) = try NMEAGenerator.formatCoordinate(37.334606, isLatitude: true)
        XCTAssertEqual(lat, "3720.0764")
        XCTAssertEqual(latHemi, "N")
        let (lon, lonHemi) = try NMEAGenerator.formatCoordinate(-122.009102, isLatitude: false)
        XCTAssertEqual(lon, "12200.5461")
        XCTAssertEqual(lonHemi, "W")
        XCTAssertThrowsError(try NMEAGenerator.formatCoordinate(91.0, isLatitude: true))
        XCTAssertThrowsError(try NMEAGenerator.formatCoordinate(181.0, isLatitude: false))
    }

    func testNMEASentenceChecksumMatchesTextbookExample() {
        // Textbook GPGGA example: checksum 0x47.
        XCTAssertEqual(
            NMEAGenerator.sentence(body: "GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,"),
            "$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,*47\r\n"
        )
    }

    func testNMEALocationSentences() throws {
        let location = TargetLocation(latitude: 37.334606, longitude: -122.009102, altitude: 20.0)
        let sentences = try NMEAGenerator.locationSentences(
            for: location,
            at: Date(timeIntervalSince1970: 1_767_225_600)
        )
        let gga = try XCTUnwrap(sentences[1])
        let rmc = try XCTUnwrap(sentences[2])
        XCTAssertTrue(gga.hasPrefix("$GPGGA,"))
        XCTAssertTrue(rmc.hasPrefix("$GPRMC,"))
        XCTAssertTrue(gga.hasSuffix("\r\n"))
        XCTAssertTrue(rmc.hasSuffix("\r\n"))
        XCTAssertTrue(gga.contains("3720.0764,N,12200.5461,W"))
        XCTAssertTrue(gga.contains(",2,12,0.5,20.0,M,"))
        XCTAssertTrue(rmc.contains("3720.0764,N,12200.5461,W"))
        XCTAssertTrue(rmc.contains("010126"))
        XCTAssertTrue(rmc.contains(",,,D*"))
        // Checksum self-consistency: XOR of the body must equal the trailer.
        for sentence in [gga, rmc] {
            let body = sentence.dropFirst().prefix(while: { $0 != "*" })
            var checksum: UInt8 = 0
            for byte in body.utf8 { checksum ^= byte }
            XCTAssertTrue(sentence.contains(String(format: "*%02X\r\n", checksum)))
        }
    }

    func testNMEAVoidSentencesDropTheFix() {
        let sentences = NMEAGenerator.voidLocationSentences(at: Date(timeIntervalSince1970: 1_767_225_600))
        XCTAssertTrue(sentences[1]?.contains(",0,00,99.9,") ?? false)
        XCTAssertTrue(sentences[2]?.contains(",V,") ?? false)
    }

    // MARK: - GCJ-02 round-trip (logic preserved verbatim)

    func testGCJ02RoundTripAndOutsideChinaIdentity() {
        let beijing = (lat: 39.9042, lon: 116.4074)
        let shifted = CoordinateTransform.wgs84ToGCJ02(lat: beijing.lat, lon: beijing.lon)
        // Inside Mainland China the shift is non-zero.
        XCTAssertGreaterThan(abs(shifted.latitude - beijing.lat) + abs(shifted.longitude - beijing.lon), 0.0)
        let back = CoordinateTransform.gcj02ToWGS84(lat: shifted.latitude, lon: shifted.longitude)
        XCTAssertEqual(back.latitude, beijing.lat, accuracy: 0.000001)
        XCTAssertEqual(back.longitude, beijing.lon, accuracy: 0.000001)
        // Outside Mainland China coordinates pass through untouched.
        let cupertino = CoordinateTransform.wgs84ToGCJ02(lat: 37.334606, lon: -122.009102)
        XCTAssertEqual(cupertino.latitude, 37.334606, accuracy: 0.0)
        XCTAssertEqual(cupertino.longitude, -122.009102, accuracy: 0.0)
    }

    // MARK: - RelocBackupCodec validation

    func testBackupEncodeDecodeRoundTrip() throws {
        let favorites = [
            FavoriteLocation(name: "Tokyo Station", latitude: 35.681236, longitude: 139.767125, altitude: 10.0)
        ]
        let points = [
            RoutePoint(latitude: 37.334606, longitude: -122.009102, altitude: 20.0),
            RoutePoint(latitude: 37.335506, longitude: -122.009102, altitude: 21.0),
        ]
        let routes = [
            SavedRoute(
                name: "Apple Park Walk",
                waypoints: [],
                points: points,
                preset: .walking,
                speedMetersPerSecond: 1.4,
                loopMode: .once,
                totalDistanceMeters: RouteGeometry.totalDistance(of: points)
            )
        ]
        let data = try RelocBackupCodec.encode(favorites: favorites, savedRoutes: routes)
        let decoded = try RelocBackupCodec.decode(data: data)
        XCTAssertEqual(decoded.favorites.count, 1)
        XCTAssertEqual(decoded.favorites[0].name, "Tokyo Station")
        XCTAssertEqual(decoded.savedRoutes.count, 1)
        XCTAssertEqual(decoded.savedRoutes[0].name, "Apple Park Walk")
        XCTAssertEqual(decoded.savedRoutes[0].points.count, 2)
    }

    func testBackupRejectsInvalidEmptyOversizedAndIllegalCoordinates() throws {
        XCTAssertThrowsError(try RelocBackupCodec.decode(data: Data("not json".utf8))) { error in
            guard case RelocBackupError.invalidFormat = error else {
                return XCTFail("Expected invalidFormat, got \(error)")
            }
        }
        let empty = try RelocBackupCodec.encode(favorites: [], savedRoutes: [])
        XCTAssertThrowsError(try RelocBackupCodec.decode(data: empty)) { error in
            guard case RelocBackupError.emptyArchive = error else {
                return XCTFail("Expected emptyArchive, got \(error)")
            }
        }
        XCTAssertThrowsError(try RelocBackupCodec.decode(data: Data(count: RelocBackupCodec.maxImportBytes + 1))) { error in
            guard case RelocBackupError.fileTooLarge = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
        }
        // A favorite with an out-of-range latitude is dropped; with nothing
        // valid left the archive is rejected as empty.
        let badJSON = """
        {"schema":"reloc.backup","version":1,"exportedAt":"2026-01-01T00:00:00Z",\
        "favorites":[{"id":"\(UUID().uuidString)","name":"Bad","latitude":100.0,\
        "longitude":0.0,"altitude":10.0}],"savedRoutes":[]}
        """
        XCTAssertThrowsError(try RelocBackupCodec.decode(data: Data(badJSON.utf8))) { error in
            guard case RelocBackupError.emptyArchive = error else {
                return XCTFail("Expected emptyArchive, got \(error)")
            }
        }
    }

    // MARK: - RLLocationCredentialStore state machine (fake data only)

    func testCredentialStoreRejectsFakeDataAndSavesNothing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let certURL = directory.appendingPathComponent("certificate.p7b")
        let keyURL = directory.appendingPathComponent("identity.pk8")
        try Data("fake certificate".utf8).write(to: certURL)
        try Data("fake private key".utf8).write(to: keyURL)

        XCTAssertEqual(credentialStore.status, .notImported)
        XCTAssertThrowsError(try credentialStore.importCredential(certificateURL: certURL, identityURL: keyURL)) { error in
            guard case RLLocationCredentialError.invalidCredential = error else {
                return XCTFail("Expected invalidCredential, got \(error)")
            }
        }
        XCTAssertEqual(credentialStore.status, .importedInvalid(RLLocationCredentialStore.invalidCredentialReasonKey))
        XCTAssertNil(credentialStore.makeSigner())
        XCTAssertFalse(FileManager.default.fileExists(atPath: credentialStore.certificateURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: credentialStore.identityURL.path))
    }

    func testCredentialStoreRejectsMissingFilesAndClearsCleanly() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("certificate.p7b")
        let alsoMissing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("identity.pk8")
        XCTAssertThrowsError(try credentialStore.importCredential(certificateURL: missing, identityURL: alsoMissing)) { error in
            guard case RLLocationCredentialError.unreadableFile = error else {
                return XCTFail("Expected unreadableFile, got \(error)")
            }
        }
        XCTAssertEqual(credentialStore.status, .notImported)
        credentialStore.clearCredentials()
        XCTAssertEqual(credentialStore.status, .notImported)
        XCTAssertNil(credentialStore.makeSigner())
    }
}
