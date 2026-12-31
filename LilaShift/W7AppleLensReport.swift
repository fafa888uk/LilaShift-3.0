// SPDX-License-Identifier: GPL-3.0-only
// W7 ReportLens (LilaShift 5.0.0, Wave 2: AppleLens iOS subset) —
// transparent-report decoding for files the user imports.
//
// AppleLens itself is a macOS app (Kianuni/AppleLens, MIT, v1.2.0,
// commit 3e4919433ebaaa0797544603ef9e1da4ba961b4c); its radar, USB
// log stream and Mac unified log cannot run inside an iOS sandbox.
// This file is an independent reimplementation of the one portable
// idea, ReportLens, for the iOS subset the audit approved: decode
// an Apple Intelligence Report the user exported from Settings and
// chose to share into this app, and present it readably.
//
// Honesty rules, enforced by the types:
//   • Only counts are reported, never content: no prompt, no tool
//     argument, no request body is kept or shown. A top-level
//     section is shown by name with its entry count only; a
//     section that is not an array or an object has no count.
//   • No field names inside a request are assumed. The report
//     schema is not documented on-device, so the decoder never
//     reads a per-request field by name; the single recognized
//     function below is matched by scanning every string value
//     for the identifier AppleLens documents in its README
//     (`VisualGeneration.PhotosEdit.Infill.1p` → Photos Clean Up,
//     high-quality infill). Anything else is reported only as a
//     section count, never as a named feature.
//   • The two request counts reuse `W7IntelligenceReport.decode`,
//     so this file cannot disagree with the merged W7 report view
//     about the same file.
//   • `.ips` / `.crash` / `.panic` files are not decoded here at
//     all: they go through `CrashDiagnostics.parseIPSData`, the
//     existing parser, and the view shows that result. This file
//     only decodes Intelligence Report JSON.
import Foundation

/// One top-level section of an Intelligence Report: its name and
/// how many entries it holds (`nil` when the section is neither
/// an array nor an object, so no count exists to report).
struct W7ReportLensSection: Equatable, Sendable {
    let name: String
    let entryCount: Int?
}

/// The readable summary of one imported Intelligence Report JSON.
/// `sections` is sorted by name so the display is deterministic
/// (JSON objects carry no order). `recognizedFunctions` holds only
/// identifiers matched by value scan, never invented names.
struct W7ReportLensSummary: Equatable, Sendable {
    let privateCloudComputeRequests: Int?
    let modelRequests: Int?
    let sections: [W7ReportLensSection]
    let recognizedFunctions: [String]

    /// The one function identifier AppleLens documents by name in
    /// its README (ReportLens §4.1): Photos Clean Up, the
    /// high-quality infill visual-generation task. The view maps
    /// this identifier to its human label; no other function is
    /// named, because no other mapping was verified.
    static let photosCleanUpIdentifier = "VisualGeneration.PhotosEdit.Infill.1p"

    /// The maximum string values scanned for a known identifier.
    /// A report larger than the 4 MiB file cap cannot reach this
    /// function (see `read`), so the scan stays bounded.
    static let maximumScannedStrings = 20_000
}

enum W7ReportLens {
    // The generic lens walks the complete JSON tree. Keep its smaller
    // budget separate from the field-limited Intelligence report reader.
    static let maximumBytes = 4 * 1024 * 1024
    /// Walks all strings only for small files. Large system reports go
    /// to the dedicated counts reader instead of a full-tree walk.
    static func read(_ url: URL) throws -> W7ReportLensSummary {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var buffer = Data()
            while buffer.count <= maximumBytes {
                let count = min(65_536, maximumBytes + 1 - buffer.count)
                guard let next = try handle.read(upToCount: count), !next.isEmpty else {
                    return try decode(buffer)
                }
                buffer.append(next)
            }
            throw W7IntelligenceReport.Failure.tooLarge
        } catch let failure as W7IntelligenceReport.Failure {
            throw failure
        } catch {
            throw W7IntelligenceReport.Failure.unreadable
        }
    }

    /// Decodes report bytes into a summary. Throws the same
    /// `W7IntelligenceReport.Failure` values as the merged W7
    /// report view, so one file cannot be "recognized" here and
    /// "unrecognized" there.
    static func decode(_ data: Data) throws -> W7ReportLensSummary {
        guard data.count <= maximumBytes else { throw W7IntelligenceReport.Failure.tooLarge }
        let counts = try W7IntelligenceReport.decode(data)
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw W7IntelligenceReport.Failure.malformedJSON
        }
        guard let root = object as? [String: Any] else {
            throw W7IntelligenceReport.Failure.unrecognized
        }
        let sections = root.map { key, value in
            W7ReportLensSection(name: key, entryCount: entryCount(of: value))
        }.sorted { left, right in left.name < right.name }
        let recognized = recognizedFunctions(in: root)
        return W7ReportLensSummary(
            privateCloudComputeRequests: counts.privateCloudComputeRequests,
            modelRequests: counts.modelRequests,
            sections: sections,
            recognizedFunctions: recognized)
    }

    /// The entry count of one top-level value: the element count
    /// for an array, the key count for an object, `nil` otherwise.
    /// The value itself is never returned or displayed.
    static func entryCount(of value: Any) -> Int? {
        if let array = value as? [Any] { return array.count }
        if let object = value as? [String: Any] { return object.count }
        return nil
    }

    /// Scans every string value in the report (bounded, depth
    /// capped) for the documented function identifiers. Only the
    /// identifiers in `knownIdentifiers` can ever be returned.
    static func recognizedFunctions(in root: [String: Any]) -> [String] {
        let knownIdentifiers = [W7ReportLensSummary.photosCleanUpIdentifier]
        var found: [String] = []
        var scanned = 0
        var stack: [Any] = [root]
        while let value = stack.popLast(), scanned < W7ReportLensSummary.maximumScannedStrings {
            switch value {
            case let text as String:
                scanned += 1
                for identifier in knownIdentifiers where text.contains(identifier) {
                    if !found.contains(identifier) { found.append(identifier) }
                }
            case let array as [Any]:
                stack.append(contentsOf: array)
            case let object as [String: Any]:
                stack.append(contentsOf: object.values)
            default:
                break
            }
        }
        return found.sorted()
    }
}
