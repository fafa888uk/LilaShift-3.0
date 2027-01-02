// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct LocalPlistWorkspaceView: View {
    @EnvironmentObject private var operationLog: UnifiedOperationLog
    @State private var records: [LocalPlistWorkspace.Record] = []
    @State private var unreadableCopies = 0
    @State private var selected: LocalPlistWorkspace.Record?
    @State private var draft = ""
    @State private var proposal: LocalPlistWorkspace.Change?
    @State private var notice: String?
    @State private var importing = false
    @State private var restoring = false
    @State private var restoreLast = false
    @State private var exporting = false
    @State private var document: CopyDocument?
    @State private var pendingDuplicate: (data: Data, name: String, existing: LocalPlistWorkspace.Record)?
    @State private var importGeneration = 0

    private struct CopyDocument: FileDocument {
        static var readableContentTypes: [UTType] { [.propertyList] }
        let bytes: Data

        init(bytes: Data) { self.bytes = bytes }

        init(configuration: ReadConfiguration) throws {
            guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
            self.bytes = bytes
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: bytes)
        }
    }

    private var store: LocalPlistWorkspace {
        .init(root: URL.applicationSupportDirectory.appending(path: "LocalPlistWorkspace", directoryHint: .isDirectory))
    }

    var body: some View {
        List {
            Section {
                NavigationLink { SelectedFileEditor() } label: {
                    Label(LilaCopy.localized("编辑原文件与 APFS 保险库", "Edit originals & APFS vault"), systemImage: "externaldrive")
                }
                NavigationLink { MGCompareView() } label: {
                    Label(LilaCopy.localized("MG 对照检查器", "MG comparison"), systemImage: "arrow.left.arrow.right")
                }
            }
            Section {
                Button(LilaCopy.localized("导入plist副本", "Import Plist Copy"), systemImage: "doc.badge.plus") { importing = true }
                if records.isEmpty {
                    Text(LilaCopy.localized("还没有导入任何副本。点上方「导入plist副本」选一个 plist 文件开始；副本与原件互不影响。",
                                            "No copies imported yet. Tap Import Plist Copy above to pick a plist file; copies never affect the originals."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(records) { record in
                    Button { select(record) } label: {
                        Label(record.name, systemImage: record.id == selected?.id ? "checkmark.circle.fill" : "doc")
                    }
                }
            } footer: {
                Text(LilaCopy.localized("本区只编辑独立副本。如需修改已授权的原件，请使用上方的原文件编辑器。", "This section edits independent copies only. To modify an authorized original, use the original-file editor above."))
                if unreadableCopies > 0 {
                    Text("\(unreadableCopies)" + LilaCopy.localized(" 个本地副本无法验证，文件仍原样保留。", " local copies could not be verified; the files were kept unchanged."))
                }
            }

            if let selected {
                Section(LilaCopy.localized("副本编辑", "Edit Copy")) {
                    TextEditor(text: $draft)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 180)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityLabel("plist XML")
                    Button(LilaCopy.localized("检查差异", "Check Differences"), systemImage: "arrow.left.arrow.right") { prepare(selected) }
                }

                if let proposal {
                    Section(LilaCopy.localized("写入前核对", "Review Before Writing")) {
                        LabeledContent(LilaCopy.localized("变更字段", "Changed Fields"), value: proposal.changedKeys.count.formatted())
                        ForEach(proposal.changedKeys.prefix(25), id: \.self) { Text($0) }
                        if proposal.changedKeys.count > 25 { Text(LilaCopy.localized("这里只列出前25项。", "Only the first 25 are listed here.")) }
                        Text(LilaCopy.localized("原 SHA256：", "Original SHA256: ") + proposal.beforeSHA).font(.caption.monospaced())
                        Text(LilaCopy.localized("新 SHA256：", "New SHA256: ") + proposal.afterSHA).font(.caption.monospaced())
                        Button(LilaCopy.localized("写入副本并校验", "Write Copy and Verify"), systemImage: "checkmark.shield") { apply(proposal) }
                    }
                }

                Section(LilaCopy.localized("备份与恢复", "Backup & Restore")) {
                    Button(LilaCopy.localized("导出当前副本", "Export Current Copy")) { export(selected.working) }
                    Button(LilaCopy.localized("导出原始备份", "Export Original Backup")) { export(selected.original) }
                    if let before = selected.previous, selected.previousSHA != selected.workingSHA {
                        Button(LilaCopy.localized("导出上次写入前的备份", "Export Pre-Write Backup")) { export(before) }
                        Button(LilaCopy.localized("恢复上次写入前的备份", "Restore Pre-Write Backup"), role: .destructive) { restoreLast = true; restoring = true }
                    }
                    if selected.workingSHA != selected.originalSHA {
                        Button(LilaCopy.localized("恢复原始备份", "Restore Original Backup"), role: .destructive) { restoreLast = false; restoring = true }
                    }
                }
            }

            if let notice { Text(notice).foregroundStyle(.secondary) }
        }
        .navigationTitle(L("本地plist工作区"))
        .onChange(of: draft) { _, _ in proposal = nil }
        .task { refresh() }
        .sheet(isPresented: $importing) {
            CopyDocumentPicker { url in
                Task { await importFile(url) }
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .propertyList, defaultFilename: "LilaShift-Local.plist") {
            if case .success = $0 { notice = LilaCopy.localized("文件已导出。", "File exported.") }
            else { notice = LilaCopy.localized("导出未完成。", "Export did not complete.") }
            document = nil
        }
        .confirmationDialog(LilaCopy.localized("本地已有已编辑的相同副本", "An edited copy already exists"),
                            isPresented: Binding(get: { pendingDuplicate != nil },
                                                 set: { if !$0 { pendingDuplicate = nil } }),
                            titleVisibility: .visible) {
            Button(LilaCopy.localized("保留已编辑副本（不覆盖）", "Keep Edited Copy")) {
                if let pending = pendingDuplicate { select(pending.existing) }
                pendingDuplicate = nil
                notice = LilaCopy.localized("已保留已编辑副本，未覆盖。", "Kept the edited copy; nothing was overwritten.")
            }
            Button(LilaCopy.localized("另存为新副本", "Save as New Copy")) {
                if let pending = pendingDuplicate { finishImport(pending.data, name: pending.name, asNew: true) }
                pendingDuplicate = nil
            }
            Button(LilaCopy.localized("恢复原始副本覆盖（保留回退）", "Restore Original Over Edits"), role: .destructive) {
                if let pending = pendingDuplicate {
                    do {
                        select(try store.restoreOriginal(id: pending.existing.id,
                                                         expectedSHA: pending.existing.workingSHA))
                        refresh()
                        notice = LilaCopy.localized("已恢复原始副本，编辑内容保留为回退。", "Original restored; edits kept as rollback.")
                    } catch { notice = transactionNotice(error) }
                }
                pendingDuplicate = nil
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) { pendingDuplicate = nil }
        } message: {
            Text(LilaCopy.localized("导入的文件与本地副本原始内容相同，但副本已被编辑。覆盖前请选择处理方式；恢复原始副本会把编辑内容保留为回退。", "This file matches a local copy that was edited. Choose how to handle it."))
        }
        .confirmationDialog(LilaCopy.localized("用核对过的备份恢复当前副本？", "Restore the current copy from the verified backup?"), isPresented: $restoring, titleVisibility: .visible) {
            // W11: the standard destructive + cancel buttons. The
            // dialog used to rely on the system-provided Cancel;
            // the explicit cancel button states the choice.
            LilaAlert.destructiveButton(L("恢复并校验")) { restore() }
            LilaAlert.cancelButton()
        } message: {
            if let selected {
                let target = restoreLast ? selected.previousSHA : selected.originalSHA
                Text(LilaCopy.localized("当前 SHA256：", "Current SHA256: ") + selected.workingSHA + LilaCopy.localized("\n恢复目标：", "\nRestore target: ") + (target ?? LilaCopy.localized("不可读", "unreadable")))
            }
        }
    }

    private func refresh() {
        do {
            let listing = try store.listCopies()
            records = listing.records
            unreadableCopies = listing.unreadable
        } catch { notice = LilaCopy.localized("无法载入本地副本；未修改文件。", "Could not load local copies; no files were modified.") }
    }

    private func importFile(_ url: URL) async {
        importGeneration += 1
        let generation = importGeneration
        notice = nil
        if url.lastPathComponent.lowercased().hasSuffix(".lilanetbackup") {
            notice = GestaltManager.BackupImportFormat.networkBackup.guidance
            return
        }
        if let size = LocalPlistWorkspace.selectedFileSize(url),
           size > SharedPlistInbox.maximumByteCount {
            notice = GestaltManager.sizeMessage(actual: size, limit: SharedPlistInbox.maximumByteCount,
                                                kind: LilaCopy.localized("文件", "File"))
            return
        }
        do {
            let data = try await Task.detached {
                try LocalPlistWorkspace.readSelectedFile(url, limit: SharedPlistInbox.maximumByteCount)
            }.value
            guard generation == importGeneration, !Task.isCancelled else { return }
            switch GestaltManager.BackupImportFormat.sniff(data, filename: url.lastPathComponent) {
            case .plistBackup:
                break
            case .preferenceBackup:
                notice = LilaCopy.localized("这是偏好备份，请到备份管理页导入恢复；本地工作区只编辑配置 plist 副本。", "This is a preference backup. Import it from Backup Management.")
                return
            case let format:
                notice = format.guidance
                return
            }
            if let outer = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [String: Any], RestoreEngine.proofIssue(in: outer) != nil {
                notice = LilaCopy.localized("这是带设备凭证的密封备份，请到备份管理页导入并验证；本地工作区只编辑未密封的配置副本。", "This is a sealed backup. Import it from Backup Management.")
                return
            }
            guard data.count <= LocalPlistWorkspace.maxBytes else {
                notice = GestaltManager.sizeMessage(actual: data.count, limit: LocalPlistWorkspace.maxBytes,
                                                    kind: LilaCopy.localized("plist 副本", "Plist copy"))
                return
            }
            _ = try LocalPlistWorkspace.editableXML(data)
            // Duplicate of an edited copy: ask before overwriting.
            if let existing = records.first(where: { $0.original == data }) {
                if existing.working == data {
                    select(existing)
                    notice = importSummary(data, name: url.lastPathComponent, changed: false)
                    return
                }
                pendingDuplicate = (data, url.lastPathComponent, existing)
                return
            }
            finishImport(data, name: url.lastPathComponent, asNew: false)
        } catch LocalPlistWorkspace.Failure.tooLarge {
            notice = GestaltManager.sizeMessage(actual: LocalPlistWorkspace.selectedFileSize(url) ?? 0,
                                                limit: SharedPlistInbox.maximumByteCount,
                                                kind: LilaCopy.localized("文件", "File"))
        } catch {
            operationLog.record(.plist, .error, LilaCopy.localized("导入副本未完成", "Copy import did not complete"))
            notice = LilaCopy.localized("导入未完成。需要有效的字典 plist，且不能是链接。", "Import did not complete. A valid dictionary plist is required, and it must not be a link.")
        }
    }

    private func importSummary(_ data: Data, name: String, changed: Bool) -> String {
        let fields = (try? GestaltDocument(data: data))?.extra.count ?? 0
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        return LilaCopy.localized(
            "\(name) · MobileGestalt 配置 plist · \(size) · \(fields) 个字段。校验：结构有效，来源未验证。保存位置：本地工作区副本。\(changed ? "已写入并读回核对。" : "与现有副本一致，未重复写入。")恢复到设备请到备份管理页的备份卡片操作。",
            "\(name) · \(size) · \(fields) fields. Saved to the local workspace.")
    }

    private func finishImport(_ data: Data, name: String, asNew: Bool) {
        do {
            let imported = try store.importCopy(data, name: name)
            select(imported)
            refresh()
            notice = importSummary(data, name: name, changed: true)
            operationLog.record(.plist, .info, LilaCopy.localized("导入副本，已校验原始备份", "Imported a copy; original backup verified"))
        } catch {
            operationLog.record(.plist, .error, LilaCopy.localized("导入副本未完成", "Copy import did not complete"))
            notice = transactionNotice(error)
        }
    }

    private func select(_ record: LocalPlistWorkspace.Record) {
        do {
            draft = try LocalPlistWorkspace.editableXML(record.working)
            selected = record
            proposal = nil
            notice = nil
        } catch { notice = LilaCopy.localized("无法打开此副本。", "Could not open this copy.") }
    }

    private func prepare(_ record: LocalPlistWorkspace.Record) {
        do { proposal = try store.stage(xml: draft, for: record); notice = nil }
        catch LocalPlistWorkspace.Failure.noChange { proposal = nil; notice = LilaCopy.localized("没有字段变化。", "No fields changed.") }
        catch { proposal = nil; notice = LilaCopy.localized("无法生成差异，请核对 XML 格式及大小。", "Could not generate the diff. Check the XML format and size.") }
    }

    private func apply(_ change: LocalPlistWorkspace.Change) {
        guard Data(draft.utf8) == change.bytes else { proposal = nil; return }
        do {
            selected = try store.apply(change)
            proposal = nil
            refresh()
            notice = LilaCopy.localized("副本已保存，读回的 SHA256 与本次差异一致。", "Copy saved; the read-back SHA256 matches this diff.")
            operationLog.record(.plist, .info, LilaCopy.localized("保存副本，已读回核对", "Saved a copy; verified by read-back"))
        } catch {
            proposal = nil
            notice = transactionNotice(error)
            operationLog.record(.plist, .error, LilaCopy.localized("副本写入未得到读回确认", "Copy write was not confirmed by read-back"))
        }
    }

    private func restore() {
        guard let selected else { return }
        do {
            let verified = try restoreLast
                ? store.restorePrevious(id: selected.id, expectedSHA: selected.workingSHA)
                : store.restoreOriginal(id: selected.id, expectedSHA: selected.workingSHA)
            select(verified)
            refresh()
            notice = LilaCopy.localized("恢复后读回的内容与所选备份一致。", "After restore, the read-back content matches the selected backup.")
            operationLog.record(.plist, .info, LilaCopy.localized("恢复副本，已读回核对", "Restored a copy; verified by read-back"))
        } catch {
            notice = transactionNotice(error)
            operationLog.record(.plist, .error, LilaCopy.localized("副本恢复未得到读回确认", "Copy restore was not confirmed by read-back"))
        }
    }

    private func transactionNotice(_ error: Error) -> String {
        switch error as? LocalPlistWorkspace.Failure {
        case .writeRolledBack: return LilaCopy.localized("本次写入未通过验证；已恢复并核对操作前的副本。", "This write failed verification; the pre-operation copy was restored and verified.")
        case .rollbackNotVerified: return LilaCopy.localized("未能验证回滚。请暂停修改并重新核对本地副本。", "Rollback could not be verified. Stop editing and re-check the local copy.")
        default: return LilaCopy.localized("未能确认操作结果；请重新打开本地副本核对。", "The result could not be confirmed; reopen the local copy to check.")
        }
    }

    private func export(_ bytes: Data) {
        // Export self-check: the exported plist must re-import.
        guard (try? RestoreEngine.prepareExternalSandboxCopy(bytes, filename: "export.plist")) != nil else {
            notice = LilaCopy.localized("导出自检失败：此副本无法重新导入，未导出。", "Export self-check failed. Not exported.")
            return
        }
        document = .init(bytes: bytes)
        exporting = true
    }
}
