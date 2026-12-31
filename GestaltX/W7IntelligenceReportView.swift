// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct W7IntelligenceReportView: View {
    @State private var choosing = false
    @State private var request: OpenRequest?
    @State private var summary: W7IntelligenceReport?
    @State private var issue: String?

    private struct OpenRequest: Identifiable, Sendable {
        let id = UUID()
        let url: URL
    }

    static var title: String { LilaLanguage.localized("Apple Intelligence Report", table: "W7Report") }

    @State private var exportDocument: CountsDocument?
    @State private var exporting = false
    @State private var exported = false
    @State private var showSteps = true
    @State private var showPreview = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSceneCaptured) private var captured

    private struct CountsDocument: FileDocument {
        static var readableContentTypes: [UTType] { [.json] }
        let data: Data
        init(_ report: W7IntelligenceReport) throws { data = try report.exportedCounts() }
        init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }

    private var heading: String {
        if request != nil { return LilaCopy.localized("正在读取…", "Reading…") }
        guard let summary else { return LilaCopy.localized("在本机解读", "Read privately") }
        if !summary.hasActivity { return LilaCopy.localized("本份报告无记录", "No records here") }
        if let n = summary.modelRequests, n > 0 { return LilaCopy.localized("\(n) 条模型请求", "\(n) model records") }
        return LilaCopy.localized("含云端元数据", "Cloud metadata found")
    }

    var body: some View {
        List {
            Section {
                LilaSignatureBanner(title: Self.title, value: heading,
                                    detail: LilaCopy.localized("本机统计 · 只导出计数", "On-device · Export counts only"),
                                    symbol: "doc.text.magnifyingglass")
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            importControls
            if let summary {
                records(summary)
                exportControls(summary)
            }
            Section {
                DisclosureGroup(LilaCopy.localized("如何获得系统原始报告？", "How to export a system report"), isExpanded: $showSteps) {
                    step("1", LilaCopy.localized("打开「设置」→「隐私与安全性」→「Apple 智能报告」。如果没有该入口，先查看系统是否提供 Apple 智能及相关设置。",
                                               "Open Settings → Privacy & Security → Apple Intelligence Report. If absent, check availability in Apple Intelligence settings."))
                    step("2", LilaCopy.localized("选择最近 15 分钟或 7 天。先启用记录，再使用所需的智能功能；设备不一定会调用私有云计算。",
                                               "Choose 15 minutes or 7 days. Use the feature after enabling logging. Not every action needs Private Cloud Compute."))
                    step("3", LilaCopy.localized("返回报告页，轻点「导出活动」，把 JSON 存入「文件」。建议保存在「我的 iPhone」中。",
                                               "Return to the report, tap Export Activity and save the JSON in Files. Prefer On My iPhone."))
                    step("4", LilaCopy.localized("回到这里选取刚才的文件。只分享统计摘要，不要公开原始报告。", "Select the file above. Share only the summary; keep the original private."))
                }
            } footer: {
                Text(LilaCopy.localized("这不是 Apple 智能开通检测。空报告可能只是记录时段内没有相关云端请求。", "This is not an eligibility test. An empty report can mean there were no relevant cloud requests in that time window."))
            }
        }
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
        .lilaPageBackground()
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json, .plainText, .data]) { result in
            switch result {
            case .success(let url):
                clear()
                request = OpenRequest(url: url)
            case .failure(let error):
                guard !Self.cancelled(error) else { return }
                issue = label("Could not open this file.")
            }
        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json,
                      defaultFilename: "LilaShift-Intelligence-Counts") { result in
            exportDocument = nil
            switch result {
            case .success: exported = true
            case .failure(let error):
                if !Self.cancelled(error) {
                    issue = LilaCopy.localized("摘要未保存。请检查可用空间并换个位置重试。", "Summary not saved. Check storage or try another location.")
                }
            }
        }
        .task(id: request?.id) {
            guard let opened = request else { return }
            do {
                let value = try await AsyncWorkDeadline.run(seconds: 18) {
                    try W7IntelligenceReport.read(opened.url)
                }
                guard !Task.isCancelled, request?.id == opened.id else { return }
                summary = value
                showSteps = !value.hasActivity
                request = nil
            } catch {
                guard !Task.isCancelled, request?.id == opened.id else { return }
                if (error as? URLError)?.code == .timedOut {
                    issue = LilaCopy.localized("读取超时。请先在「文件」中下载到本机，再重新选择。", "Read timed out. Download the file locally and select it again.")
                } else {
                    issue = failureMessage(error as? W7IntelligenceReport.Failure)
                }
                request = nil
                showSteps = true
            }
        }
        .onChange(of: phase) { _, value in if value != .active { showPreview = false } }
        .onChange(of: captured) { _, value in if value { showPreview = false } }
    }

    private var importControls: some View {
        Section {
            if request != nil {
                HStack {
                    ProgressView()
                    Spacer()
                    Button(LilaCopy.localized("取消读取", "Cancel read")) { clear() }
                }
            } else {
                Button { choosing = true } label: {
                    Label(label("Choose report JSON"), systemImage: "doc.badge.plus").frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("intelligence-import")
            }
            if let issue { Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(LilaColors.error).font(.footnote) }
        } footer: {
            Text(LilaCopy.localized("请选择系统导出的 JSON，最大 32 MiB。紫序不上传原文，不写入历史。", "Choose the system JSON, up to 32 MiB. LilaShift does not upload or save the source."))
        }
    }

    private func records(_ value: W7IntelligenceReport) -> some View {
        Section {
            LabeledContent(label("Model request records"), value: displayCount(value.modelRequests))
            LabeledContent(label("Private Cloud Compute records"), value: displayCount(value.privateCloudComputeRequests))
            if value.details.compatibility {
                Label(LilaCopy.localized("兼容格式，仅按识别到的请求记录统计。", "Compatibility input. Only recognized request records are counted."), systemImage: "info.circle").font(.footnote)
            }
            if let count = value.modelRequests, count > 0 {
                LabeledContent("↳ " + LilaCopy.localized("私有云计算", "Private Cloud Compute"), value: "\(value.details.pccCount)")
                LabeledContent("↳ " + LilaCopy.localized("设备端", "On device"), value: "\(value.details.onDeviceCount)")
                LabeledContent("↳ " + LilaCopy.localized("执行位置未确认", "Location unknown"), value: "\(value.details.unknownCount)")
                if !captured && phase == .active {
                    DisclosureGroup(LilaCopy.localized("本机预览 · 最多 20 条", "Local preview · up to 20"), isExpanded: $showPreview) {
                        if let code = value.details.reportedCountryCode {
                            LabeledContent(LilaCopy.localized("文件中声明的地区", "Region in file"), value: code)
                        }
                        ForEach(value.details.preview) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("#\(row.id) · " + execution(row.execution)).font(.subheadline)
                                if let name = row.useCase {
                                    Text(verbatim: name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }.privacySensitive()
                        }
                    }
                }
            }
        } header: { Text(label("Records found in this file")) }
        footer: {
            Text(LilaCopy.localized("两类记录可能对应同一次活动，请勿相加。下方细分只针对模型请求。没有字段与记录数为 0 是两种情况；缺少证据不会算作设备端执行。",
                                    "The two lists can overlap. Do not add them. The breakdown covers model requests only. Missing fields differ from zero, and missing evidence is not an on-device result."))
        }
    }

    private func exportControls(_ value: W7IntelligenceReport) -> some View {
        Section {
            Button {
                issue = nil
                exported = false
                do { exportDocument = try CountsDocument(value); exporting = true }
                catch { issue = LilaCopy.localized("摘要生成失败，请重试。", "Could not create the summary. Try again.") }
            } label: {
                Label(LilaCopy.localized("导出统计摘要 · JSON", "Export count summary · JSON"), systemImage: "square.and.arrow.up")
            }.accessibilityIdentifier("intelligence-export")
            if exported { Label(LilaCopy.localized("摘要已保存", "Summary saved"), systemImage: "checkmark.circle").foregroundStyle(.secondary) }
            Button(LilaCopy.localized("清空本页结果", "Clear results"), role: .destructive) { clear() }
        } footer: {
            Text(LilaCopy.localized("摘要只保留格式标识和计数，不含文件名、请求内容、时间、标识符或地区。它与系统原始报告用途不同。", "Only format and counts are saved, not names, content, times, identifiers or region. This is not a system report."))
        }
    }

    private func execution(_ value: AIReportRequest.Execution) -> String {
        switch value {
        case .privateCloud: LilaCopy.localized("私有云计算", "Private Cloud Compute")
        case .onDevice: LilaCopy.localized("设备端", "On device")
        case .unknown: LilaCopy.localized("未确认", "Unknown")
        }
    }

    private func step(_ number: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number).font(.caption.bold()).foregroundStyle(LilaColors.brand)
                .frame(width: 24, height: 24).background(LilaColors.brand.opacity(0.12), in: Circle())
            Text(body).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 5).accessibilityElement(children: .combine)
    }

    private func clear() {
        request = nil
        summary = nil
        issue = nil
        exported = false
        exportDocument = nil
        showPreview = false
        showSteps = true
    }

    private static func cancelled(_ error: Error) -> Bool {
        let value = error as NSError
        return error is CancellationError || (value.domain == NSCocoaErrorDomain && value.code == NSUserCancelledError)
    }

    private func displayCount(_ count: Int?) -> String {
        count?.formatted() ?? label("Not in this file")
    }

    private func failureMessage(_ error: W7IntelligenceReport.Failure?) -> String {
        switch error {
        case .tooLarge: LilaCopy.localized("超过 32 MiB。请在系统中选更短的记录时段并重新导出。", "Over 32 MiB. Export a shorter time window.")
        case .tooManyRecords: LilaCopy.localized("条目过多，请缩短报告时段。", "Too many records. Shorten the time window.")
        case .summaryOnly: LilaCopy.localized("这是统计摘要。分析请求需要选取系统导出的原始 JSON。", "This is a summary. Select the original system JSON to analyze requests.")
        case .malformedJSON: label("This file is not valid JSON.")
        case .unrecognized: label("Recognized report sections were not found.")
        case .invalidRequestList: label("A report section had an unsupported format.")
        case .unreadable, nil: label("Could not open this file.")
        }
    }

    private func label(_ value: String) -> String {
        LilaLanguage.localized(value, table: "W7Report")
    }
}
