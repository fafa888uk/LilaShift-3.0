// SPDX-License-Identifier: GPL-3.0-only
// Backups view, split out of ContentView.swift in Stage 3.
import SwiftUI
import UniformTypeIdentifiers

struct BackupLabels: Codable, Equatable {
    var favorites = Set<UUID>()
    var notes = [UUID: String]()

    mutating func setNote(_ text: String, for id: UUID) {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[id] = note.isEmpty ? nil : String(note.prefix(160))
    }

    static func duplicates(_ checks: [BackupVerification]) -> Set<UUID> {
        var groups: [String: Set<UUID>] = [:]
        for check in checks where check.status == .verified {
            guard let digest = check.record.sha256, !digest.isEmpty else { continue }
            groups[digest, default: []].insert(check.record.id)
        }
        return Set(groups.values.filter { $0.count > 1 }.flatMap { $0 })
    }

    static func totalBytes(_ records: [BackupRecord]) -> Int64? {
        var total: Int64 = 0
        for record in records {
            guard record.byteCount >= 0 else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(Int64(record.byteCount))
            guard !overflow else { return nil }
            total = sum
        }
        return total
    }
}

struct BackupsView: View {
    let share: (TemporaryExport) -> Void
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.appDocumentSession) private var appSession
    @State private var restores: BackupRecord?
    @State private var devicePreview: GestaltManager.DeviceBackupPreview?
    @State private var deletes: BackupRecord?
    @State private var hardwareRestores: BackupRecord?
    /// The export warning (Stage 6, audit R-3): the record whose
    /// export was requested, shown before any full backup export.
    @State private var exportWarningRecord: BackupRecord?
    @State private var confirmsRebuild = false
    @State private var sandboxReview: GestaltManager.WorkspaceBackupPreview?
    @State private var importedRestores: BackupRecord?
    @State private var sandboxPreviewTask: Task<Void, Never>?
    @State private var choosesBackupExport = false
    @Environment(\.homeDiagnosticsCache) private var diagnostics: HomeDiagnosticsCache?
    @State private var query = ""
    @State private var filter: DocumentSource?

    @AppStorage("LilaShift.backup.labels.v1") private var labelData = Data()
    @State private var favoritesOnly = false
    @State private var duplicatesOnly = false
    @State private var noteRecord: BackupRecord?
    @State private var draft = ""
    @State private var selecting = false
    @State private var selected = Set<UUID>()
    @State private var pendingExport: [BackupRecord] = []

    private var labels: BackupLabels {
        (try? JSONDecoder().decode(BackupLabels.self, from: labelData)) ?? BackupLabels()
    }

    private func updateLabels(_ change: (inout BackupLabels) -> Void) {
        var edited = labels
        change(&edited)
        if let encoded = try? JSONEncoder().encode(edited) { labelData = encoded }
    }

    private func matches(_ info: BackupLabels, duplicates: Set<UUID>) -> [BackupRecord] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.backups.filter { record in
            guard filter == nil || filter == record.source,
                  !favoritesOnly || info.favorites.contains(record.id),
                  !duplicatesOnly || duplicates.contains(record.id) else { return false }
            guard !term.isEmpty else { return true }
            let fields = [L(record.reason), record.provenanceLabel, record.appVersion ?? "",
                          record.appBuild ?? "", record.systemVersion ?? "", record.date.formatted(),
                          record.date.ISO8601Format(), info.notes[record.id] ?? ""]
            return fields.contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }

    private func controls(for record: BackupRecord, info: BackupLabels, duplicate: Bool) -> some View {
        let favorite = info.favorites.contains(record.id)
        return VStack(alignment: .leading, spacing: 8) {
            if selecting {
                Toggle(AL("Include in Export"), isOn: Binding(get: { selected.contains(record.id) }, set: { include in
                    if include { selected.insert(record.id) } else { selected.remove(record.id) }
                }))
            }
            if duplicate {
                Label(AL("Same content as another verified backup"), systemImage: "doc.on.doc")
                    .foregroundStyle(.secondary).font(.caption)
            }
            if let note = info.notes[record.id] { Text(note).font(.subheadline) }
            HStack {
                Button {
                    updateLabels {
                        if favorite { $0.favorites.remove(record.id) }
                        else { $0.favorites.insert(record.id) }
                    }
                } label: {
                    Image(systemName: favorite ? "star.fill" : "star").frame(width: 44, height: 44)
                }
                .accessibilityLabel(favorite ? AL("Remove from Favorites") : AL("Add to Favorites"))
                Button(AL("Backup Note"), systemImage: "square.and.pencil") {
                    draft = info.notes[record.id] ?? ""
                    noteRecord = record
                }
                Spacer()
                Button(role: .destructive) { deletes = record } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44)
                }
                .accessibilityLabel(L("Delete"))
                .disabled(favorite)
            }
            .buttonStyle(.borderless)
        }
    }

    private func verificationLabel(_ record: BackupRecord) -> String {
        if record.isImportedCard {
            return record.isVerifiedImport
                ? LilaCopy.localized("导入时设备凭证已验证，摘要核对一致。", "Import proof verified; digest matches.")
                : LilaCopy.localized("摘要与导入时一致，但来源未验证。恢复到设备前需确认它来自本机。", "Digest matches the import, but the origin is unverified.")
        }
        guard let check = diagnostics?.backupVerifications.first(where: { $0.record == record }) else {
            return AL("Not Checked")
        }
        switch check.status {
        case .notFound: return L("Backup file not found.")
        case .failed(let reason): return reason
        case .legacyNoDigest: return AL("Legacy backup: no recorded digest.")
        case .verified:
            if record.source == .local { return AL("Backup digest verified.") + " · " + AL("Restore a workspace copy") }
            if record.deviceID != RestoreIntelligence.installationDeviceID {
                return AL("Installation identity differs. Review a local copy instead.")
            }
            if check.layoutMatchesCurrent == false { return L("Verified, but the cache layout differs from this device.") }
            return AL("Backup digest verified.")
        }
    }

    private func filters(_ records: [BackupRecord]) -> some View {
        Section {
            Picker(AL("Backup Source"), selection: $filter) {
                Text(AL("All Backups")).tag(nil as DocumentSource?)
                Text(L("Device Backup")).tag(Optional(DocumentSource.device))
                Text(L("Local File Backup")).tag(Optional(DocumentSource.local))
            }
            DisclosureGroup(AL("Export Multiple Backups"), isExpanded: $selecting) {
                let visible = records.filter { selected.contains($0.id) }
                Button(AL("Select Visible Backups")) { selected = Set(records.map(\.id)) }
                Button(AL("Clear Selection")) { selected.removeAll() }
                Button(AL("Export Selected Backups") + " · " + String(visible.count)) {
                    pendingExport = visible
                }.disabled(visible.isEmpty)
            }
            .onChange(of: selecting) { _, expanded in if !expanded { selected.removeAll() } }
            Toggle(AL("Favorite Backups Only"), isOn: $favoritesOnly)
            Toggle(AL("Verified Duplicates Only"), isOn: $duplicatesOnly)
            let total = BackupLabels.totalBytes(records)
            LabeledContent(AL("Selected Backup Size"),
                           value: total.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? AL("Unavailable"))
            if let checked = diagnostics?.lastBackupCheck {
                LabeledContent(AL("Last Backup Check"), value: checked.formatted())
            }
            if duplicatesOnly {
                Text(AL("Review each copy before deleting it. Remove a backup from favorites before deleting it."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func restoreSummary(_ record: BackupRecord) -> String {
        var lines = [String]()
        if let preview = devicePreview { lines.append(preview.summary) }
        lines.append(record.provenanceLabel)
        if record.sha256 == nil {
            lines.append(L("This is a legacy backup with no recorded digest, so its integrity cannot be proven. Restore only if you trust this file."))
        }
        lines.append(L("The current document is backed up first. Device restores are verified after writing."))
        return lines.joined(separator: "\n")
    }

    /// Every card — first backup, device backup, imported
    /// backup — carries the same five entries: open, export,
    /// restore to device, restore as a workspace copy, and
    /// restore hardware identity. An entry that cannot run yet
    /// says why instead of disappearing.
    @ViewBuilder
    private func backupActions(_ record: BackupRecord) -> some View {
        HStack {
            Button(LilaCopy.localized("打开", "Open")) { Task { await model.openBackup(record) } }
                .disabled(model.changeCount > 0)
            Spacer()
            Button(LilaCopy.localized("导出", "Export")) { exportWarningRecord = record }
            Spacer()
            Button(LilaCopy.localized("恢复到设备", "Restore to Device")) {
                if record.source == .local {
                    importedRestores = record
                } else {
                    Task {
                        guard let preview = await model.previewDeviceRestore(record) else { return }
                        devicePreview = preview
                        restores = record
                    }
                }
            }
            .disabled(model.changeCount > 0 || (record.source == .device && !model.sourceIsDevice))
        }.font(.subheadline).buttonStyle(.borderless).padding(.top, 6)
        if model.changeCount > 0 {
            Text(LilaCopy.localized("有未保存的更改，先保存或放弃后才能恢复。", "Save or discard current changes before restoring."))
                .font(.caption).foregroundStyle(.secondary)
        } else if record.source == .device && !model.sourceIsDevice {
            Text(LilaCopy.localized("恢复到设备前请先连接设备读取当前配置。", "Connect to the device before restoring."))
                .font(.caption).foregroundStyle(.secondary)
        }
        Button {
            sandboxPreviewTask?.cancel()
            sandboxPreviewTask = Task {
                let prepared = await model.prepareSandboxBackup(record)
                guard !Task.isCancelled else { return }
                sandboxReview = prepared
            }
        } label: {
            Label(LilaCopy.localized("恢复为工作区副本", "Restore as Workspace Copy"), systemImage: "doc.badge.plus")
        }
        .font(.subheadline).buttonStyle(.borderless)
        .disabled(model.isBusy)
        // Face ID recovery: restore only the four
        // hardware-identity fields, keeping AI and region.
        if record.sha256 != nil {
            Button(LilaCopy.localized("恢复硬件标识", "Restore Hardware Identity")) { hardwareRestores = record }
                .disabled(model.changeCount > 0)
                .font(.subheadline).buttonStyle(.borderless).padding(.top, 2)
        }
    }

    private func backupSection(_ record: BackupRecord, info: BackupLabels, duplicate: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: record.source == .device ? "iphone" : "doc.text").foregroundStyle(Color.gestaltAccent)
                    Text(record.cardTitle).fontWeight(.medium)
                    Spacer()
                }
                if let importedName = record.importedDisplayName {
                    Text(verbatim: importedName).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(record.date, format: .dateTime.year().month().day().hour().minute().second()).font(.subheadline)
                if let version = record.sourceVersionLabel {
                    Text(verbatim: version).font(.caption).foregroundStyle(.secondary)
                }
                controls(for: record, info: info, duplicate: duplicate)
                Text(verificationLabel(record)).font(.caption).foregroundStyle(.secondary)
                Text(record.provenanceLabel).font(.caption).foregroundStyle(.secondary)
                let source = record.isImportedCard
                    ? LilaCopy.localized("导入来源", "Imported")
                    : L(record.source == .device ? "Device Backup" : "Local File Backup")
                let size = ByteCountFormatter.string(fromByteCount: Int64(record.byteCount), countStyle: .file)
                Text(verbatim: "\(source) · \(size)").font(.caption).foregroundStyle(.secondary)
                backupActions(record)
            }.padding(.vertical, 6)
        }.swipeActions(allowsFullSwipe: false) {
            if !info.favorites.contains(record.id) {
                Button(L("Delete")) { deletes = record }.tint(.red)
            }
        }
    }

    @ViewBuilder
    private var reports: some View {
        if let receipt = model.lastSandboxRestore {
            Section(LilaCopy.localized("导入结果 · 本地配置副本", "Import Result · Local Copy")) {
                Label(receipt.changed
                         ? LilaCopy.localized("已保存到本地副本并读回核对。尚未恢复到设备。", "Saved to the local workspace and verified. Not yet restored to the device.")
                         : LilaCopy.localized("本地副本已与此备份一致，未重复写入。", "The local copy already matches this backup."),
                      systemImage: "checkmark.circle")
                if !receipt.sourceName.isEmpty {
                    LabeledContent(LilaCopy.localized("文件名", "File"), value: receipt.sourceName)
                }
                LabeledContent(LilaCopy.localized("类型", "Type"),
                               value: LilaCopy.localized("MobileGestalt 配置 plist 备份", "MobileGestalt plist backup"))
                if receipt.sourceByteCount > 0 {
                    LabeledContent(LilaCopy.localized("大小", "Size"),
                                   value: ByteCountFormatter.string(fromByteCount: Int64(receipt.sourceByteCount), countStyle: .file))
                }
                LabeledContent(LilaCopy.localized("配置字段", "Configuration fields"), value: receipt.fieldCount.formatted())
                if let createdAt = receipt.createdAt {
                    LabeledContent(LilaCopy.localized("备份时间", "Created"), value: createdAt.formatted())
                }
                if let versionLabel = receipt.versionLabel {
                    LabeledContent(LilaCopy.localized("版本", "Version"), value: versionLabel)
                }
                LabeledContent(LilaCopy.localized("校验结果", "Verification"), value: receipt.proof.label)
                LabeledContent(LilaCopy.localized("保存位置", "Saved to"),
                               value: LilaCopy.localized("本地工作区副本 + 备份列表卡片", "Local workspace copy + backup card"))
                LabeledContent(LilaCopy.localized("恢复范围", "Restore scope"),
                               value: LilaCopy.localized("保存副本只写本地；恢复到设备才写系统配置", "Saving writes locally only; device restore writes the system configuration"))
                if let changedFieldCount = receipt.changedFieldCount {
                    LabeledContent(LilaCopy.localized("与当前配置差异", "Differences from current"),
                                   value: changedFieldCount == 0
                                       ? LilaCopy.localized("无变化", "No changes")
                                       : LilaCopy.localized("\(changedFieldCount) 个字段不同", "\(changedFieldCount) fields differ"))
                }
                Text(receipt.verifiedAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
                // The action the 58000036 card was missing: from
                // the import result straight to the device, with
                // the same confirmation as the card entry.
                if let record = receipt.importedRecord {
                    Button {
                        importedRestores = record
                    } label: {
                        Label(LilaCopy.localized("恢复到设备", "Restore to Device"), systemImage: "iphone.and.arrow.forward")
                    }
                    .disabled(model.isBusy || model.changeCount > 0)
                    Button(LilaCopy.localized("查看已导入配置", "View Imported Configuration")) {
                        Task { await model.openBackup(record) }
                    }
                    .disabled(model.changeCount > 0)
                }
                NavigationLink {
                    LocalPlistWorkspaceView()
                } label: {
                    Label(LilaCopy.localized("打开本地工作区", "Open Local Workspace"), systemImage: "folder")
                }
                NavigationLink {
                    MGCompareView()
                } label: {
                    Label(LilaCopy.localized("查看差异", "View Differences"), systemImage: "arrow.left.arrow.right")
                }
                Button(LilaCopy.localized("重新选择文件", "Choose Another File")) {
                    choosesBackupExport = true
                }
                Button(LilaCopy.localized("返回备份管理", "Back to Backup Management")) {
                    model.dismissSandboxReceipt()
                }
            }
        }
        // The eight-step report of the most recent restore
        // attempt (`RestoreEngine`), success or failure. A
        // failed step shows its own detail; nothing here is a
        // summary claim — every step is listed.
        if let report = model.lastRestoreReport {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: report.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(report.succeeded ? Color.green : Color.red)
                        Text(L(report.succeeded ? "Restore complete" : "Restore did not complete")).fontWeight(.medium)
                        Spacer()
                    }
                    if !report.succeeded, let saved = report.preWriteBackup {
                        Text(AL("Pre-restore backup") + " · " + saved.date.formatted())
                            .font(.caption)
                        if report.outcomes.contains(where: { $0.step == .backUpFirst && $0.passed }) {
                            Text(AL("Read the device again before retrying. Rollback has not been independently verified."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(report.outcomes, id: \.step) { outcome in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: outcome.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(outcome.passed ? Color.green : Color.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(outcome.step.displayName).font(.subheadline)
                                Text(outcome.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(.vertical, 6)
            } header: { Text(L("Last Restore Report")) }
        }
    }

    private var backupList: some View {
        let info = labels
        let duplicates = BackupLabels.duplicates(diagnostics?.backupVerifications ?? [])
        let records = matches(info, duplicates: duplicates)
        return List {
            // Backup coverage (stage 7, §8.9): a backup covers
            // only the MobileGestalt document being edited. The
            // lock screen text, launch images, dialer keypad
            // skins, DVT pairing and imported wallpaper packs
            // each live elsewhere and each has its own restore
            // (or none) — the page must say so, so nobody
            // assumes a restore here brings them back.
            Section {
                Text(L("Backups save the MobileGestalt document you are editing — the device cache on a device, or the file you opened. Restoring writes it back and verifies it by reading it again."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("Not covered by these backups: lock screen text (restore it in System Settings); launch images and dialer keypad skins (each has its own Restore); DVT pairing (kept in the Keychain — forget it on the DVT page and pair again); imported wallpaper packs (local copies only)."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: { Text(L("Backup Coverage")) }
            Section {
                Button { Task { await model.backup() } } label: { Label(L("Create Backup"), systemImage: "plus.circle.fill") }
                    .disabled(!model.hasDocument || model.isBusy)
                Button(AL("Choose a configuration backup file"), systemImage: "folder") {
                    choosesBackupExport = true
                }
                .disabled(model.isBusy)
            } footer: {
                if model.changeCount > 0 {
                    Text(L("Save or discard your current changes before opening another plist."))
                }
            }
            Section {
                Button(L("Clear & Rebuild Cache"), role: .destructive) { confirmsRebuild = true }
                    .disabled(!model.hasDocument || !model.sourceIsDevice || model.isBusy || model.changeCount > 0)
            } footer: {
                Text(L("Deletes the system cache so iOS rebuilds it from the hardware on restart. A backup is taken first."))
            }
            if model.backups.isEmpty {
                ContentUnavailableView(L("No Backups"), systemImage: "externaldrive.badge.timemachine", description: Text(L("A backup is created before each write.")))
            }
            if !model.backups.isEmpty {
                filters(records)
                if records.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            ForEach(records) { record in
                backupSection(record, info: info, duplicate: duplicates.contains(record.id))
            }
            reports
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .searchable(text: $query, prompt: AL("Date, version or backup reason"))
        .navigationTitle(L("Backups")).disabled(model.isBusy)
        .task {
            if let appSession, appSession.document === model {
                await appSession.prepareBackupIndex()
            } else {
                await model.reloadBackups()
            }
        }
        .refreshable { await model.reloadBackups() }
        .sheet(isPresented: $choosesBackupExport) {
            CopyDocumentPicker { url in
                sandboxPreviewTask?.cancel()
                sandboxReview = nil
                sandboxPreviewTask = Task {
                    let prepared = await model.prepareSandboxBackupExport(url)
                    guard !Task.isCancelled else { return }
                    sandboxReview = prepared
                }
            }
        }
        .onDisappear {
            sandboxPreviewTask?.cancel()
            sandboxPreviewTask = nil
            sandboxReview = nil
        }
    }

    private var restoreDialogs: some View {
        backupList
        .alert(LilaCopy.localized("恢复偏好备份？", "Restore preference backup?"),
               isPresented: Binding(
                get: { model.pendingPreferencePreview != nil },
                set: { if !$0 { model.pendingPreferencePreview = nil } })) {
            Button(L("Cancel"), role: .cancel) { model.pendingPreferencePreview = nil }
            Button(LilaCopy.localized("恢复", "Restore")) {
                // Capture before the alert dismissal clears it.
                let preview = model.pendingPreferencePreview
                model.pendingPreferencePreview = nil
                if let preview {
                    Task { await model.confirmPreferenceRestore(preview) }
                }
            }
        } message: {
            if let preview = model.pendingPreferencePreview {
                Text(LilaCopy.localized("已识别为紫序偏好备份。将恢复以下设置，当前设置会被覆盖：\n", "Recognized as a LilaShift preference backup. These settings will be overwritten:\n")
                    + preview.changes.map { "· " + GestaltManager.preferenceFieldName($0) }
                        .joined(separator: "\n"))
            }
        }
        .confirmationDialog(LilaCopy.localized("导入此备份？", "Import this backup?"),
                            isPresented: Binding(
                                get: { sandboxReview != nil },
                                set: { if !$0 { sandboxReview = nil } }),
                            titleVisibility: .visible) {
            if let review = sandboxReview {
                if review.duplicateState == .editedCopy {
                    Button(LilaCopy.localized("保留已编辑副本（不覆盖）", "Keep Edited Copy")) {
                        saveReview(review, policy: .keepEdited)
                    }
                    Button(LilaCopy.localized("另存为新副本", "Save as New Copy")) {
                        saveReview(review, policy: .saveAsNew)
                    }
                    Button(LilaCopy.localized("恢复原始副本覆盖（保留回退）", "Restore Original Over Edits"), role: .destructive) {
                        saveReview(review, policy: .restoreOriginal)
                    }
                } else {
                    Button(LilaCopy.localized("保存到本地副本", "Save to Local Copy")) {
                        saveReview(review, policy: .restoreOriginal)
                    }
                }
                if review.sourceRecord == nil || review.sourceRecord?.isImportedCard == true {
                    Button(LilaCopy.localized("保存并恢复到设备", "Save and Restore to Device"), role: .destructive) {
                        let selected = review
                        sandboxReview = nil
                        Task {
                            await model.saveSandboxBackup(
                                selected, acceptLegacy: selected.requiresConfirmationWithoutProof,
                                duplicatePolicy: selected.duplicateState == .editedCopy ? .keepEdited : .restoreOriginal)
                            if let record = model.lastSandboxRestore?.importedRecord {
                                await model.restoreImportedBackupCard(
                                    record, userConfirmedUnverified: selected.requiresConfirmationWithoutProof)
                            }
                        }
                    }
                }
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) { sandboxReview = nil }
        } message: {
            if let review = sandboxReview {
                Text(workspacePreviewSummary(review))
            }
        }
        .alert(LilaCopy.localized("恢复到设备？", "Restore to device?"),
               isPresented: Binding(get: { importedRestores != nil },
                                    set: { if !$0 { importedRestores = nil } })) {
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) { importedRestores = nil }
            Button(LilaCopy.localized("恢复到设备", "Restore to Device"), role: .destructive) {
                if let record = importedRestores {
                    // This dialog is the explicit warning
                    // confirmation for an unverified card.
                    Task {
                        await model.restoreImportedBackupCard(
                            record, userConfirmedUnverified: !record.isVerifiedImport)
                    }
                }
                importedRestores = nil
            }
            .disabled(model.isBusy || model.changeCount > 0)
        } message: {
            if let record = importedRestores {
                Text(importedRestoreSummary(record))
            }
        }
        .alert(L("Restore this backup?"), isPresented: Binding(get: { restores != nil }, set: { if !$0 { restores = nil } })) {
            Button(L("Cancel"), role: .cancel) { restores = nil }
            Button(L("Restore")) {
                if let record = restores, let preview = devicePreview {
                    Task { await model.restore(record, allowLegacyNoDigest: record.sha256 == nil, previewDigest: preview.digest) }
                }
                restores = nil
                devicePreview = nil
            }
                .disabled(model.isBusy || model.changeCount > 0)
        } message: {
            if let record = restores {
                Text(verbatim: restoreSummary(record))
            } else {
                Text(L("The current document is backed up first. Device restores are verified after writing."))
            }
        }
    }

    private var selectionDialogs: some View {
        restoreDialogs
        .alert(AL("Export Selected Backups"), isPresented: Binding(
            get: { !pendingExport.isEmpty }, set: { if !$0 { pendingExport = [] } }
        ), presenting: pendingExport) { items in
            Button(L("Cancel"), role: .cancel) { pendingExport = [] }
            Button(L("Export Full")) {
                pendingExport = []
                Task {
                    if let archive = await model.exportBackupArchive(items) {
                        selected.removeAll()
                        selecting = false
                        share(archive)
                    }
                }
            }
        } message: { items in
            Text(String(items.count) + " · " + AL("This ZIP includes full configuration files and device identifiers. Keep it private. Extract it before opening an individual backup."))
        }
        .alert(AL("Backup Note"), isPresented: Binding(get: { noteRecord != nil }, set: { if !$0 { noteRecord = nil } })) {
            TextField(AL("Backup Note"), text: $draft)
            Button(AL("Save Backup Note")) {
                if let record = noteRecord { updateLabels { $0.setNote(draft, for: record.id) } }
                noteRecord = nil
            }
            Button(L("Cancel"), role: .cancel) { noteRecord = nil }
        } message: {
            Text(AL("Up to 160 characters. Notes stay on this device and are excluded from exports."))
        }
        .alert(L("Delete this backup?"), isPresented: Binding(get: { deletes != nil }, set: { if !$0 { deletes = nil } })) {
            Button(L("Cancel"), role: .cancel) { deletes = nil }
            Button(L("Delete"), role: .destructive) {
                if let record = deletes, !labels.favorites.contains(record.id) {
                    Task {
                        await model.deleteBackup(record)
                        if !model.backups.contains(where: { $0.id == record.id }) {
                            updateLabels { $0.notes[record.id] = nil }
                        }
                    }
                }
                deletes = nil
            }
        } message: { Text(L("This removes the local backup permanently. It does not change the device file.")) }
    }

    var body: some View {
        selectionDialogs
        // Export warning (Stage 6, audit R-3): the full backup
        // contains this device's UDID and serial number. The
        // de-identified export removes them and cannot be restored.
        .alert(L("Export this backup?"), isPresented: Binding(get: { exportWarningRecord != nil }, set: { if !$0 { exportWarningRecord = nil } })) {
            Button(L("Cancel"), role: .cancel) { exportWarningRecord = nil }
            Button(L("Export De-identified")) { if let record = exportWarningRecord { Task { if let url = await model.exportBackupDeidentified(record) { share(url) } } }; exportWarningRecord = nil }
            Button(L("Export Full")) { if let record = exportWarningRecord { Task { if let url = await model.exportBackup(record) { share(url) } } }; exportWarningRecord = nil }
        } message: { Text(L("The full file contains this device's UDID and serial number. Anyone with the file can identify this device. De-identified removes the UDID, serial number and chip ID; the de-identified file cannot be restored.")) }
        .alert(L("Restore Hardware Identity"), isPresented: Binding(get: { hardwareRestores != nil }, set: { if !$0 { hardwareRestores = nil } })) {
            Button(L("Cancel"), role: .cancel) { hardwareRestores = nil }
            Button(L("Restore"), role: .destructive) {
                if let record = hardwareRestores {
                    Task {
                        await model.restoreHardwareIdentity(
                            from: record, userConfirmedUnverified: record.source == .local && !record.isVerifiedImport)
                    }
                }
                hardwareRestores = nil
            }
                .disabled(model.isBusy || model.changeCount > 0)
        } message: {
            if let record = hardwareRestores, record.source == .local, !record.isVerifiedImport {
                Text(LilaCopy.localized("警告：此导入备份来源未验证。仅恢复原始产品、主板、CPU 与型号，保留 AI 与地区设置；物理标识不符会被拒绝。完成后重启并测试面容 ID 与听写。", "Warning: unverified import. Only hardware identity fields are restored; mismatches are rejected."))
            } else {
                Text(L("Restore only the original product, board, CPU and model number from this backup. AI and region settings are kept. Restart and test Face ID and dictation afterward."))
            }
        }
        .alert(L("Clear & Rebuild Cache"), isPresented: $confirmsRebuild) {
            Button(L("Cancel"), role: .cancel) { }
            Button(L("Clear & Rebuild Cache"), role: .destructive) { Task { await model.rebuildCache() } }
                .disabled(model.isBusy || model.changeCount > 0)
        } message: {
            Text(L("Deletes the system cache so iOS rebuilds it from the hardware on restart. A backup is taken first."))
        }
    }
    private func saveReview(_ review: GestaltManager.WorkspaceBackupPreview,
                            policy: GestaltManager.DuplicatePolicy) {
        sandboxReview = nil
        Task {
            await model.saveSandboxBackup(review, acceptLegacy: review.requiresConfirmationWithoutProof,
                                          duplicatePolicy: policy)
        }
    }

    private func importedRestoreSummary(_ record: BackupRecord) -> String {
        var lines = [
            record.importedDisplayName ?? record.filename,
            LilaCopy.localized("范围：把此备份的 MobileGestalt 配置写入设备，写入前自动备份当前配置，写入后回读核对。完成后请重启设备。", "Scope: writes this MobileGestalt configuration to the device, backing up the current one first and verifying by read-back. Restart afterwards."),
        ]
        if record.isVerifiedImport {
            lines.append(LilaCopy.localized("导入时设备凭证已验证。", "The import proof was verified."))
        } else {
            lines.append(LilaCopy.localized("警告：此备份来源未验证，无法证明来自本机。仅在确认它来自本机时继续；布局或标识不符会被拒绝。", "Warning: this backup is unverified. Only continue if it came from this device."))
        }
        return lines.joined(separator: "\n")
    }

    private func workspacePreviewSummary(_ review: GestaltManager.WorkspaceBackupPreview) -> String {
        var lines = [review.name]
        lines.append(LilaCopy.localized("类型：MobileGestalt 配置 plist 备份", "Type: MobileGestalt plist backup"))
        lines.append(LilaCopy.localized("大小：", "Size: ")
            + ByteCountFormatter.string(fromByteCount: Int64(review.sourceByteCount), countStyle: .file))
        lines.append(LilaCopy.localized("配置字段：\(review.fieldCount)", "Fields: \(review.fieldCount)"))
        if let createdAt = review.createdAt {
            lines.append(LilaCopy.localized("备份时间：", "Created: ") + createdAt.formatted())
        }
        if let versionLabel = review.versionLabel {
            lines.append(LilaCopy.localized("版本：", "Version: ") + versionLabel)
        }
        lines.append(LilaCopy.localized("校验结果：", "Verification: ") + review.proof.label)
        if let changed = review.changedFieldCount {
            lines.append(changed == 0
                ? LilaCopy.localized("与当前配置相比：无变化", "Compared with current: no changes")
                : LilaCopy.localized("与当前配置相比：\(changed) 个字段不同", "Compared with current: \(changed) fields differ"))
        }
        switch review.duplicateState {
        case .none: break
        case .identical:
            lines.append(LilaCopy.localized("本地已有相同副本，保存不会重复写入。", "An identical local copy already exists."))
        case .editedCopy:
            lines.append(LilaCopy.localized("本地副本已被编辑。请选择保留编辑、另存为新副本，或恢复原始副本覆盖（编辑内容会保留为回退）。", "The local copy was edited. Choose how to handle it."))
        }
        lines.append(LilaCopy.localized("「保存到本地副本」只写本地工作区并生成备份卡片，不修改设备；「保存并恢复到设备」会写入系统配置，写入前自动备份当前配置，完成后请重启设备。", "Saving writes locally only. Restoring to the device writes the system configuration; restart afterwards."))
        if review.requiresConfirmationWithoutProof {
            lines.append(LilaCopy.localized("警告：此备份无凭证、来源未验证。继续即表示你确认它来自本机并接受风险。", "Warning: unverified backup. Continuing confirms it came from this device."))
        }
        return lines.joined(separator: "\n")
    }
}
