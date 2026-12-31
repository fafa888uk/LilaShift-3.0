// SPDX-License-Identifier: GPL-3.0-only
// W7 AppleLens card (LilaShift 5.0.0, Wave 2) — SwiftUI display
// for the three AppleLens iOS-subset tools: the transparent
// report decoder, the structured fault translator, and the
// egress / QUIC / TLS probe.
//
// The card only shows measured or imported values. A timeout is
// shown as a timeout, a missing count as a dash, and a file the
// decoder does not recognize as an error — never as a made-up
// result. Report contents are never displayed: only section
// names with entry counts, and the one documented function
// identifier AppleLens names in its README. The probe states its
// limits on screen: it does not read system proxy settings and
// cannot judge Fake-IP addresses.
import SwiftUI
import UniformTypeIdentifiers

/// The classic diagnostics card shows all three sections. Aurora
/// destinations open only the requested section, using the same implementation.
@MainActor
struct W7AppleLensCard: View {
    enum Tool: Equatable { case all, report, translator, probe }
    let tool: Tool

    init(tool: Tool = .all) {
        self.tool = tool
    }

    // MARK: - Report decoder state

    @State private var choosingFile = false
    @State private var reportRequest: ReportOpenRequest?
    @State private var reportFileName: String?
    @State private var reportSummary: W7ReportLensSummary?
    @State private var reportItem: DiagnosticReportItem?
    @State private var reportTranslations: [W7FaultTranslation]?
    @State private var reportError: String?

    private struct ReportOpenRequest: Identifiable, Sendable {
        let id = UUID()
        let url: URL
    }

    // MARK: - Translator state

