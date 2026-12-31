// SPDX-License-Identifier: GPL-3.0-only
// IPA Audit — SwiftUI audit page (W3).
//
// The user picks an IPA with the document picker; the scan runs
// in a detached task with real progress and a cancel button, and
// the report exports as JSON / Markdown / plain text through the
// system share sheet. FairPlay-encrypted binaries are skipped
// with an explicit note (never silently treated as clean), and
// the page states what this audit does NOT do: it never lists
// installed apps, never talks lockdownd, and never reads another
// app's container — iOS sandbox rules, not a missing feature.
import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers

/// One active user request. Selection, cancellation and navigation invalidate stale callbacks.
@MainActor
final class IPAAuditSession: ObservableObject {
    @Published private(set) var report: IPAAuditReport?
    @Published private(set) var progress: (value: Double, label: String)?
    @Published var errorMessage: String?
    @Published var shareExport: TemporaryExport?
    @Published private(set) var exporting = false
    private var worker: Task<Void, Never>?
    private var revision = UUID()

    func stop() {
        revision = UUID()
        worker?.cancel()
        worker = nil
        progress = nil
        exporting = false
    }

    func begin(_ url: URL) {
        stop()
        let token = revision
        errorMessage = nil
        report = nil
        progress = (0, L("Scanning…"))
        let version = IPAAuditOSVersion(string: UIDevice.current.systemVersion)
        let update: @MainActor @Sendable (Double, String) -> Void = { [weak self] value, label in
            guard let self, self.revision == token, let current = self.progress, value >= current.value else { return }
            self.progress = (value, label)
        }
        let complete: @MainActor @Sendable (IPAAuditReport?, String?) -> Void = { [weak self] result, error in
            guard let self, self.revision == token else { return }
            self.stop()
            self.report = result
            self.errorMessage = error
        }
        worker = Task.detached(priority: .userInitiated) {
            do {
                var lastTick = -Double.infinity
                let result = try IPAAuditScanner.auditPicked(url: url, deviceOSVersion: version) { value, label in
                    let now = ProcessInfo.processInfo.systemUptime
                    guard !Task.isCancelled, now - lastTick >= 0.1 else { return }
                    lastTick = now
                    Task { @MainActor in update(value, label) }
                }
                if !Task.isCancelled { await complete(result, nil) }
            } catch {
                if !Task.isCancelled {
                    let reason = (error as? IPAAuditError)?.message ?? LilaCopy.localized(
                        "读取文件失败，请先将完整 IPA 下载到「我的 iPhone」或「我的 iPad」，再重新选择。",
                        "Download the complete IPA to local storage in Files, then choose it again.")
                    await complete(nil, reason)
                }
            }
        }
    }

    enum Output: String, Sendable { case json, md, txt }

    func share(_ format: Output) {
        guard let report, worker == nil else { return }
        let token = revision
        errorMessage = nil
        exporting = true
        let finish: @MainActor @Sendable (TemporaryExport?) -> Void = { [weak self] output in
            guard let self, self.revision == token else { output?.cleanUp(); return }
            self.stop()
            self.shareExport = output
            if output == nil { self.errorMessage = L("The report could not be generated.") }
        }
        worker = Task.detached(priority: .utility) {
            do {
                let data: Data
                switch format {
                case .json: data = try report.jsonData()
                case .md: data = Data(report.markdown().utf8)
                case .txt: data = Data(report.plainText().utf8)
                }
                try Task.checkCancellation()
                let output = try TemporaryExport(data: data, name: "ipa-audit-\(report.id).\(format.rawValue)")
                await finish(output)
            } catch { await finish(nil) }
        }
    }
}

