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

    // MARK: - Probe state

    @State private var egressInfo: W5EgressInfo?
    @State private var egressError: String?
    @State private var traceLanes: [W7TraceLaneResult] = []
    @State private var quicResults: [W7QUICResult] = []
    @State private var tlsResults: [W7TLSResult] = []
    @Environment(\.scenePhase) private var scenePhase
    @State private var probeRun = ProbeRunTicket()
    @State private var probeCancelled = false
    @State private var probeTask: Task<Void, Never>?
    private var probeRunning: Bool { probeRun.isRunning }

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: .leading, spacing: GlassTokens.cardSpacing) {
                if tool == .all || tool == .report {
                    HStack(spacing: GlassTokens.rowSpacing) {
                        GlassIconPedestal(systemImage: "doc.text.magnifyingglass", tint: .gestaltAccent, size: GlassTokens.iconSize)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Transparent report decoder"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(L("Import a report or log file to decode it on this device. Nothing is uploaded."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    reportSection
                }
                if tool == .all { Divider() }
                if tool == .all || tool == .translator { translatorSection }
                if tool == .all { Divider() }
                if tool == .all || tool == .probe {
                    probeSection
                    Divider()
                    Text(L("The probe only measures what this app can reach. It does not read system proxy settings and cannot judge Fake-IP addresses."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .fileImporter(
            isPresented: $choosingFile,
            allowedContentTypes: [.json, .plainText, .data]
        ) { result in
            switch result {
            case .success(let url):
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
            case .failure:
                reportSummary = nil
                reportItem = nil
                reportTranslations = nil
                reportError = L("Could not read this file.")
            }
        }
        .onDisappear { stopProbe() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stopProbe() }
        }
    }

    // MARK: - Report decoder state (continued below)

    private var reportSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Transparent report decoder"))
                .font(.headline)
                .foregroundStyle(.primary)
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

    // MARK: - Egress / QUIC / TLS probe

    private var probeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Egress, QUIC and TLS probe"))
                .font(.headline)
                .foregroundStyle(.primary)
            HStack(spacing: 12) {
                Button(probeRunning ? L("Loading…") : L("Run the probe")) {
                    startProbe()
                }
                .font(.subheadline)
                .disabled(probeRunning)
                if probeRunning {
                    ProgressView()
                    Button(L("Stop")) { stopProbe() }
                }
            }
            if probeCancelled {
                Text(AL("Probe cancelled")).font(.caption).foregroundStyle(.secondary)
            }
            if let info = egressInfo {
                HStack(spacing: 8) {
                    Text(L("Public IP") + ":")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(info.publicIP)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.primary)
                }
                if let prefix = info.prefix {
                    HStack(spacing: 8) {
                        Text(L("Announced Prefix") + ":")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(prefix)
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.primary)
                    }
                }
                ForEach(info.origins, id: \.asn) { origin in
                    let asnLabel = "AS" + String(origin.asn)
                    HStack(spacing: 8) {
                        Text(asnLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(origin.holder ?? L("Holder unknown"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if let error = egressError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if !traceLanes.isEmpty {
                Text(AL("HTTPS exit observations, not route hops")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(traceLanes, id: \.host) { lane in
                HStack(spacing: 8) {
                    Text(lane.host)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if let ip = lane.ip {
                        Text(ip)
                            .font(.caption.monospaced())
                            .foregroundStyle(.primary)
                    }
                    if let country = lane.country {
                        Text(country)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let error = lane.error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            if !quicResults.isEmpty {
                Text(AL("QUIC handshake")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(quicResults, id: \.host) { (result: W7QUICResult) in
                HStack(spacing: 8) {
                    Text(result.host)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Text(quicOutcomeText(result.outcome))
                        .font(.subheadline)
                        .foregroundStyle(result.outcome == .connected || result.outcome == .cancelled ? Color.secondary : Color.red)
                    if let elapsed = result.elapsed {
                        Text(W5NetworkProbeFormatting.milliseconds(elapsed))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !tlsResults.isEmpty {
                Text(AL("HTTPS and TLS trust")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(tlsResults, id: \.host) { result in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(result.host)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        if let status = result.statusCode {
                            Text(String(status))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if result.possibleMitM {
                            Text(L("Possible proxy intercept"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                    }
                    if let leaf = result.certificates.first {
                        Text(leaf.subject + " · " + (leaf.issuer ?? L("Unknown")))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let error = result.error, result.certificates.isEmpty {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func quicOutcomeText(_ outcome: W7QUICOutcome) -> String {
        switch outcome {
        case .connected:
            return L("Connected")
        case .timeout:
            return L("Timeout")
        case .cancelled:
            return AL("Probe cancelled")
        case .failed(let error):
            return L("Failed") + ": " + error
        }
    }

    private func startProbe() {
        stopProbe()
        probeCancelled = false
        egressInfo = nil
        egressError = nil
        traceLanes = []
        quicResults = []
        tlsResults = []
        let ticket = probeRun.begin()
        probeTask = Task {
            defer { if probeRun.finish(ticket) { probeTask = nil } }
            do {
                let result = try await W5RIPEstatClient().egressInfo()
                guard !Task.isCancelled, probeRun.accepts(ticket) else { return }
                egressInfo = result
            } catch {
                guard !Task.isCancelled, probeRun.accepts(ticket) else { return }
                egressError = error.localizedDescription
            }
            let exit = await W7EgressProbe.traceLanes()
            guard !Task.isCancelled, probeRun.accepts(ticket) else { return }
            traceLanes = exit

            let quic = await W7EgressProbe.probeAllQUIC()
            guard !Task.isCancelled, probeRun.accepts(ticket) else { return }
            quicResults = quic

            let tls = await W7EgressProbe.probeAllTLS()
            guard !Task.isCancelled, probeRun.accepts(ticket) else { return }
            tlsResults = tls
        }
    }

    private func stopProbe() {
        if probeRun.isRunning { probeCancelled = true }
        probeRun.cancel()
        probeTask?.cancel()
        probeTask = nil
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