    @State private var logText = ""
    @State private var translations: [W7FaultTranslation]?
    @State private var showingSample = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if tool == .all || tool == .report {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L("Import a report or log file to decode it on this device. Nothing is uploaded."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        reportSection
                    }
                }
            }
            if tool == .all || tool == .translator { LilaGlassCard { translatorSection } }
            if tool == .all || tool == .probe { W7EndpointDashboard() }
        }
        .fileImporter(
            isPresented: $choosingFile,
            allowedContentTypes: [.json, .plainText, .data]
        ) { result in
            switch result {
            case .success(let url):
                reportSummary = nil
                reportFileName = nil
                reportItem = nil
                reportTranslations = nil
                reportError = nil
                reportRequest = ReportOpenRequest(url: url)
            case .failure:
                reportError = L("Could not read this file.")
            }
        }
        .task(id: reportRequest?.id) {
            guard let opened = reportRequest else { return }
            let outcome = await Task.detached(priority: .userInitiated) {
                W7AppleLensFileDecoding.decodeFile(at: opened.url)
            }.value
            guard !Task.isCancelled, reportRequest?.id == opened.id else { return }
            reportRequest = nil
            reportFileName = opened.url.lastPathComponent
            switch outcome {
            case .summary(let summary):
                reportSummary = summary
                reportItem = nil
                reportTranslations = nil
                reportError = nil
            case .crash(let item):
                reportSummary = nil
                reportItem = item
                reportTranslations = nil
                reportError = nil
            case .log(let found):
                reportSummary = nil
                reportItem = nil
                reportTranslations = found
                reportError = nil
            case .largeReport:
                reportError = LilaCopy.localized("通用阅读器限 4 MiB。Apple 智能 JSON 请点上方「智能报告教程与摘要导出」，支持 32 MiB。", "General reader limit: 4 MiB. For Apple Intelligence JSON, use the guide above for files up to 32 MiB.")
            case .failure:
                reportSummary = nil
                reportItem = nil
                reportTranslations = nil
                reportError = L("Could not read this file.")
            }
        }
    }

    // MARK: - Report decoder state (continued below)

    private var reportSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Transparent report decoder"))
                .font(.headline)
                .foregroundStyle(.primary)
            NavigationLink {
                W7IntelligenceReportView()
            } label: {
                Label(LilaCopy.localized("智能报告教程与摘要导出", "Intelligence report guide and export"), systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline)
            }
            Button(L("Choose a file")) { choosingFile = true }
                .font(.subheadline)
            if reportRequest != nil {
                ProgressView()
            }
            if let fileName = reportFileName {
                Text(fileName)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let summary = reportSummary {
                reportSummaryView(summary)
            } else if let item = reportItem {
                reportCrashView(item)
            } else if let found = reportTranslations {
                W7FaultTranslationList(translations: found, showingSample: false)
            } else if let error = reportError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else {
                Text(L("No file chosen yet."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func reportSummaryView(_ summary: W7ReportLensSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Report sections"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            ForEach(summary.sections, id: \.name) { section in
                HStack(spacing: 8) {
                    Text(section.name)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(section.entryCount.map { String($0) } ?? "—")
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            if summary.recognizedFunctions.contains(W7ReportLensSummary.photosCleanUpIdentifier) {
                Text(L("Photos Clean Up (high-quality infill)"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func reportCrashView(_ item: DiagnosticReportItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.processName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(item.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(item.fileName)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Fault translator

    private var translatorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Fault translator"))
                .font(.headline)
                .foregroundStyle(.primary)
            Text(L("Paste system log text to translate it."))
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $logText)
                .font(.system(.caption, design: .monospaced))
                .disableAutocorrection(true)
                .textInputAutocapitalization(.never)
                .frame(minHeight: 120)
            HStack(spacing: 12) {
                Button(L("Translate pasted text")) {
                    showingSample = false
                    translations = W7FaultTranslator.translate(logText)
                }
                .font(.subheadline)
                .disabled(logText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(L("Load the sample log")) {
                    logText = W7FaultTranslator.sampleLog
                    showingSample = true
                    translations = W7FaultTranslator.translate(logText)
                }
                .font(.subheadline)
            }
            if let found = translations {
                W7FaultTranslationList(translations: found, showingSample: showingSample)
            }
        }
    }

}

/// The shared rendering of translator results, used by the
/// translator section and by imported `.log` / `.txt` files.
private struct W7FaultTranslationList: View {
    let translations: [W7FaultTranslation]
    let showingSample: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showingSample {
                Text(L("This is a built-in sample, not a real log."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if translations.isEmpty {
                Text(L("No known fault pattern was found in this text."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(translations) { translation in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(translation.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(translation.severity.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(translation.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let progress = translation.uafProgress {
                        uafProgressView(progress)
                    }
                    ForEach(translation.evidence, id: \.self) { line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func uafProgressView(_ progress: W7UAFProgress) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(L("Model download progress") + ":")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(progress.progressFraction.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.primary)
            }
            if !progress.components.isEmpty {
                Text(progress.components.joined(separator: ", "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// File decoding for the ReportLens card, at file scope on
/// purpose: the card is `@MainActor`, but decoding runs in a
/// detached task, so it must not be main-actor isolated.
private enum W7AppleLensFileDecoding {
    enum DecodedFile {
        case summary(W7ReportLensSummary)
        case crash(DiagnosticReportItem)
        case log([W7FaultTranslation])
        case failure
        case largeReport
    }

    /// Decodes one user-chosen file by extension: JSON goes to
    /// ReportLens, `.ips` / `.crash` / `.panic` to the existing
    /// crash parser, `.log` / `.txt` to the fault translator.
    /// Anything else is a failure, never a guessed decode.
    static func decodeFile(at url: URL) -> DecodedFile {
        switch url.pathExtension.lowercased() {
        case "json":
            do {
                return .summary(try W7ReportLens.read(url))
            } catch W7IntelligenceReport.Failure.tooLarge {
                return .largeReport
            } catch {
                return .failure
            }
        case "ips", "crash", "panic":
            guard let item = readIPSItem(at: url) else { return .failure }
            return .crash(item)
        case "log", "txt":
            guard let text = readLogText(at: url) else { return .failure }
            return .log(W7FaultTranslator.translate(text))
        default:
            return .failure
        }
    }

    private static func readIPSItem(at url: URL) -> DiagnosticReportItem? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize,
              let modifiedDate = values.contentModificationDate,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 262_144)) ?? Data()
        return CrashDiagnostics.parseIPSData(
            head, fileName: url.lastPathComponent,
            modifiedDate: modifiedDate, fileSize: Int64(size), fileURL: url)
    }

    private static func readLogText(at url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1_048_576), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
