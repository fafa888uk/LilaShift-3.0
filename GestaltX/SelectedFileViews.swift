// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct SelectedFileEditor: View {
    private enum Action: Identifiable, Sendable {
        case write, restore(SelectedFileVault.Entry)
        var id: String {
            switch self { case .write: return "write"; case .restore(let value): return value.id.uuidString }
        }
    }
    @State private var document: SelectedFileVault.Document?
    @State private var draft = ""
    @State private var editable = false
    @State private var backups: [SelectedFileVault.Entry] = []
    @State private var picking = false
    @State private var status = ""
    @State private var action: Action?
    @State private var busy = false
    private let vault = SelectedFileVault.shared

    var body: some View {
        List {
            Section {
                Button { picking = true } label: {
                    Label(LilaCopy.localized("选择原文件", "Choose original file"), systemImage: "doc")
                }
                if let document {
                    Text(document.name)
                    Text(document.hash).font(.caption.monospaced()).textSelection(.enabled)
                    Button(LilaCopy.localized("创建 APFS 克隆", "Create APFS clone")) { perform(nil, document) }
                }
            } footer: {
                Text(LilaCopy.localized("仅处理在文件选择器中授权的文件。写入前先创建 APFS 克隆。跨卷或无写入权限时保留原件。",
                    "Only files you grant access to are used. Writes require an APFS clone on the same volume and write permission."))
            }
            if busy { ProgressView() }
            if !status.isEmpty { Text(status).font(.footnote).textSelection(.enabled) }
            if document != nil, editable {
                Section(LilaCopy.localized("原文件内容", "Original contents")) {
                    TextEditor(text: $draft).frame(minHeight: 220)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(LilaCopy.localized("保存并回读", "Save and verify")) { action = .write }
                }
            }
            Section(LilaCopy.localized("APFS 保险库", "APFS vault")) {
                ForEach(backups) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.name).font(.headline)
                        Text(entry.created.formatted() + " · " + ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))
                        Text(entry.hash).font(.caption.monospaced()).textSelection(.enabled)
                        if document?.name == entry.name, document?.hash != entry.hash {
                            Button(LilaCopy.localized("恢复至所选文件", "Restore to selected file")) { action = .restore(entry) }
                        }
                    }
                }
            }
        }
        .disabled(busy)
        .lilaPageBackground()
        .navigationTitle(LilaCopy.localized("文件编辑与保险库", "File editor & vault"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { backups = try vault.entries() }
            catch { status = describe(error) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择原文件", englishAction: "Picking the original file") {
                    status = message
                }
            case .success(let file):
                if let message = PickedFileFeedback.validate(
                    file, chineseAction: "打开原文件", englishAction: "Opening the original file",
                    allowsEmpty: true) {
                    status = message
                } else {
                    load(file)
                }
            }
        }
        .alert(item: $action) { selection in
            Alert(title: Text(LilaCopy.localized("覆盖已选原文件？", "Replace selected original?")),
                  message: Text((document?.name ?? "") + "\n" + (document?.hash ?? "")),
                  primaryButton: .destructive(Text(LilaCopy.localized("先备份再写入", "Back up and write"))) {
                      if let document { perform(selection, document) }
                  }, secondaryButton: .cancel())
        }
    }

    private func load(_ file: URL) {
        guard !busy else {
            status = LilaCopy.localized("上一项还在处理中，请等它完成后再选择文件，当前编辑内容未受影响。",
                                        "The previous item is still processing; pick a file after it finishes. The current edit is untouched.")
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let selected = try await Task.detached { try SelectedFileVault.shared.open(file) }.value
                status = ""
                show(selected)
            } catch {
                // Keep the previous original and its draft: only a
                // successfully opened file replaces them.
                status = (error is SelectedFileVault.Failure
                    ? describe(error) : PickedFileFeedback.describe(error))
                    + LilaCopy.localized(" 当前原文件与编辑内容已保留，未做任何写入。",
                                         " The current original and draft were kept; nothing was written.")
            }
        }
    }

    private func show(_ selected: SelectedFileVault.Document) {
        // Wrong-entry guidance: backups belong to their own
        // pages, not the raw original-file editor.
        switch GestaltManager.BackupImportFormat.sniff(selected.bytes, filename: selected.name) {
        case .networkBackup, .migrationArchive, .layoutBackup, .zipArchive, .preferenceBackup, .deidentified:
            status = GestaltManager.BackupImportFormat.sniff(selected.bytes, filename: selected.name).guidance ?? status
        case .plistBackup, .jsonUnknown, .unknown:
            break
        }
        document = selected
        let text = try? selected.editable()
        editable = text != nil
        draft = text ?? ""
        if !editable {
            status += LilaCopy.localized(" 此类型或大小仅支持克隆与恢复。", " This type or size supports cloning and recovery only.")
        }
    }

    private func perform(_ operation: Action?, _ input: SelectedFileVault.Document) {
        busy = true
        let text = draft
        Task {
            defer { busy = false }
            do {
                let verified = try await Task.detached {
                    let store = SelectedFileVault.shared
                    switch operation {
                    case .none: _ = try store.capture(input)
                    case .write: _ = try store.write(input, draft: text)
                    case .restore(let entry): _ = try store.restore(entry, to: input)
                    }
                    return try store.open(input.url)
                }.value
                status = operation == nil
                    ? LilaCopy.localized("克隆内容已逐字节核对。", "Clone verified byte for byte.")
                    : LilaCopy.localized("原文件已写入并回读核对。", "Original saved and verified.")
                FeatureReadings.shared.record("page.plistWorkspace", status, .enabled)
                if operation != nil { show(verified) }
            } catch {
                status = describe(error)
                FeatureReadings.shared.record("page.plistWorkspace", AL("Failed"), .failed)
            }
            do { backups = try vault.entries() }
            catch { status += " · " + describe(error) }
        }
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case SelectedFileVault.Failure.changed: return LilaCopy.localized("文件已变化，请重新打开。", "The file changed. Reopen it.")
        case SelectedFileVault.Failure.notAPFS: return LilaCopy.localized("当前储存卷不支持 APFS 克隆。", "APFS cloning unavailable for this volume.")
        case SelectedFileVault.Failure.noChange: return LilaCopy.localized("内容没有变化。", "No change.")
        case SelectedFileVault.Failure.mismatch: return LilaCopy.localized("回读不符，已回滚并核对。", "Verification failed. Rollback verified.")
        case SelectedFileVault.Failure.rollbackFailed: return LilaCopy.localized("回滚未确认，请停止编辑并检查备份。", "Rollback unverified. Stop editing and inspect the backup.")
        default: return error.localizedDescription + " · " + String((error as NSError).code)
        }
    }
}

