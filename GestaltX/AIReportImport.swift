// SPDX-License-Identifier: GPL-3.0-only
//
//  AIReportImport.swift
//  Line I1 / 2-33: offline parsing of an exported
//  Apple_Intelligence_Report.json.
//
//  Parser shape follows Erosion-CN v1.0.19's
//  AppleIntelligenceDiagView report reader (Kianuni, GPL-3.0),
//  reimplemented for LilaShift. See Licenses/ThirdPartyNotices.txt.
//  Read known fields only. Missing execution evidence is unknown, not
//  on-device. Model rows and PCC metadata describe overlapping activity.
import Foundation

struct AIReportRequest: Identifiable, Equatable, Sendable {
    enum Execution: Equatable, Sendable { case privateCloud, onDevice, unknown }
    let id: Int
    let useCase: String?
    let execution: Execution
    var isPCC: Bool { execution == .privateCloud }
}

struct AIReportSummary: Equatable, Sendable {
    var modelCount: Int?
    var metadataCount: Int?
    var onDeviceCount = 0
    var pccCount = 0
    var unknownCount = 0
    var reportedCountryCode: String?
    var preview: [AIReportRequest] = []
    var compatibility = false
}

enum AIReportImport {
    static let maximumBytes = 32 * 1024 * 1024
    static let maximumRows = 100_000
    private typealias Failure = W7IntelligenceReport.Failure

    static func parse(data: Data) throws -> AIReportSummary {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        try Task.checkCancellation()
        do { return try JSONDecoder().decode(Envelope.self, from: data).result }
        catch let error as Failure { throw error }
        catch is CancellationError { throw CancellationError() }
        catch DecodingError.dataCorrupted { throw Failure.malformedJSON }
        catch { throw Failure.invalidRequestList }
    }

    private enum Section: String, CodingKey {
        case modelRequests, privateCloudComputeRequests
        case requests, events, countryCode, region, format
    }

    private enum Field: String, CodingKey {
        case requestId, modelRequestIdentifier, parentRequestId, identifier, id
        case executionEnvironment, pipelineKind, pipeline
        case useCase, useCaseIdentifier, feature
    }

    private struct Envelope: Decodable {
        let result: AIReportSummary

        private static func string(_ fields: KeyedDecodingContainer<Field>, _ keys: [Field]) -> String? {
            for key in keys {
                guard let value = try? fields.decode(String.self, forKey: key), value.utf8.count <= 256 else { continue }
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
            return nil
        }

        private static func collect(_ entries: inout UnkeyedDecodingContainer,
                                    cloudIDs: Set<String>, summary: inout AIReportSummary) throws {
            var hasEvidence = false
            while !entries.isAtEnd {
                guard entries.currentIndex < AIReportImport.maximumRows else { throw Failure.tooManyRecords }
                try Task.checkCancellation()
                let fields = try entries.nestedContainer(keyedBy: Field.self)
                let environment = Self.string(fields, [.executionEnvironment])?.lowercased()
                let pipeline = Self.string(fields, [.pipelineKind, .pipeline])?.lowercased()
                let matchedID = [Field.identifier, .id, .requestId, .modelRequestIdentifier].contains { key in
                    guard let id = Self.string(fields, [key]) else { return false }
                    return cloudIDs.contains(id)
                }
                let cloud = matchedID || environment == "privatecloudcompute"
                    || pipeline == "privatecloudcompute" || pipeline == "pcc"
                let local = environment == "ondevice" || environment == "on-device"
                let execution: AIReportRequest.Execution
                if cloud == local { execution = .unknown; summary.unknownCount += 1 }
                else if cloud { execution = .privateCloud; summary.pccCount += 1 }
                else { execution = .onDevice; summary.onDeviceCount += 1 }
                if local || cloud { hasEvidence = true }
                if summary.preview.count < 20 {
                    let useCase = Self.string(fields, [.useCaseIdentifier, .useCase, .feature])
                    summary.preview.append(.init(id: entries.currentIndex, useCase: useCase, execution: execution))
                }
            }
            if summary.compatibility && !hasEvidence { throw Failure.unrecognized }
            summary.modelCount = entries.currentIndex
        }

        init(from decoder: Decoder) throws {
            var summary = AIReportSummary()
            var cloudIDs = Set<String>()
            let models: Section
            guard let root = try? decoder.container(keyedBy: Section.self) else {
                guard var entries = try? decoder.unkeyedContainer() else { throw Failure.unrecognized }
                summary.compatibility = true
                try Self.collect(&entries, cloudIDs: [], summary: &summary)
                result = summary
                return
            }
            if (try? root.decode(String.self, forKey: .format)) == W7IntelligenceReport.exportFormat {
                throw Failure.summaryOnly
            }
            if root.contains(.modelRequests) || root.contains(.privateCloudComputeRequests) {
                models = .modelRequests
            } else if root.contains(.requests) || root.contains(.events) {
                summary.compatibility = true
                models = root.contains(.requests) ? .requests : .events
            } else { throw Failure.unrecognized }
            for key in [Section.countryCode, .region] {
                guard let raw = try? root.decode(String.self, forKey: key), raw.utf8.count == 2,
                      raw.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { continue }
                summary.reportedCountryCode = raw.uppercased()
                break
            }
            if root.contains(.privateCloudComputeRequests) {
                var metadata = try root.nestedUnkeyedContainer(forKey: .privateCloudComputeRequests)
                while !metadata.isAtEnd {
                    guard metadata.currentIndex < AIReportImport.maximumRows else { throw Failure.tooManyRecords }
                    try Task.checkCancellation()
                    let fields = try metadata.nestedContainer(keyedBy: Field.self)
                    for key in [Field.modelRequestIdentifier, .requestId, .parentRequestId, .identifier] {
                        if let id = Self.string(fields, [key]) { cloudIDs.insert(id) }
                    }
                }
                summary.metadataCount = metadata.currentIndex
            }
            if root.contains(models) {
                var entries = try root.nestedUnkeyedContainer(forKey: models)
                try Self.collect(&entries, cloudIDs: cloudIDs, summary: &summary)
            }
            result = summary
        }
    }
}
