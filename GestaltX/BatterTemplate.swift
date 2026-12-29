// SPDX-License-Identifier: GPL-3.0-only
// .batter template support (line I2, 3-15), implemented from the
// publicly documented format (Nugget documentation.md, AGPL-3.0
// project — format reference only, no code copied):
// a .batter file is a ZIP archive containing a `config.json`
// header (title / author / domain / format_version / options)
// plus the file structure to restore under that domain.
// Option types: replace / set / remove / picker / bundle_id.
// Templates naming a `Sparserestore-` domain are refused: that
// restore channel is not one of LilaShift's write paths.
// Applying rides the existing write paths only: PosterBoard
// domain templates go through the wallpaper pack importer
// (descriptor structure, plan-then-verify install); any other
// domain is reported as unsupported instead of being faked.
import Foundation
import SwiftUI
import ZIPFoundation

struct BatterOption: Equatable {
    var type: String
    var label: String
    var files: [String]
}

struct BatterTemplate: Equatable {
    var title: String
    var author: String
    var domain: String
    var formatVersion: String
    var description: String?
    var options: [BatterOption]
    var entries: [String]

    static let knownOptionTypes: Set<String> = ["replace", "set", "remove", "picker", "bundle_id"]
    static let posterBoardDomain = "AppDomain-com.apple.PosterBoard"

    var isPosterBoard: Bool { domain == Self.posterBoardDomain }
}

enum BatterTemplateError: LocalizedError {
    case notAZip, missingConfig, badConfig(String), unsupportedDomain(String), sparseRestoreRefused
    var errorDescription: String? {
        switch self {
        case .notAZip: return L("The file is not a readable ZIP archive (.batter).")
        case .missingConfig: return L("The .batter file has no config.json at its root.")
        case .badConfig(let detail): return String(format: L("Invalid .batter config: %@"), detail)
        case .unsupportedDomain(let domain):
            return String(format: L("This template targets %@, which has no write path in this app. Only PosterBoard templates can be applied here."), domain)
        case .sparseRestoreRefused:
            return L("This template uses a Sparserestore domain. That restore channel is not supported, so the template was refused.")
        }
    }
}

enum BatterTemplateParser {
    static func parse(data: Data) throws -> BatterTemplate {
        guard let archive = try? Archive(data: data, accessMode: .read) else {
            throw BatterTemplateError.notAZip
        }
        let entries = archive.map { $0.path }
        guard let configEntry = archive["config.json"] else {
            throw BatterTemplateError.missingConfig
        }
        var configData = Data()
        _ = try archive.extract(configEntry) { configData.append($0) }
        guard let root = try? JSONSerialization.jsonObject(with: configData),
              let config = root as? [String: Any] else {
            throw BatterTemplateError.badConfig("config.json is not a JSON object")
        }
        func requiredString(_ key: String) throws -> String {
            guard let value = config[key] as? String, !value.isEmpty else {
                throw BatterTemplateError.badConfig("missing \(key)")
            }
            return value
        }
        let title = try requiredString("title")
        let author = try requiredString("author")
        let domain = try requiredString("domain")
        if domain.hasPrefix("Sparserestore-") { throw BatterTemplateError.sparseRestoreRefused }
        let formatVersion: String
        if let string = config["format_version"] as? String { formatVersion = string }
        else if let number = config["format_version"] as? NSNumber { formatVersion = number.stringValue }
        else { throw BatterTemplateError.badConfig("missing format_version") }
        guard formatVersion == "1" || formatVersion == "2" else {
            throw BatterTemplateError.badConfig("format_version \(formatVersion) is not supported")
        }
        var options: [BatterOption] = []
        for raw in (config["options"] as? [[String: Any]]) ?? [] {
            guard let type = raw["type"] as? String,
                  BatterTemplate.knownOptionTypes.contains(type) else {
                throw BatterTemplateError.badConfig("unknown option type \(raw["type"] as? String ?? "?")")
            }
            guard let label = raw["label"] as? String else {
                throw BatterTemplateError.badConfig("an option has no label")
            }
            var files = raw["files"] as? [String] ?? []
            if type == "picker" {
                for sub in (raw["options"] as? [[String: Any]]) ?? [] {
                    files += sub["files"] as? [String] ?? []
                }
            }
            // Every referenced payload file must be inside the archive.
            for file in files where !entries.contains(file) {
                throw BatterTemplateError.badConfig("option \"\(label)\" references missing file \(file)")
            }
            options.append(BatterOption(type: type, label: label, files: files))
        }
        return BatterTemplate(
            title: title, author: author, domain: domain,
            formatVersion: formatVersion,
            description: config["description"] as? String,
            options: options, entries: entries)
    }
}

struct BatterTemplatesView: View {
    @State private var importing = false
    @State private var template: BatterTemplate?
    @State private var sourceURL: URL?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Text(L("Import a .batter template file. The whole file is parsed and validated first; a template that fails validation is rejected with the reason and nothing is written."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(L("Import .batter Template")) { importing = true }
            }
            if let template {
                Section {
                    LabeledContent(L("Title"), value: template.title)
                    LabeledContent(L("Author"), value: template.author)
                    LabeledContent(L("Domain"), value: template.domain)
                    LabeledContent(L("Format Version"), value: template.formatVersion)
                    ForEach(Array(template.options.enumerated()), id: \.offset) { _, option in
                        LabeledContent(option.label, value: option.type)
                    }
                }
                Section {
                    if template.isPosterBoard {
                        Button(L("Apply Template")) { applyPosterBoard() }
                    } else {
                        Text(BatterTemplateError.unsupportedDomain(template.domain).errorDescription ?? "")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle(L("Templates"))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .data]) { result in
            guard case .success(let url) = result,
                  url.startAccessingSecurityScopedResource() else { return }
            defer { url.stopAccessingSecurityScopedResource() }
            do {
                let data = try Data(contentsOf: url)
                template = try BatterTemplateParser.parse(data: data)
                sourceURL = url
                message = nil
            } catch { message = error.localizedDescription; template = nil }
        }
    }

    private func applyPosterBoard() {
        guard let sourceURL else { return }
        let url = sourceURL
        Task.detached {
            do {
                _ = try CustomizationStore().importWallpaper(url)
                await MainActor.run { message = L("Template imported into the wallpaper library. Apply it from the wallpaper page.") }
            } catch {
                await MainActor.run { message = error.localizedDescription }
            }
        }
    }
}
