// SPDX-License-Identifier: AGPL-3.0-only
// GPX import/export kept for the DVT virtual-location page.
// Ported from Reukix/Reloc v1.0.6; originally moved to `LilaShift/LocationShared/`
// when the Reloc MFi route retired (LilaShift 5.1.2 stage 2).
import CoreLocation
import Foundation
import UniformTypeIdentifiers

public extension UTType {
    /// GPX (GPS Exchange Format) Uniform Type Identifier with XML fallback so Files/cloud providers
    /// never gray out `.gpx` documents.
    static var locationGPX: UTType {
        UTType(filenameExtension: "gpx")
            ?? UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
    }
}

public enum GPXCodecError: LocalizedError, Sendable {
    case unreadableFile
    case fileTooLarge
    case invalidXML(String)
    case noCoordinates

    public var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return L("reloc.gpx.error.unreadable")
        case .fileTooLarge:
            return L("reloc.gpx.error.too_large")
        case .invalidXML(let detail):
            return String(format: L("reloc.gpx.error.invalid_xml"), detail)
        case .noCoordinates:
            return L("reloc.gpx.error.no_coordinates")
        }
    }
}

public struct GPXImportResult: Sendable {
    public let name: String?
    public let points: [RoutePoint]
    public let waypoints: [RouteWaypoint]
    public let hasElevation: Bool
    public let isClosedLoop: Bool
    public let totalDistance: Double
    public let segmentCount: Int

    public var isSinglePoint: Bool {
        points.count == 1
    }
}

/// Standards-compliant GPX 1.0 / 1.1 parser and exporter (pure WGS-84, zero third-party dependencies).
public enum GPXCodec {
    public static let maxImportBytes = 20 * 1024 * 1024 // 20 MB safety guard

    // MARK: - Import (Parse GPX 1.0 / 1.1)

    public static func parse(
        data: Data,
        fallbackName: String? = nil,
        defaultAltitude: Double = 10.0
    ) throws -> GPXImportResult {
        guard !data.isEmpty else { throw GPXCodecError.unreadableFile }
        guard data.count <= maxImportBytes else { throw GPXCodecError.fileTooLarge }

        try Task.checkCancellation()
        let delegate = GPXParserDelegate(defaultAltitude: clampAltitude(defaultAltitude))
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false

        let success = parser.parse()
        try Task.checkCancellation()
        guard success, parser.parserError == nil, !delegate.rejected else {
            // No provider path, document contents or coordinate values in errors.
            throw GPXCodecError.invalidXML("\(parser.lineNumber):\(parser.columnNumber)")
        }

        // Prefer recorded tracks, then planned routes, then waypoint-only files.
        // Never silently substitute unrelated waypoints for a one-point track.
        let selected: PointSeries
        let preferredName: String?
        if !delegate.tracks.points.isEmpty {
            selected = delegate.tracks
            preferredName = delegate.trackName ?? delegate.metadataName
        } else if !delegate.routes.points.isEmpty {
            selected = delegate.routes
            preferredName = delegate.routeName ?? delegate.metadataName
        } else {
            var fallback = PointSeries()
            fallback.points.reserveCapacity(delegate.waypoints.count)
            for waypoint in delegate.waypoints {
                try Task.checkCancellation()
                fallback.append(ParsedPoint(value: waypoint.routePoint))
            }
            fallback.hasElevation = delegate.waypointsHaveElevation
            fallback.firstName = delegate.firstWaypointName
            selected = fallback
            preferredName = delegate.metadataName
        }
        let points = selected.points
        guard let first = points.first, let last = points.last else { throw GPXCodecError.noCoordinates }
        let name = (points.count == 1 ? cleanName(selected.firstName) : nil)
            ?? cleanName(preferredName) ?? cleanName(fallbackName)
        let total = selected.totalDistance
        let closed = total >= 60 && selected.segmentCount == 1
            && RouteGeometry.distanceMeters(from: first, to: last) <= min(50, max(25, total * 0.08))
        var waypoints = delegate.waypoints
        if points.count == 1, waypoints.isEmpty {
            waypoints.append(RouteWaypoint(
                name: name ?? String(format: "%.5f, %.5f", first.latitude, first.longitude),
                latitude: first.latitude, longitude: first.longitude, altitude: first.altitude))
        }
        try Task.checkCancellation()
        return GPXImportResult(
            name: name,
            points: points,
            waypoints: waypoints,
            hasElevation: selected.hasElevation,
            isClosedLoop: closed,
            totalDistance: total,
            segmentCount: selected.segmentCount
        )
    }