struct MGCompareView: View {
    @State private var source: SelectedFileVault.Document?
    @State private var target: SelectedFileVault.Document?
    @State private var picking = false
    @State private var first = true
    @State private var busy = false
    @State private var output: [MGFileComparison.Row]?
    @State private var issue = ""

    var body: some View {
        List {
            Section {
                Button(source?.name ?? LilaCopy.localized("选择基准 plist", "Choose reference plist")) { first = true; picking = true }
                Button(target?.name ?? LilaCopy.localized("选择对照 plist", "Choose comparison plist")) { first = false; picking = true }
            }
            if busy { ProgressView() }
            if let source, let target, source.hash == target.hash {
                Text(LilaCopy.localized("基准与对照是同一份内容（哈希相同），对照结果必然为零差异；要比较请选两个不同的文件。",
                                        "The reference and comparison copies have identical content (same hash), so the comparison is necessarily empty. Pick two different files to compare."))
                    .font(.footnote).foregroundStyle(.orange)
            }
            if !issue.isEmpty { Text(issue) }
            if let output {
                Section(LilaCopy.localized("差异", "Differences") + " · \(output.count)") {
                    ForEach(output) { row in LabeledContent(row.id, value: label(row.change)) }
                }
            }
        }
        .disabled(busy)
        .lilaPageBackground()
        .navigationTitle(LilaCopy.localized("MG 对照检查器", "MG comparison"))
        .sheet(isPresented: $picking) {
            CopyDocumentPicker(onFailure: { message in issue = message }) { url in
            output = nil
            issue = ""
            busy = true
            Task {
                defer { busy = false }
                do {
                    let document = try await Task.detached { try SelectedFileVault.shared.open(url) }.value
                    if case .plistBackup = GestaltManager.BackupImportFormat.sniff(document.bytes, filename: document.name) {
                    } else if let guidance = GestaltManager.BackupImportFormat.sniff(document.bytes, filename: document.name).guidance {
                        issue = guidance
                        return
                    }
                    if first { source = document } else { target = document }
                    if let source, let target {
                        output = try await Task.detached { try MGFileComparison.differences(source.bytes, target.bytes) }.value
                    }
                } catch { issue = PickedFileFeedback.describe(error) }
            }
            }
        }
    }

    private func label(_ value: MGFileComparison.Change) -> String {
        switch value {
        case .added: return LilaCopy.localized("新增", "Added")
        case .removed: return LilaCopy.localized("删除", "Removed")
        case .type: return LilaCopy.localized("类型改变", "Type changed")
        case .value: return LilaCopy.localized("值改变", "Value changed")
        }
    }
}

/// Copy-mode document picker (public.item): SwiftUI's
/// fileImporter greys out backup plists whose UTI is not
/// com.apple.property-list and hands back a security-scoped
/// URL that can fail silently. UIDocumentPicker with
/// asCopy gives a readable copy of any file.
struct CopyDocumentPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    var onFailure: ((String) -> Void)? = nil
    var coordinatedRead = false
    let complete: (URL) -> Void
    func makeCoordinator() -> Coordinator {
        Coordinator(complete: complete, onFailure: onFailure, coordinatedRead: coordinatedRead, cancel: { dismiss() })
    }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: (URL) -> Void
        let onFailure: ((String) -> Void)?
        let cancel: () -> Void
        let coordinatedRead: Bool
        private var finished = false
        init(complete: @escaping (URL) -> Void,
             onFailure: ((String) -> Void)? = nil,
             coordinatedRead: Bool = false,
             cancel: @escaping () -> Void) {
            self.coordinatedRead = coordinatedRead
            self.complete = complete
            self.onFailure = onFailure
            self.cancel = cancel
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !finished else { return }
            finished = true
            cancel()
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !finished else { return }
            finished = true
            if let url = urls.first, urls.count == 1 {
                if coordinatedRead {
                    // File providers may present placeholders. The caller coordinates the actual read.
                    complete(url)
                } else if let message = PickedFileFeedback.validate(
                    url, chineseAction: "打开对照文件", englishAction: "Opening the comparison file",
                    allowsEmpty: true) {
                    onFailure?(message)
                } else {
                    complete(url)
                }
            } else if let message = PickedFileFeedback.singleSelectionMessage(
                count: urls.count, chineseAction: "选择对照文件", englishAction: "Picking a comparison file") {
                onFailure?(message)
            }
            cancel()
        }
    }
}
