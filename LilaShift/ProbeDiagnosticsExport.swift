// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ZIPFoundation

/// Diagnostic export for probe mode (checklist item 161), merged into
/// the existing diagnostics system: the export is produced here as a
/// ZIP in the same archive format the backup engine uses, and is
/// surfaced from the existing diagnostics centre — no second
/// diagnostics system is created.
///
/// Privacy rules: config samples are OFF by default and only included
/// when the caller explicitly opts in; every text payload passes the
/// redactor before it enters the ZIP (tokens, credential-looking
/// values and account identifiers inside paths are masked).
enum ProbeDiagnosticsExport {
    static func redact(_ text: String) -> String {
        var output = text
        let patterns: [(String, String)] = [
            // Bearer / token assignments and long hex/base64 secrets.
            ("(?i)(token|secret|password|passwd|api[_-]?key|authorization)\\s*[:=]\\s*[^\\s,;\"']+", "$1: <redacted>"),
            ("(?i)bearer\\s+[A-Za-z0-9._\\-]+", "Bearer <redacted>"),
            ("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "<email>"),
            // Account identifiers inside container paths.
            ("/Containers/Data/Application/[0-9A-Fa-f-]{36}", "/Containers/Data/Application/<container>"),
            ("/var/mobile/Containers/Data/Application/[0-9A-Fa-f-]{36}", "/var/mobile/Containers/Data/Application/<container>"),
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                output = regex.stringByReplacingMatches(
                    in: output, range: NSRange(output.startIndex..., in: output),
                    withTemplate: replacement)
            }
        }
        return output
    }

    /// Builds the export ZIP and returns its file URL. `report` and
    /// `log` are the existing diagnostics centre's payloads; the probe
    /// summary is generated from the latest scan state the caller
    /// passes in. Config samples default to excluded.
    static func makeExport(report: String, log: String, probeSummary: String,
                           includeConfigSamples: Bool = false,
                           configSamples: [String: Data] = [:]) throws -> URL {
        var members: [(String, Data)] = [
            ("report.txt", Data(redact(report).utf8)),
            ("log.txt", Data(redact(log).utf8)),
            ("probe-summary.txt", Data(redact(probeSummary).utf8)),
        ]
        if includeConfigSamples {
            for (name, data) in configSamples.sorted(by: { $0.key < $1.key }) {
                // Text samples are redacted; binary samples are only
                // included byte-for-byte when explicitly opted in.
                if let text = String(data: data, encoding: .utf8) {
                    members.append(("samples/" + name, Data(redact(text).utf8)))
                } else {
                    members.append(("samples/" + name, data))
                }
            }
        }
        let privacy: [String: Any] = [
            "configSamplesIncluded": includeConfigSamples,
            "sampleSource": includeConfigSamples ? "user_opted_in" : "none",
            "redactionApplied": true,
        ]
        let privacyData = try JSONSerialization.data(withJSONObject: privacy, options: [.prettyPrinted, .sortedKeys])
        members.append(("privacy.json", privacyData))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift-Diagnostics-\(UUID().uuidString).zip")
        let archive = try Archive(url: url, accessMode: .create)
        for (name, data) in members {
            try archive.addEntry(with: name, type: .file,
                                 uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { offset, count in
                let start = Int(offset)
                let end = min(start + count, data.count)
                guard start < end else { return Data() }
                return data.subdata(in: start..<end)
            }
        }
        return url
    }
}