    public static func parse(
        fileURL: URL,
        defaultAltitude: Double = 10.0
    ) throws -> GPXImportResult {
        try Task.checkCancellation()
        guard fileURL.isFileURL else { throw GPXCodecError.unreadableFile }
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { fileURL.stopAccessingSecurityScopedResource() }
        }
        // Providers can omit metadata or change the size during the read.
        // Bound the actual bytes as well as the reported length.
        var data = Data()
        do {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile != false else { throw GPXCodecError.unreadableFile }
            if let size = values?.fileSize, size > maxImportBytes { throw GPXCodecError.fileTooLarge }
            try Task.checkCancellation()
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            while true {
                try Task.checkCancellation()
                let limit = min(512 * 1_024, maxImportBytes + 1 - data.count)
                guard let chunk = try handle.read(upToCount: limit), !chunk.isEmpty else { break }
                data.append(chunk)
                guard data.count <= maxImportBytes else { throw GPXCodecError.fileTooLarge }
            }
        } catch let error as GPXCodecError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw GPXCodecError.unreadableFile
        }
        let fallbackName = fileURL.deletingPathExtension().lastPathComponent
        return try parse(data: data, fallbackName: fallbackName, defaultAltitude: defaultAltitude)
    }

    // MARK: - Export (Generate GPX 1.1)

    /// Exports a route (WGS-84 polyline + optional waypoints) into standards-compliant GPX 1.1 XML.
    public static func exportRoute(
        name: String,
        points: [RoutePoint],
        waypoints: [RouteWaypoint] = [],
        speedMetersPerSecond: Double = 3.0,
        startDate: Date = Date()
    ) throws -> Data {
        try Task.checkCancellation()
        guard !points.isEmpty || !waypoints.isEmpty else { throw GPXCodecError.noCoordinates }
        guard startDate.timeIntervalSinceReferenceDate.isFinite else { throw GPXCodecError.invalidXML("time") }
        let safeName = cleanName(name) ?? "LilaShift Route"
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var data = Data()
        func line(_ text: String) throws {
            guard data.count + text.utf8.count + 1 <= maxImportBytes else { throw GPXCodecError.fileTooLarge }
            data.append(contentsOf: text.utf8)
            data.append(10)
        }
        func openTrack() throws {
            try line("  <trk>")
            try line("    <name>\(escapeXML(safeName))</name>")
            try line("    <trkseg>")
        }

        try line("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        try line("<gpx version=\"1.1\" creator=\"LilaShift\" xmlns=\"http://www.topografix.com/GPX/1/1\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xsi:schemaLocation=\"http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd\">")
        try line("  <metadata>")
        try line("    <name>\(escapeXML(safeName))</name>")
        try line("    <time>\(iso.string(from: startDate))</time>")
        try line("  </metadata>")

        for waypoint in waypoints {
            try Task.checkCancellation()
            let attributes = try coordinateAttributes(waypoint.routePoint)
            try line("  <wpt \(attributes)>")
            try line("    <ele>\(decimal(clampAltitude(waypoint.altitude)))</ele>")
            try line("    <name>\(escapeXML(waypoint.name))</name>")
            try line("  </wpt>")
        }

        if !points.isEmpty {
            try openTrack()
            let speed = max(0.3, speedMetersPerSecond.isFinite ? speedMetersPerSecond : 3.0)
            var elapsed: TimeInterval = 0
            for index in points.indices {
                try Task.checkCancellation()
                let point = points[index]
                let attributes = try coordinateAttributes(point)
                if index > 0 {
                    switch point.boundary {
                    case .track:
                        try line("    </trkseg>")
                        try line("  </trk>")
                        try openTrack()
                    case .segment:
                        try line("    </trkseg>")
                        try line("    <trkseg>")
                    case nil:
                        elapsed += RouteGeometry.edgeLength(from: points[index - 1], to: point) / speed
                    }
                }
                let elevation = decimal(clampAltitude(point.altitude))
                let time = iso.string(from: startDate.addingTimeInterval(elapsed))
                try line("      <trkpt \(attributes)><ele>\(elevation)</ele><time>\(time)</time></trkpt>")
            }
            try line("    </trkseg>")
            try line("  </trk>")
        }
        try line("</gpx>")
        return data
    }

    /// Exports a single pinned WGS-84 location as a GPX 1.1 waypoint file.
    public static func exportWaypoint(
        name: String,
        location: TargetLocation,
        date: Date = Date()
    ) throws -> Data {
        let wp = RouteWaypoint(
            name: cleanName(name) ?? "LilaShift Pin",
            latitude: location.latitude,
            longitude: location.longitude,
            altitude: location.altitude
        )
        return try exportRoute(name: wp.name, points: [], waypoints: [wp], startDate: date)
    }

    /// Writes GPX data to a cleanly named temporary `.gpx` file suitable for iOS Share Sheet / AirDrop / Files.
    public static func writeTemporaryFile(name: String, data: Data) throws -> URL {
        try temporaryExport(name: name, data: data).url
    }

    static func temporaryExport(name: String, data: Data) throws -> TemporaryExport {
        try TemporaryExport(data: data, name: "\(sanitizeFilename(name)).gpx")
    }

    // MARK: - Helpers

    private static func clampAltitude(_ value: Double) -> Double {
        value.isFinite ? min(50_000.0, max(-500.0, value)) : 10.0
    }

    private static func cleanName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func escapeXML(_ text: String) -> String {
        // XML 1.0 forbids most C0 controls even in an escaped name.
        let scalars = text.unicodeScalars.filter {
            switch $0.value {
            case 9, 10, 13, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: return true
            default: return false
            }
        }
        return String(String.UnicodeScalarView(scalars))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let illegal = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let replaced = trimmed.components(separatedBy: illegal).joined(separator: "_")
        let collapsed = replaced.replacingOccurrences(of: " ", with: "_")
        let limited = String(collapsed.prefix(48))
        return limited.isEmpty ? "LilaShift_Route" : limited
    }

    /// GPX uses decimal coordinates. Keep Double's round-trippable
    /// precision without locale commas or scientific notation.
    private static func decimal(_ value: Double) -> String {
        let text = String(value)
        guard let e = text.firstIndex(of: "e"),
              let exponent = Int(text[text.index(after: e)...]), exponent < 0 else { return text }
        let digits = String(text[..<e].filter(\.isNumber))
        return (value < 0 ? "-0." : "0.") + String(repeating: "0", count: -exponent - 1) + digits
    }

    private static func coordinateAttributes(_ point: RoutePoint) throws -> String {
        guard point.latitude.isFinite, point.longitude.isFinite,
              CLLocationCoordinate2DIsValid(point.coordinate) else {
            throw GPXCodecError.invalidXML("lat, lon")
        }
        return "lat=\"\(decimal(point.latitude))\" lon=\"\(decimal(point.longitude))\""
    }

    // MARK: - XMLParser Delegate

    private struct ParsedPoint {
        var value: RoutePoint
        var hasElevation = false
        var name: String?
    }

    /// Append directly to the final array. Keeping the full parser records
    /// (including each point name) alongside a second decoded copy increased
    /// peak allocations for dense tracks. Only a single-point title is needed.
    private struct PointSeries {
        var points: [RoutePoint] = []
        var firstName: String?
        var hasElevation = false
        var segmentCount = 0
        var totalDistance = 0.0

        mutating func append(_ item: ParsedPoint) {
            if let previous = points.last {
                if item.value.boundary != nil { segmentCount += 1 }
                totalDistance += RouteGeometry.edgeLength(from: previous, to: item.value)
            } else {
                firstName = item.name
                segmentCount = 1
            }
            hasElevation = hasElevation || item.hasElevation
            points.append(item.value)
        }
    }

    private final class GPXParserDelegate: NSObject, XMLParserDelegate {
        let defaultAltitude: Double
        var metadataName: String?
        var trackName: String?
        var routeName: String?
        var tracks = PointSeries()
        var routes = PointSeries()
        var waypoints: [RouteWaypoint] = []
        var firstWaypointName: String?
        var waypointsHaveElevation = false
        private(set) var rejected = false

        private var elementStack: [String] = []
        private var extensionDepth: Int?
        private var currentText = ""
        private var remainingTextBytes = GPXCodec.maxImportBytes
        private var currentPoint: ParsedPoint?
        private var currentPointKind: String?
        private var nextTrackBoundary: RoutePoint.Boundary?
        private var beginsRoute = false

        init(defaultAltitude: Double) {
            self.defaultAltitude = defaultAltitude
        }

        private static func localName(_ elementName: String) -> String {
            if let colon = elementName.lastIndex(of: ":") {
                return String(elementName[elementName.index(after: colon)...]).lowercased()
            }
            return elementName.lowercased()
        }

        private func reject(_ parser: XMLParser) {
            rejected = true
            parser.abortParsing()
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let tag = Self.localName(elementName)
            guard !Task.isCancelled, elementStack.count < 128,
                  !elementStack.isEmpty || tag == "gpx" else { return reject(parser) }
            elementStack.append(tag)
            currentText = ""
            guard extensionDepth == nil else { return }
            if tag == "extensions" {
                extensionDepth = elementStack.count
                return
            }

            // A boundary is attached to the next actual vertex, not to
            // an empty segment. A track break outranks its first trkseg.
            let boundary: RoutePoint.Boundary?
            switch tag {
            case "trk":
                guard elementStack == ["gpx", "trk"] else { return reject(parser) }
                nextTrackBoundary = .track
                return
            case "trkseg":
                guard elementStack == ["gpx", "trk", "trkseg"] else { return reject(parser) }
                if nextTrackBoundary == nil { nextTrackBoundary = .segment }
                return
            case "rte":
                guard elementStack == ["gpx", "rte"] else { return reject(parser) }
                beginsRoute = true
                return
            case "trkpt":
                guard elementStack == ["gpx", "trk", "trkseg", "trkpt"] else { return reject(parser) }
                boundary = tracks.points.isEmpty ? nil : nextTrackBoundary
                nextTrackBoundary = nil
            case "rtept":
                guard elementStack == ["gpx", "rte", "rtept"] else { return reject(parser) }
                boundary = beginsRoute && !routes.points.isEmpty ? .track : nil
                beginsRoute = false
            case "wpt":
                guard elementStack == ["gpx", "wpt"] else { return reject(parser) }
                boundary = nil
            default:
                return
            }

            // Dropping just the bad point would fabricate a connection
            // between its neighbours. Reject the document as a unit.
            guard let latText = attributeDict["lat"] ?? attributeDict["LAT"],
                  let lonText = attributeDict["lon"] ?? attributeDict["LON"],
                  let lat = Double(latText.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let lon = Double(lonText.trimmingCharacters(in: .whitespacesAndNewlines)),
                  lat.isFinite, lon.isFinite,
                  (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else {
                return reject(parser)
            }
            currentPoint = ParsedPoint(value: RoutePoint(
                latitude: lat, longitude: lon, altitude: defaultAltitude, boundary: boundary))
            currentPointKind = tag
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !Task.isCancelled, string.utf8.count <= remainingTextBytes else { return reject(parser) }
            remainingTextBytes -= string.utf8.count
            if extensionDepth == nil, elementStack.last == "name" || elementStack.last == "ele" {
                currentText.append(string)
            }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard !elementStack.isEmpty else { return reject(parser) }
            defer {
                elementStack.removeLast()
                currentText = ""
            }
            if let depth = extensionDepth {
                if elementStack.count == depth { extensionDepth = nil }
                return
            }

            let tag = Self.localName(elementName)
            let parent = elementStack.count >= 2 ? elementStack[elementStack.count - 2] : ""
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag == "ele", parent == currentPointKind, let ele = Double(trimmed), ele.isFinite {
                currentPoint?.value.altitude = GPXCodec.clampAltitude(ele)
                currentPoint?.hasElevation = true
            } else if tag == "name", !trimmed.isEmpty {
                if parent == currentPointKind {
                    currentPoint?.name = trimmed
                } else if parent == "trk", trackName == nil {
                    trackName = trimmed
                } else if parent == "rte", routeName == nil {
                    routeName = trimmed
                } else if parent == "metadata" || parent == "gpx", metadataName == nil {
                    metadataName = trimmed
                }
            } else if let point = currentPoint, currentPointKind == tag {
                switch tag {
                case "trkpt": tracks.append(point)
                case "rtept": routes.append(point)
                case "wpt":
                    if waypoints.isEmpty { firstWaypointName = point.name }
                    waypointsHaveElevation = waypointsHaveElevation || point.hasElevation
                    let value = point.value
                    waypoints.append(RouteWaypoint(
                        name: point.name ?? String(format: "%.5f, %.5f", value.latitude, value.longitude),
                        latitude: value.latitude, longitude: value.longitude, altitude: value.altitude))
                default: break
                }
                currentPoint = nil
                currentPointKind = nil
            }
        }
    }
}
