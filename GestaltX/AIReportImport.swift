// SPDX-License-Identifier: GPL-3.0-only
//
//  AIReportImport.swift
//  Line I1 / 2-33: offline parsing of an exported
//  Apple_Intelligence_Report.json.
//
//  Parser shape follows Erosion-CN v1.0.19's
//  AppleIntelligenceDiagView report reader (Kianuni, GPL-3.0),
//  reimplemented for LilaShift: request records are collected
//  from the `modelRequests` / `requests` / `events` arrays, the
//  Private Cloud Compute set is collected from
//  `privateCloudComputeRequests`, and each request is labelled
//  on-device vs PCC by identifier match or pipeline marker.
//  Parsing is fully offline and read-only: the file is decoded
//  in memory, nothing is uploaded, and prompt/response payloads
//  are counted but never stored or displayed beyond what the
//  user opens in the source file itself. See
//  Licenses/ThirdPartyNotices.txt.

import Foundation

struct AIReportRequest: Identifiable, Equatable, Sendable {
    let id: String
    let useCase: String
    let isPCC: Bool
    let modelID: String
    let clientID: String
    let pipelineKind: String
    let timestamp: Date?
}

struct AIReportSummary: Equatable, Sendable {
    let fileName: String
    let requests: [AIReportRequest]
    let assetCount: Int
    /// A country/region code carried by the report itself, when
    /// present. This is the report's own claim, shown as such —
    /// the live measured code comes from the tri-channel check.
    let reportedCountryCode: String?

    var onDeviceCount: Int { requests.filter { !$0.isPCC }.count }
    var pccCount: Int { requests.filter { $0.isPCC }.count }
}

enum AIReportImport {
    static let maximumBytes = 32 * 1024 * 1024

    static func parse(data: Data, fileName: String) throws -> AIReportSummary {
        guard data.count <= maximumBytes else {
            throw NSError(domain: "LilaShift.AIReport", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("The report file is too large to parse offline."),
            ])
        }
        let raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        var rawRequests: [[String: Any]] = []
        var topPCC: [[String: Any]] = []
        var assetCount = 0
        var country: String?

        if let dict = raw as? [String: Any] {
            for key in ["modelRequests", "requests", "events"] {
                if let arr = dict[key] as? [[String: Any]] { rawRequests.append(contentsOf: arr) }
            }
            if let arr = dict["privateCloudComputeRequests"] as? [[String: Any]] {
                topPCC.append(contentsOf: arr)
            }
            if let arr = dict["assets"] as? [[String: Any]] { assetCount = arr.count }
            for key in ["countryCode", "country", "region", "locale"] {
                if let value = dict[key] as? String, !value.isEmpty {
                    country = value
                    break
                }
            }
        } else if let arr = raw as? [[String: Any]] {
            rawRequests = arr
        } else {
            throw NSError(domain: "LilaShift.AIReport", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L("The selected file is not a valid Apple Intelligence report structure."),
            ])
        }

        var pccIDs = Set<String>()
        for entry in topPCC {
            for key in ["requestId", "modelRequestIdentifier", "parentRequestId", "identifier"] {
                if let value = (entry[key] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                    pccIDs.insert(value)
                }
            }
        }

        var parsed: [AIReportRequest] = []
        for (index, item) in rawRequests.enumerated() {
            let id = (item["identifier"] as? String)
                ?? (item["id"] as? String)
                ?? (item["requestId"] as? String)
                ?? "req-\(index + 1)"
            let useCase = (item["useCase"] as? String)
                ?? (item["useCaseIdentifier"] as? String)
                ?? (item["feature"] as? String)
                ?? L("Unknown use case")
            let modelID = (item["modelIdentifier"] as? String)
                ?? (item["model"] as? String) ?? ""
            let clientID = (item["clientIdentifier"] as? String)
                ?? (item["client"] as? String) ?? ""
            let pipeline = (item["pipelineKind"] as? String)
                ?? (item["pipeline"] as? String) ?? ""
            let isPCC = pccIDs.contains(id)
                || pipeline.lowercased().contains("privatecloud")
                || pipeline.lowercased().contains("pcc")
            parsed.append(AIReportRequest(
                id: id, useCase: useCase, isPCC: isPCC, modelID: modelID,
                clientID: clientID, pipelineKind: pipeline,
                timestamp: parseTimestamp(item["timestamp"] ?? item["date"]
                    ?? item["createdAt"] ?? item["startTime"])))
        }
        return AIReportSummary(fileName: fileName, requests: parsed,
                               assetCount: assetCount, reportedCountryCode: country)
    }

    private static func parseTimestamp(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            let seconds = number.doubleValue
            return Date(timeIntervalSince1970: seconds > 1e12 ? seconds / 1000 : seconds)
        }
        if let text = value as? String {
            let iso = ISO8601DateFormatter()
            if let date = iso.date(from: text) { return date }
            let plain = DateFormatter()
            plain.locale = Locale(identifier: "en_US_POSIX")
            plain.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return plain.date(from: text)
        }
        return nil
    }
}