@MainActor
struct IPAAuditView: View {
    @State private var showingFileImporter = false
    @StateObject private var session = IPAAuditSession()

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label(LilaCopy.localized("安装前，先看应用会申请什么权限", "Review permissions before installing"), systemImage: "doc.text.magnifyingglass")
                        .font(.headline)
                    Text(LilaCopy.localized(
                        "检查应用标识、签名信息、扩展和风险提示。只读检查，不安装、不运行、不上传，也无需导入证书。",
                        "Check the app ID, signature details, extensions and risk indicators. No installation, execution, upload or certificate required."))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                if let state = session.progress {
                    ProgressView(value: state.value) { Text(state.label).font(.callout) }
                    Button(L("Cancel"), role: .destructive) { session.stop() }
                } else {
                    Button { showingFileImporter = true } label: {
                        Label(L("Choose IPA…"), systemImage: "folder")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.exporting)
                    .accessibilityIdentifier("audit.choose")
                }
            } footer: {
                if session.report == nil {
                    Text(LilaCopy.localized("从「文件」中选取完整 IPA 或 ZIP。扫描结束后自动清理临时文件。",
                                            "Choose a complete IPA or ZIP in Files. Temporary files are removed after scanning."))
                }
            }
            if let message = session.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).textSelection(.enabled)
                    Button(LilaCopy.localized("重新选取文件", "Choose a different file")) { showingFileImporter = true }
                }
            }
            if let report = session.report {
                verdictSection(report)
                Section {
                    NavigationLink {
                        List { findingsSection(report) }.navigationTitle(L("Findings"))
                    } label: {
                        LabeledContent(L("Findings"), value: String(report.findings.count))
                    }
                    NavigationLink {
                        List { binariesSection(report) }.navigationTitle(L("Binaries"))
                    } label: {
                        LabeledContent(LilaCopy.localized("程序、扩展与权限", "Components and entitlements"), value: String(report.binaries.count))
                    }
                    NavigationLink {
                        List { cveSection(report) }.navigationTitle(L("CVE Radar"))
                    } label: {
                        Text(LilaCopy.localized("本机系统版本参考", "Device OS reference"))
                    }
                }
                exportSection(report).disabled(session.exporting)
                if session.exporting { ProgressView() }
            }
        }
        .lilaRefreshRateHint()
        .navigationTitle(L("IPA Security Audit"))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let files):
                if let url = files.first { session.begin(url) }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { session.errorMessage = error.localizedDescription }
            }
        }
        .sheet(item: $session.shareExport) { export in ShareSheet(export: export) }
        .onDisappear { session.stop() }
    }

    private func advice(_ report: IPAAuditReport) -> String {
        if report.verdict == .highRisk {
            return LilaCopy.localized("发现高风险项。建议暂停安装，先向开发者核对下方风险详情和文件摘要。", "High-risk indicators. Pause installation and verify the findings and digest with the developer.")
        }
        if report.skippedFairPlayCount > 0 || !report.skippedEntries.isEmpty || report.verdict == .caution || !report.findings.isEmpty {
            return LilaCopy.localized("有待确认项。请查看检查详情；未覆盖的组件仍有未知风险。", "Review the findings. Uninspected components remain unverified.")
        }
        if report.verdict == .knownTool {
            return LilaCopy.localized("识别到常用工具的包名。包名相同不代表来源或签名可信。", "A known bundle ID is not proof of origin or signature trust.")
        }
        return LilaCopy.localized("本次检查未发现明显风险。静态检查并非安全保证，仍需核对文件来源。", "No indicators found within the scan scope. Verify the source; a static check is not proof of safety.")
    }

    private func verdictSection(_ report: IPAAuditReport) -> some View {
        Section {
            Label(advice(report), systemImage: report.verdict == .highRisk ? "exclamationmark.shield" : "info.circle")
                .font(.callout).foregroundStyle(report.verdict == .highRisk ? Color.red : Color.primary)
            LabeledContent(L("App"), value: (report.appName ?? report.fileName) + (report.appVersion.map { " \($0)" } ?? ""))
            LabeledContent(L("Bundle ID"), value: report.bundleID ?? L("Unknown")).textSelection(.enabled)
            if report.skippedFairPlayCount > 0 {
                LabeledContent(LilaCopy.localized("已跳过受保护组件", "Protected components skipped"), value: String(report.skippedFairPlayCount))
            }
            if !report.skippedEntries.isEmpty {
                DisclosureGroup(LilaCopy.localized("已跳过条目（\(report.skippedEntries.count)）", "Skipped entries (\(report.skippedEntries.count))")) {
                    ForEach(report.skippedEntries.indices, id: \.self) { index in
                        let skipped = report.skippedEntries[index]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skipped.path).font(.caption.monospaced()).textSelection(.enabled)
                            Text(skipped.reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if report.strippedSymlinkCount > 0 {
                LabeledContent(LilaCopy.localized("忽略的符号链接", "Ignored symbolic links"), value: String(report.strippedSymlinkCount))
            }
            DisclosureGroup("SHA-256") {
                Text(report.fileSHA256).font(.caption.monospaced()).textSelection(.enabled)
            }
        } header: { Text(L("Result")) }
    }

    private func findingsSection(_ report: IPAAuditReport) -> some View {
        Section {
            if report.findings.isEmpty {
                Text(L("No findings."))
            } else {
                ForEach(report.findings.indices, id: \.self) { index in
                    let finding = report.findings[index]
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(finding.ruleID).font(.caption).bold()
                            Spacer()
                            Text(finding.severity.title)
                                .font(.caption)
                                .foregroundStyle(finding.severity == .highRisk ? .red : .orange)
                        }
                        Text(finding.title).font(.subheadline)
                        Text(finding.detail).font(.caption).foregroundStyle(.secondary)
                        Text(finding.location).font(.caption2).foregroundStyle(.secondary)
                        if !finding.evidence.isEmpty {
                            Text(finding.evidence).font(.caption2).monospaced()
                        }
                        if let cve = finding.relatedCVE {
                            Text(cve).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text(L("Findings"))
        }
    }

    private func binariesSection(_ report: IPAAuditReport) -> some View {
        Section {
            ForEach(report.binaries, id: \.relativePath) { binary in
                VStack(alignment: .leading, spacing: 4) {
                    Text(binary.relativePath).font(.subheadline).bold()
                    Text(binary.architectures.joined(separator: ", ")
                        + (binary.isFat ? " " + L("(fat)") : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if binary.wasSkipped {
                        Text(L("FairPlay-encrypted — static analysis skipped."))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        if binary.hasDirectSyscall {
                            Text(L("Direct syscalls (svc #0x80):") + " \(binary.directSyscallCount)")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        if binary.signature.isAdHoc {
                            Text(L("Ad-hoc signature."))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if !binary.signature.hasCMSSignature {
                            Text(L("No CMS signature blob. The chain is not verified by this scanner."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if !binary.signature.appGroups.isEmpty {
                            Text(L("App Groups:") + " " + binary.signature.appGroups.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(binary.signature.mergedEntitlements, id: \.key) { entitlement in
                            Text("[\(entitlement.source)] \(entitlement.key)=\(entitlement.value)")
                                .font(.caption2)
                                .monospaced()
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(L("Binaries"))
        }
    }

    private func cveSection(_ report: IPAAuditReport) -> some View {
        Section {
            Text(L("Scores are the NVD-verified CVSS 3.1 values as of") + " \(IPAAuditCVERadar.verificationDate). " + L("Entries that could not be verified carry no score."))
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(report.cveExposure, id: \.entryID) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.entryID).font(.subheadline).bold()
                        Spacer()
                        Text(row.exposure.title)
                            .font(.caption)
                            .foregroundStyle(row.exposure == .exposed ? .red : .primary)
                    }
                    Text("CVSS \(row.verifiedCVSS.map { String($0) } ?? L("Unverified")) · \(row.verification.title) · \(L("Fixed:")) \(row.fixedVersionNote)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(L("CVE Radar"))
        }
    }

    private func exportSection(_ report: IPAAuditReport) -> some View {
        Section {
            Button(L("Share as JSON")) { session.share(.json) }
            Button(L("Share as Markdown")) { session.share(.md) }
            Button(L("Share as Plain Text")) { session.share(.txt) }
        } header: {
            Text(L("Export Report"))
        } footer: {
            Text(L("The exported file contains only this audit's findings. No data leaves the device except through the share destination you choose."))
        }
    }
}
