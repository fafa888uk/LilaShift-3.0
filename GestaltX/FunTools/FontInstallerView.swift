// SPDX-License-Identifier: GPL-3.0-only
import CoreText
import Foundation
import SwiftUI
import UniformTypeIdentifiers

private func fontText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

private func fontFailure(_ error: Error) -> String {
    if let issue = error as? FontLibraryIssue { return issue.localizedDescription }
    if error is CancellationError {
        return fontText("已取消，字体库未改变。", "Cancelled. The font library was not changed.")
    }
    let ns = error as NSError
    if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoPermissionError || ns.code == NSFileWriteNoPermissionError {
        return fontText("没有访问这个文件的权限。请从「文件」中重新选择，并允许访问。",
                        "No permission to access that file. Pick it again in Files and allow access.")
    }
    // Keep the actionable guidance, but carry the system's
    // own reason as a detail instead of replacing every
    // failure with the same storage guess.
    return fontText("文件读取或保存失败。请确认已下载到本机，且有足够的可用空间。",
                    "Could not read or save the file. Check that it is downloaded and that storage is available.")
        + "（" + error.localizedDescription + "）"
}

private struct FontProfileDocument: FileDocument {
    static let contentType = UTType(filenameExtension: "mobileconfig") ?? .data
    static var readableContentTypes: [UTType] { [contentType] }
    let data: Data

    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct FunFontInstallerView: View {
    @State private var records: [FontInstallRecord] = []
    @State private var picking = false
    @State private var selected: FontInstallRecord?
    @State private var deletion: FontInstallRecord?
    @State private var work: Task<Void, Never>?
    @State private var issue: String?
    @State private var loading = true

    var body: some View {
        List {
            Section {
                LilaSignatureBanner(
                    title: fontText("文档字体", "Document fonts"),
                    value: fontText("本地字库", "Font library"),
                    detail: fontText("预览字形，再通过「设置」安装到支持选字体的应用。系统界面字体保持原样。",
                                     "Preview a font and use Settings to install it for compatible apps. The system interface font stays unchanged."),
                    symbol: "textformat")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())

                Button { picking = true } label: {
                    Label(fontText("从「文件」导入字体", "Import a font from Files"), systemImage: "plus.circle.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(loading || work != nil)
                .accessibilityIdentifier("font.import")
                if loading || work != nil {
                    ProgressView(fontText("正在读取字库…", "Reading font library…"))
                }
                if let issue {
                    Label(issue, systemImage: "exclamationmark.circle")
                        .foregroundStyle(LilaColors.error).font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text(fontText("仅导入有使用许可的字体。单个文件上限 64 MB；TTF、OTF 可继续安装，TTC 合集仅预览。",
                              "Import licensed fonts only. Up to 64 MB per file. Install individual TTF or OTF files; TTC collections are preview only."))
            }

            Section(fontText("本地副本", "Local copies") + " · \(records.count)") {
                if records.isEmpty && !loading {
                    Text(fontText("尚未导入字体。导入后点选字体即可预览。", "Import a font, then tap it to preview."))
                        .foregroundStyle(.secondary)
                }
                ForEach(records) { record in
                    Button { selected = record } label: {
                        FontLibraryRow(record: record)
                    }
                    .buttonStyle(.plain)
                    .disabled(work != nil)
                    .swipeActions(allowsFullSwipe: false) {
                        Button(role: .destructive) { deletion = record } label: {
                            Label(fontText("删除副本", "Remove copy"), systemImage: "trash")
                        }
                    }
                }
            }
            Section { FontInstallInstructions() }
        }
        .lilaPageBackground()
        .lilaRefreshRateHint()
        .navigationTitle(fontText("字体安装", "Font Installer"))
        .fileImporter(isPresented: $picking, allowedContentTypes: [.font, .data]) { response in
            switch response {
            case .success(let url):
                perform(openNew: true) { try await DocumentFontLibrary.shared.add(url) }
            case .failure(let error):
                if !PickedFileFeedback.isCancellation(error) { issue = fontFailure(error) }
            }
        }
        .sheet(item: $selected) { item in
            FontRecordDetail(record: item) {
                selected = nil
                perform { try await DocumentFontLibrary.shared.remove(item) }
            }
        }
        .alert(fontText("删除本地字体副本？", "Remove local font copy?"),
               isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { item in
            Button(fontText("删除", "Remove"), role: .destructive) {
                perform { try await DocumentFontLibrary.shared.remove(item) }
            }
            Button(fontText("取消", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(fontText("通过「设置」安装的字体需单独移除。", "Remove any profile installed in Settings separately."))
        }
        .task {
            do {
                let current = try await DocumentFontLibrary.shared.records()
                if !Task.isCancelled, work == nil { records = current }
            } catch { issue = fontFailure(error) }
            loading = false
        }
        .onDisappear { work?.cancel(); work = nil }
    }

    private func perform(openNew: Bool = false,
                         _ operation: @escaping @Sendable () async throws -> [FontInstallRecord]) {
        guard work == nil else { return }
        issue = nil
        work = Task { @MainActor in
            defer { if !Task.isCancelled { work = nil } }
            do {
                let result = try await operation()
                guard !Task.isCancelled else { return }
                records = result
                if openNew { selected = result.first }
            } catch {
                if !Task.isCancelled { issue = fontFailure(error) }
            }
        }
    }
}

private struct FontLibraryRow: View {
    @Environment(\.dynamicTypeSize) private var size
    let record: FontInstallRecord
    var showsDisclosure = true

    var body: some View {
        HStack(spacing: 12) {
            if !size.isAccessibilitySize {
                Image(systemName: record.isCollection ? "square.stack" : "textformat")
                    .font(.title3.weight(.medium)).foregroundStyle(.tint)
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: record.title).font(.headline)
                Text(record.fileType.uppercased() + " · " + record.subtitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsDisclosure {
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 48).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct FontInstallInstructions: View {
    var body: some View {
        DisclosureGroup(fontText("安装后如何使用和移除？", "How do I use or remove a font?")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(fontText("1. 选择单个字体，允许浏览器下载。本机一次只保留一个待安装的描述文件。", "1. Select a single font and allow the download. Only one profile can be pending at a time."))
                Text(fontText("2. 8 分钟内打开「设置 → 已下载描述文件」，核对名称与内容只含字体，再点「安装」。本机生成的描述文件未签名。",
                              "2. Within 8 minutes, open Settings → Profile Downloaded. Verify the name and that it contains only one font before tapping Install. The local profile is unsigned."))
                Text(fontText("3. 重新打开文档应用，在字体菜单中查找字体族。仅支持选用文档字体的应用可用。", "3. Reopen a compatible document app and look for the family in its font picker."))
                Text(fontText("移除：在「设置 → 通用 → VPN 与设备管理」中选择对应字体描述文件并移除。删除紫序内的副本不会卸载它。",
                              "To remove it, select the font profile in Settings → General → VPN & Device Management. Deleting a local copy here does not uninstall the profile."))
            }
            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct FontRecordDetail: View {
    let record: FontInstallRecord
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var pointSize: CGFloat = 28
    @StateObject private var handoff = FontProfileHandoff()
    @State private var faceID: String?
    @State private var preview: DocumentFontPreview?
    @State private var previewIssue: String?
    @State private var sample = "紫序 LilaShift\nAa Bb Cc   0123456789"
    @State private var preparing: Task<Void, Never>?
    @State private var exporting = false
    @State private var document: FontProfileDocument?
    @State private var choosing = false
    @State private var deleting = false
    @State private var message: String?

    private var selectedFace: String { faceID ?? record.faces.first?.id ?? "" }
    private var busy: Bool { preparing != nil || handoff.active || exporting }

    var body: some View {
        NavigationStack {
            List {
                previewSection
                installation
                Section {
                    FontInstallInstructions()
                    Button(role: .destructive) { deleting = true } label: {
                        Label(fontText("删除本地副本", "Remove local copy"), systemImage: "trash")
                    }
                    .disabled(busy)
                }
            }
            .lilaPageBackground()
            .navigationTitle(fontText("字体预览", "Font Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(fontText("完成", "Done")) { dismiss() }
                }
            }
            .task(id: selectedFace) {
                let name = selectedFace
                previewIssue = nil
                preview = nil
                do {
                    let rendered = try await DocumentFontLibrary.shared.preview(record, faceID: name)
                    if !Task.isCancelled, selectedFace == name { preview = rendered }
                } catch {
                    if !Task.isCancelled { previewIssue = fontFailure(error) }
                }
            }
            .confirmationDialog(fontText("仅生成一个未签名的文档字体描述文件", "Create an unsigned, single-font profile"),
                                isPresented: $choosing, titleVisibility: .visible) {
                Button(fontText("在本机浏览器继续", "Continue in browser")) { prepare(browser: true) }
                Button(fontText("导出描述文件", "Export profile")) { prepare(browser: false) }
                Button(fontText("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(fontText("请确认有安装许可。本机交接不上传字体。只有在「设置」里核对并确认后才会安装。",
                              "Confirm your license permits installation. Local handoff does not upload your font. Review and approve installation in Settings."))
            }
            .alert(fontText("删除本地副本？", "Remove local copy?"), isPresented: $deleting) {
                Button(fontText("删除", "Remove"), role: .destructive) { remove() }
                Button(fontText("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(fontText("不影响已在「设置」中安装的字体。", "Fonts installed through Settings are not affected."))
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: FontProfileDocument.contentType,
                          defaultFilename: "LilaShift-Font-\(record.id.uuidString.prefix(8)).mobileconfig") { result in
                document = nil
                switch result {
                case .success:
                    message = fontText("描述文件已保存，尚需在设备上确认安装。请仅在许可范围内使用。", "Profile saved. Installation still requires device approval. Respect the font license.")
                case .failure(let error):
                    if !PickedFileFeedback.isCancellation(error) { message = fontFailure(error) }
                }
            }
            .onChange(of: exporting) { _, shown in if !shown { document = nil } }
            .onDisappear {
                preparing?.cancel()
                preparing = nil
                handoff.cancel()
                document = nil
            }
        }
    }

    private var previewSection: some View {
        Section {
            FontLibraryRow(record: record, showsDisclosure: false)
            if record.faces.count > 1 {
                Picker(fontText("字形", "Face"), selection: Binding(
                    get: { selectedFace }, set: { faceID = $0 }
                )) {
                    ForEach(record.faces) { face in
                        Text(verbatim: face.postScriptName).tag(face.id)
                    }
                }
                .pickerStyle(.menu)
            } else {
                Text(verbatim: selectedFace).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if let preview {
                Text(verbatim: sample.isEmpty ? "Aa · 123" : sample)
                    .font(Font(CTFontCreateCopyWithAttributes(preview.font, pointSize, nil, nil)))
                    .lineSpacing(6).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
                    .accessibilityIdentifier("font.specimen")
                TextField(fontText("输入试排文字", "Enter sample text"), text: $sample, axis: .vertical)
                    .lineLimit(1...3)
                    .onChange(of: sample) { _, value in
                        if value.count > 240 { sample = String(value.prefix(240)) }
                    }
            } else if let previewIssue {
                Label(previewIssue, systemImage: "exclamationmark.circle").foregroundStyle(LilaColors.error)
            } else {
                ProgressView(fontText("正在生成预览…", "Preparing preview…"))
            }
        } footer: {
            Text(fontText("部分字符可能由系统补齐。这里仅预览文件本身，不代表已经安装。", "Missing glyphs may use another font. Previewing a file does not imply installation."))
        }
    }

    private var installation: some View {
        Section {
            if record.isCollection {
                Label(FontLibraryIssue.collection.localizedDescription, systemImage: "info.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if busy {
                HStack {
                    ProgressView()
                    Text(handoff.active ? fontText("正在交接…", "Handing off…") : fontText("正在准备…", "Preparing…"))
                }
                Button(fontText("取消", "Cancel"), role: .cancel) {
                    preparing?.cancel()
                    preparing = nil
                    handoff.cancel()
                }
            } else {
                Button { choosing = true } label: {
                    Label(fontText("继续安装或导出", "Install or export"), systemImage: "arrow.down.doc")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(preview == nil)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("font.prepare")
            }
            if let status = handoff.note ?? message {
                Text(status).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if record.persistentInstalled {
                Text(fontText("旧版曾记录注册成功。请到「设置 → 通用 → 字体」或文档应用中确认当前状态。",
                              "A previous version recorded registration. Check its current status in Settings → General → Fonts or a document app."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            if !record.isCollection {
                Text(fontText("浏览器交接仅限本机，25 秒后停止。允许下载后前往「设置 → 已下载描述文件」，核对内容后确认安装。",
                              "Browser handoff is local to this device and expires in 25 seconds. After allowing the download, review Profile Downloaded in Settings."))
            }
        }
    }

    private func prepare(browser: Bool) {
        guard !busy, !record.isCollection else { return }
        handoff.clearNotice()
        message = nil
        preparing = Task { @MainActor in
            defer { if !Task.isCancelled { preparing = nil } }
            do {
                let profile = try await DocumentFontLibrary.shared.profile(record)
                guard !Task.isCancelled else { return }
                if browser {
                    handoff.start(profile)
                } else {
                    document = FontProfileDocument(profile.data)
                    exporting = true
                }
            } catch {
                if !Task.isCancelled { message = fontFailure(error) }
            }
        }
    }
}
