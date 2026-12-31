// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A narrow, on-device summary of user-selected Apple Intelligence Report JSON.
/// This is not signature verification and does not retain prompts or other fields.
struct W7IntelligenceReport: Equatable, Sendable {
    let details: AIReportSummary
    var privateCloudComputeRequests: Int? { details.metadataCount }
    var modelRequests: Int? { details.modelCount }
    var hasActivity: Bool { (modelRequests ?? 0) > 0 || (privateCloudComputeRequests ?? 0) > 0 }

    enum Failure: Error, Equatable {
        case unreadable
        case tooLarge
        case malformedJSON
        case unrecognized
        case invalidRequestList
        case tooManyRecords, summaryOnly
    }

    static let maximumBytes = AIReportImport.maximumBytes
    static let exportFormat = "LilaShift.IntelligenceCounts.v1"

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw Failure.unreadable }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        do {
            try Task.checkCancellation()
            let properties = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard properties.isRegularFile != false else { throw Failure.unreadable }
            if let size = properties.fileSize, size > maximumBytes { throw Failure.tooLarge }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var buffer = Data()
            while buffer.count <= maximumBytes {
                try Task.checkCancellation()
                let count = min(65_536, maximumBytes + 1 - buffer.count)
                guard let next = try handle.read(upToCount: count), !next.isEmpty else {
                    return try decode(buffer)
                }
                buffer.append(next)
            }
            throw Failure.tooLarge
        } catch is CancellationError { throw CancellationError() }
        catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreadable
        }
    }

    static func decode(_ data: Data) throws -> Self {
        Self(details: try AIReportImport.parse(data: data))
    }

    /// Never export a source dictionary, path, time, use case or identifier.
    /// Missing fields remain missing; a present empty section has count zero.
    func exportedCounts() throws -> Data {
        struct Counts: Encodable {
            let format: String
            let compatibilityInput: Bool
            let modelRecords: Int?
            let cloudMetadataRecords: Int?
            let modelCloud: Int?
            let modelLocal: Int?
            let modelUnknown: Int?
        }
        let counts = Counts(format: Self.exportFormat, compatibilityInput: details.compatibility,
                            modelRecords: modelRequests, cloudMetadataRecords: privateCloudComputeRequests,
                            modelCloud: modelRequests.map { _ in details.pccCount },
                            modelLocal: modelRequests.map { _ in details.onDeviceCount },
                            modelUnknown: modelRequests.map { _ in details.unknownCount })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(counts)
    }
}
