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

/// Deletion protection for the backup an unfinished LegacyAI
/// experiment still depends on (Batch I, aligned with the
/// LS-AUDIT-0011/0012 record hardening). The experiment's
/// pre-write backup is the recovery basis for both the identity
/// restore and the full rollback: deleting it mid-experiment
/// would strand the spoofed identity. The check reads the
/// experiment record through the typed store reader — never
/// through the manager's `load()`-based property, which reports
/// a corrupted record as "no record" and would silently drop
/// the protection exactly when it matters.
enum BackupDeletionProtection {
    /// Why `record` must not be deleted right now, or nil when
    /// deletion is allowed.
    static func blocker(for record: BackupRecord,
                        experiment: LegacyAIExperimentReadResult) -> String? {
        switch experiment {
        case .missing:
            return nil
        case .valid(let experimentRecord):
            guard experimentRecord.phase != .rolledBack,
                  experimentRecord.preWriteBackupID == record.id.uuidString else { return nil }
            return LilaCopy.localized(
                "这份备份是尚未结束的 AI 实验的原始备份，删除后将无法恢复原始身份。先完成身份恢复或全部回滚，再删除。",
                "This backup is the original backup of an unfinished AI experiment. Deleting it would make the original identity unrestorable. Restore the identity or roll back fully before deleting.")
        case .corrupted, .unreadable, .unsupportedVersion, .unsupportedPhase, .invalidStructure:
            // The record exists but cannot be read, so which
            // backup the experiment references is unknowable.
            // The referenced backup is always a device backup
            // (the restore path refuses anything else), so
            // device backups stay protected until the record is
            // dealt with — protection is kept, not dropped.
            guard record.source == .device else { return nil }
            return LilaCopy.localized(
                "AI 实验记录无法读取，无法确认这份设备备份是否仍被实验引用，已暂时禁止删除。先处理实验记录，再删除。",
                "The AI experiment record cannot be read, so it cannot be confirmed whether this device backup is still referenced by the experiment. Deletion is paused; deal with the experiment record first.")
        }
    }

    /// The blocker for `record` against the record currently on
    /// disk. Callers acting on a deletion must use this fresh
    /// read, not a value captured when a card was rendered.
    static func blocker(for record: BackupRecord) -> String? {
        blocker(for: record, experiment: LegacyAIExperimentStore.read())
    }
}

enum BackupQuickSelection {
    // A suggestion is not a restore approval: preview rechecks bytes, origin,
    // current device compatibility, pending edits and the user's confirmation.
    static func latest(_ records: [BackupRecord], installation: String?) -> BackupRecord? {
        records.filter { record in
            guard record.source == .device, record.canVerifyOrigin(installation: installation),
                  !record.isImportedCard, let digest = record.sha256, digest.utf8.count == 64,
                  digest.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  (1...LocalPlistWorkspace.maxBytes).contains(record.byteCount) else { return false }
            return true
        }.max { $0.date < $1.date }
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
    @State private var confirmsClearAnchor = false
    @State private var sandboxReview: GestaltManager.WorkspaceBackupPreview?
    @State private var savedImport: BackupRecord?
    @State private var confirmOriginalDeletion: BackupRecord?
    @State private var comparison: String?
    @State private var readOnlyPreview: GestaltManager.WorkspaceBackupPreview?
    @State private var sandboxPreviewTask: Task<Void, Never>?
    @State private var choosesBackupExport = false
    @State private var backupIndexReady = false
    @State private var creating = false
    @State private var quickMessage: String?
    @State private var previousInstall = false
    @State private var previousManifest: [DeviceAnchor.ManifestEntry] = []
    @AppStorage(CloudBackupPackage.libraryRevisionKey) private var cloudRevision = ""
    @AppStorage(CloudBackupAuto.confirmedUploadKey) private var lastCloudUpload = 0.0
    @AppStorage(CloudBackupAuto.confirmedVersionKey) private var cloudVersion = 0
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
    /// The real reason a deletion was refused by
    /// `BackupDeletionProtection`, shown instead of deleting.
    @State private var deletionNotice: String?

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
        let visible = model.backups.filter { record in
            guard filter == nil || filter == record.source,
                  !favoritesOnly || info.favorites.contains(record.id),
                  !duplicatesOnly || duplicates.contains(record.id) else { return false }
            guard !term.isEmpty else { return true }
            let fields = [L(record.reason), record.provenanceLabel, record.appVersion ?? "",
                          record.appBuild ?? "", record.systemVersion ?? "", record.date.formatted(),
                          record.date.ISO8601Format(), info.notes[record.id] ?? ""]
            return fields.contains { $0.localizedCaseInsensitiveContains(term) }
        }
        let recentID = model.lastSandboxRestore?.importedRecord?.id
        func priority(_ record: BackupRecord) -> Int {
            if record.id == recentID && record.isImportedCard { return 0 }
            if record.isOriginalBackup { return 1 }
            return record.isImportedCard ? 2 : 3
        }
        return visible.sorted { priority($0) < priority($1) }
    }

    private func controls(for record: BackupRecord, info: BackupLabels, duplicate: Bool,
                          deletionBlocker: String?) -> some View {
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
            if let deletionBlocker {
                Label(deletionBlocker, systemImage: "lock.fill")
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
                .disabled(favorite || deletionBlocker != nil)
            }
            .buttonStyle(.borderless)
        }
    }

    private func verificationLabel(_ record: BackupRecord) -> String {
        if record.isImportedCard {
            guard record.isVerifiedImport else {
                return LilaCopy.localized("来源未验证，仅供查看。", "Origin unverified. Preview only.")
            }
            if let check = diagnostics?.backupVerifications.first(where: { $0.record == record }) {
                switch check.status {
                case .failed(let text): return text
                case .notFound: return L("Backup file not found.")
                case .legacyNoDigest: return AL("Legacy backup: no recorded digest.")
                case .verified:
                    if check.layoutMatchesCurrent == false { return L("Verified, but the cache layout differs from this device.") }
                }
            }
            return LilaCopy.localized("导入时已验证来源与完整性。恢复前将重新核对设备适用性。", "Origin and integrity checked on import. Device compatibility is rechecked before restore.")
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
        if let preview = devicePreview {
            lines.append(preview.summary)
            // Checklist 235: per-field before/after diff lines.
            if !preview.fieldDiff.isEmpty { lines.append(preview.diffText) }
        }
        lines.append(record.provenanceLabel)
        if record.sha256 == nil {
            lines.append(L("This is a legacy backup with no recorded digest, so its integrity cannot be proven. Restore only if you trust this file."))
        }
        lines.append(L("The current document is backed up first. Device restores are verified after writing."))
        return lines.joined(separator: "\n")
    }

    private func compare(_ record: BackupRecord, forRestore: Bool) {
        sandboxPreviewTask?.cancel()
        sandboxPreviewTask = Task {
            guard let preview = await model.previewDeviceRestore(record), !Task.isCancelled else { return }
            if forRestore {
                devicePreview = preview
                restores = record
            } else {
                comparison = (record.importedDisplayName ?? record.cardTitle) + "\n" + preview.summary
                    + (preview.fieldDiff.isEmpty ? "" : "\n" + preview.diffText)
            }
        }
    }

    @ViewBuilder
    private func backupActions(_ record: BackupRecord) -> some View {
        let blocked = model.restoreBlocker(record)
        Button {
            compare(record, forRestore: true)
        } label: {
            Label(LilaCopy.localized("恢复到设备", "Restore to Device"), systemImage: "iphone.and.arrow.forward")
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(NativeDesign.prominentFill)
        .disabled(blocked != nil)
        if let blocked {
            Text(blocked).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 10) {
            Button(LilaCopy.localized("查看备份内容", "View Contents"), systemImage: "doc.text") {
                Task { await model.openBackup(record) }
            }.disabled(model.changeCount > 0)
            Button(LilaCopy.localized("对比当前设备配置", "Compare with Device"), systemImage: "arrow.left.arrow.right") {
                compare(record, forRestore: false)
            }.disabled(blocked != nil)
            Button(LilaCopy.localized("导出备份", "Export Backup"), systemImage: "square.and.arrow.up") {
                exportWarningRecord = record
            }
            Button(LilaCopy.localized("恢复为工作区副本", "Restore as Workspace Copy"), systemImage: "doc.badge.plus") {
                sandboxPreviewTask?.cancel()
                sandboxPreviewTask = Task {
                    let prepared = await model.prepareSandboxBackup(record)
                    guard !Task.isCancelled else { return }
                    sandboxReview = prepared
                }
            }
            if record.sha256 != nil {
                Button(LilaCopy.localized("恢复硬件标识", "Restore Hardware Identity")) { hardwareRestores = record }
                    .disabled(blocked != nil)
            }
        }.font(.subheadline).buttonStyle(.borderless)
    }

    private func backupSection(_ record: BackupRecord, info: BackupLabels, duplicate: Bool,
                               deletionBlocker: String?) -> some View {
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
                if record.isImportedCard {
                    LabeledContent(LilaCopy.localized("导入时间", "Imported"), value: record.date.formatted())
                    LabeledContent(LilaCopy.localized("原备份时间", "Original date"),
                                   value: record.originalDate?.formatted() ?? L("Unknown"))
                    if let bytes = record.originalFileSize {
                        LabeledContent(LilaCopy.localized("原文件大小", "Original size"), value: "\(bytes) B")
                    }
                } else {
                    Text(record.date, format: .dateTime.year().month().day().hour().minute().second()).font(.subheadline)
                }
                if let version = record.sourceVersionLabel, !record.isImportedCard || record.originalDate != nil {
                    Text(verbatim: version).font(.caption).foregroundStyle(.secondary)
                } else if record.isImportedCard {
                    Text(LilaCopy.localized("原紫序及系统版本：文件未记录", "Original app and OS versions: not recorded"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                controls(for: record, info: info, duplicate: duplicate, deletionBlocker: deletionBlocker)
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
            if !info.favorites.contains(record.id) && deletionBlocker == nil {
                Button(L("Delete")) { deletes = record }.tint(.red)
            }
        }
    }

    @ViewBuilder
    private var reports: some View {
        if let issue = model.backupIssue {
            Section {
                LilaDiagnosticCard(message: issue.message, details: issue.details, retry: {
                    model.dismissBackupIssue()
                    if let record = issue.retryRecord { compare(record, forRestore: true) }
                    else { choosesBackupExport = true }
                })
                Button(LilaCopy.localized("查找本机原始备份", "Find original device backup")) {
                    query = ""; filter = .device; favoritesOnly = false; duplicatesOnly = false
                    model.dismissBackupIssue()
                }
            }
        }
        if let recent = model.recentRestore {
            Section(LilaCopy.localized("最近一次恢复", "Last Restore")) {
                Text(recent.date.formatted())
                Text(recent.succeeded
                     ? LilaCopy.localized("已回读核对。需要重启的更改，请重启后重新验收。", "Read-back verified. Recheck after restarting.")
                     : LilaCopy.localized("上次未完成恢复，请检查恢复报告和设备状态。", "Restore incomplete. Review the report and device."))
                LabeledContent(LilaCopy.localized("预检差异字段", "Changed fields"), value: recent.changes.formatted())
                if recent.succeeded {
                    LabeledContent(LilaCopy.localized("无需修改的字段", "Unchanged fields"), value: recent.unchanged.formatted())
                }
                Button(LilaCopy.localized("重新验收", "Recheck Device")) { Task { await model.recheckRestoration() } }
                if let result = model.recheckResult { Text(result).fixedSize(horizontal: false, vertical: true) }
            }
        }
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
                        compare(record, forRestore: true)
                    } label: {
                        Label(LilaCopy.localized("恢复到设备", "Restore to Device"), systemImage: "iphone.and.arrow.forward")
                    }
                    .disabled(model.isBusy || model.restoreBlocker(record) != nil)
                    if let blocked = model.restoreBlocker(record) { Text(blocked).font(.footnote) }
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

    private func updateRecognition() async {
        let info = await Task.detached(priority: .utility) {
            (DeviceAnchor.hasPreviousInstall, DeviceAnchor.backupManifest())
        }.value
        guard !Task.isCancelled else { return }
        previousInstall = info.0
        previousManifest = info.1
    }

    private func createQuickBackup() async {
        guard !creating, !model.isBusy, !model.readGatePending, model.changeCount == 0 else { return }
        creating = true
        quickMessage = nil
        defer { creating = false }
        let localFile = model.hasDocument && !model.sourceIsDevice
        if !model.hasDocument || (!localFile && model.lastLiveReadError != nil) {
            await model.connect(showErrorAlert: false)
            guard model.sourceIsDevice, model.lastLiveReadError == nil else {
                quickMessage = model.lastLiveReadError ?? LilaCopy.localized("本次未读到设备配置。", "No device configuration was read.")
                return
            }
        }
        guard !Task.isCancelled, model.changeCount == 0,
              localFile != model.sourceIsDevice, await model.backup() else {
            quickMessage = LilaCopy.localized("未完成本次备份，请核对设备状态和待应用的修改。", "Backup incomplete. Check device state and pending edits.")
            return
        }
        await updateRecognition()
        guard !localFile else {
            quickMessage = LilaCopy.localized("已保存本地文档副本。", "Local file saved.")
            return
        }
        let local = LilaCopy.localized("本机配置已保存。", "Saved locally. ")
        quickMessage = local
        guard !Task.isCancelled else { return }
        switch await CloudBackupAuto.uploadIfChanged() {
        case .localOnly: break
        case .busy:
            quickMessage = local + LilaCopy.localized("另一项云任务进行中，请稍后核对。", "Another cloud transfer is active. Check later.")
        case .firstBackup:
            quickMessage = local + LilaCopy.localized("请在云备份中核对密钥与首次备份。", "Check the key and first upload in Cloud Backup.")
        case .reviewRemote:
            quickMessage = local + LilaCopy.localized("发现已有云端版本，已暂停自动上传。请先核对。", "Existing cloud backup found. Automatic upload paused for review.")
        case .unchanged:
            quickMessage = local + LilaCopy.localized("与上次已核对的内容一致。", "Matches the last confirmed content.")
        case .uploaded(let version):
            quickMessage = local + LilaCopy.localized("云端 v\(version) 已回读核实。", "Cloud v\(version) read back and verified.")
        case .unconfirmed:
            quickMessage = local + LilaCopy.localized("云端未确认，请打开云备份检查。", "Cloud unconfirmed. Open Cloud Backup to check.")
        case .foreignBinding:
            quickMessage = local + LilaCopy.localized("这份云端绑定属于另一台设备，已停止自动上传。请在云备份中重新绑定本机。", "This cloud binding belongs to another device. Automatic upload stopped. Rebind this device in Cloud Backup.")
        }
    }

    @ViewBuilder private var backupOverview: some View {
        let status = !backupIndexReady ? LilaCopy.localized("正在读取", "Loading")
            : (model.backupIssue == nil
               ? String(format: LilaCopy.localized("%d 份记录", "%d records"), model.backups.count)
               : LilaCopy.localized("请核对记录", "Review records"))
        Section {
            LilaSignatureBanner(title: LilaCopy.localized("本机 · 配置备份", "On this device · Configuration"),
                                value: status,
                                detail: LilaCopy.localized("只保存当前配置文稿，不是整机备份。", "Saves a configuration document, not the entire device."),
                                symbol: "externaldrive.badge.timemachine")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .accessibilityIdentifier("local-backup-overview")
            Button { Task { await createQuickBackup() } } label: {
                HStack(spacing: 10) {
                    if creating { ProgressView() }
                    Label(model.hasDocument && !model.sourceIsDevice
                          ? LilaCopy.localized("备份当前本地文档", "Back up current local file")
                          : LilaCopy.localized("一键备份本机配置", "Back up device configuration"),
                          systemImage: "plus.circle.fill")
                }.frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent).tint(NativeDesign.prominentFill)
            .disabled(creating || model.isBusy || model.readGatePending || model.changeCount > 0)
            .accessibilityIdentifier("backup-save-current")
            if let quickMessage { Text(quickMessage).font(.footnote).foregroundStyle(.secondary) }
            if let suggested = BackupQuickSelection.latest(model.backups, installation: model.changeJournal?.deviceID) {
                Button { compare(suggested, forRestore: true) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(LilaCopy.localized("预览并恢复最近的本机备份", "Review and restore latest device backup"),
                              systemImage: "arrow.counterclockwise.circle")
                        Text(suggested.date.formatted(date: .abbreviated, time: .shortened) + " · " + suggested.cardTitle)
                            .font(.footnote).foregroundStyle(.secondary)
                    }.frame(minHeight: LilaSpacing.minTapTarget)
                }
                .disabled(creating || model.readGatePending || model.restoreBlocker(suggested) != nil)
                .accessibilityIdentifier("backup-restore-latest")
            }
            Button(AL("Choose a configuration backup file"), systemImage: "folder") {
                choosesBackupExport = true
            }
            .disabled(model.isBusy)
            DisclosureGroup {
                    Text(L("Backups save the MobileGestalt document you are editing — the device cache on a device, or the file you opened. Restoring writes it back and verifies it by reading it again."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(L("Not covered by these backups: lock screen text (restore it in System Settings); launch images and dialer keypad skins (each has its own Restore); DVT pairing (kept in the Keychain — forget it on the DVT page and pair again); imported wallpaper packs (local copies only)."))
                        .font(.subheadline).foregroundStyle(.secondary)
            } label: {
                Label(L("Backup Coverage"), systemImage: "info.circle")
            }
            .accessibilityIdentifier("backup-coverage")
        } footer: {
            if model.changeCount > 0 {
                Text(L("Save or discard your current changes before opening another plist."))
            }
        }
        Section {
            NavigationLink { CloudBackupView() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(L("Cloud Backup"), systemImage: "icloud")
                    if lastCloudUpload > 0 && cloudVersion > 0 {
                        Text(LilaCopy.localized("上次回读 v\(cloudVersion) · ", "Last verified v\(cloudVersion) · ") +
                             Date(timeIntervalSince1970: lastCloudUpload).formatted(date: .abbreviated, time: .shortened))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(LilaCopy.localized("识别本机绑定 · 查看云端版本与自动备份", "Check device binding, versions and automatic backups"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("local-backup-to-cloud")
            NavigationLink { FullBackupPackageView() } label: {
                Label(L("Full Backup Package"), systemImage: "archivebox")
            }
            NavigationLink { DualVaultBackupView().environmentObject(model) } label: {
                Label(L("Dual-Vault Backup"), systemImage: "lock.shield")
            }
        } header: { Text(L("Packages & Vaults")) }
    }

    private var backupList: some View {
        let info = labels
        let duplicates = BackupLabels.duplicates(diagnostics?.backupVerifications ?? [])
        let records = matches(info, duplicates: duplicates)
        // One typed read per render feeds every card's deletion
        // protection; the delete action re-reads before acting.
        let experimentRead = model.legacyAIExperimentRecordState
        return List {
            if query.isEmpty && !selecting {
                backupOverview
            }
            reports
            if !backupIndexReady {
                ProgressView(LilaCopy.localized("正在核对本机备份…", "Checking local backups…"))
            } else if model.backups.isEmpty {
                ContentUnavailableView(L("No Backups"), systemImage: "externaldrive.badge.timemachine", description: Text(L("A backup is created before each write.")))
            }
            if backupIndexReady && model.backups.isEmpty && previousInstall {
                let manifest = previousManifest
                if !manifest.isEmpty {
                    Section {
                        Label(LilaCopy.localized("认出这台设备了：它以前用过紫序", "This device used LilaShift before"), systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.medium))
                        ForEach(Array(manifest.enumerated()), id: \.offset) { _, entry in
                            HStack {
                                Text(L(entry.name))
                                Spacer()
                                Text(entry.savedAt, format: .dateTime.year().month().day())
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption)
                        }
                        Text(LilaCopy.localized("上面是删掉紫序之前留下的备份名单。备份文件本体当时随软件一起被删，这份名单存在系统钥匙串里、删不掉，所以能认人。伪装的原始身份备份同样存在钥匙串里，在伪装页会自动找回。注意：钥匙串只对同一签名团队可见——用同一证书、同一渠道重装时才能认回；换了证书或渠道（例如改用个人证书重签）重装，钥匙串读不到，就认不回来。",
                                                "These are the backups from before LilaShift was deleted. The backup files themselves were removed with the old install; this list lives in the system Keychain, survives deletion, and is how the device is recognised. The spoof identity backup is in the Keychain too and is recovered automatically on the spoof page. Note: the Keychain is only visible to the same signing team — recognition works when you reinstall with the same certificate through the same channel; reinstalling under a different certificate or channel (for example re-signed with a personal certificate) cannot read the Keychain and cannot be recognised."))
                            .font(.caption).foregroundStyle(.secondary)
                    } header: { Text(LilaCopy.localized("重装识别", "Reinstall Recognition")) }
                }
            }
            if previousInstall {
                Section {
                    Button(LilaCopy.localized("清除重装识别记录", "Clear Reinstall Recognition Record"), role: .destructive) {
                        confirmsClearAnchor = true
                    }
                    Text(LilaCopy.localized("清除后，钥匙串里的安装 ID、备份名单和伪装身份备份镜像都会一并删除；之后删掉紫序重装，将无法再认出这台设备，伪装的原始身份备份也无法自动找回。",
                                            "This deletes the install ID, the backup list and the spoof identity-backup mirror from the Keychain together; after that, deleting and reinstalling LilaShift can no longer recognise this device, and the spoof identity backup cannot be recovered automatically."))
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text(LilaCopy.localized("重装识别", "Reinstall Recognition")) }
            }
            if !model.backups.isEmpty {
                filters(records)
                if records.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            ForEach(records) { record in
                backupSection(record, info: info, duplicate: duplicates.contains(record.id),
                              deletionBlocker: BackupDeletionProtection.blocker(for: record, experiment: experimentRead))
            }
            if query.isEmpty && !selecting {
                Section {
                    Button(L("Clear & Rebuild Cache"), role: .destructive) { confirmsRebuild = true }
                        .disabled(!model.hasDocument || !model.sourceIsDevice || model.isBusy || model.changeCount > 0)
                } header: {
                    Text(LilaCopy.localized("系统维护", "System maintenance"))
                } footer: {
                    Text(L("Deletes the system cache so iOS rebuilds it from the hardware on restart. A backup is taken first."))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: AL("Date, version or backup reason"))
        .navigationTitle(L("Backups")).disabled(model.isBusy)
        .task {
            if let appSession, appSession.document === model {
                await appSession.prepareBackupIndex()
            } else {
                await model.reloadBackups()
            }
            if cloudRevision != model.indexedCloudRevision { await model.reloadBackups() }
            if !Task.isCancelled { backupIndexReady = true }
            await updateRecognition()
        }
        .onChange(of: cloudRevision) { _, revision in
            if revision != model.indexedCloudRevision {
                Task { await model.reloadBackups(); await updateRecognition() }
            }
        }
        .refreshable { await model.reloadBackups(); await updateRecognition() }
        .sheet(isPresented: $choosesBackupExport) {
            CopyDocumentPicker(onFailure: { _ in model.backupSelectionFailed() }, coordinatedRead: true) { url in
                sandboxPreviewTask?.cancel()
                savedImport = nil
                restores = nil
                devicePreview = nil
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
                if (review.sourceRecord == nil && review.requiresConfirmationWithoutProof) || review.proof == .proofUnverified {
                    Button(LilaCopy.localized("仅查看内容", "Preview only")) { readOnlyPreview = review }
                } else if review.duplicateState == .editedCopy {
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
                if review.sourceRecord == nil && !review.requiresConfirmationWithoutProof {
                    Button(LilaCopy.localized("保存并预览设备恢复差异", "Save and Review Device Restore")) {
                        saveReview(review, policy: review.duplicateState == .editedCopy ? .keepEdited : .restoreOriginal,
                                   restoreNow: true)
                    }
                }
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) { sandboxReview = nil }
        } message: {
            if let review = sandboxReview {
                Text(workspacePreviewSummary(review))
            }
        }
        .alert(LilaCopy.localized("备份已成功导入，已保存至本地备份列表。", "Backup imported and saved locally."),
               isPresented: Binding(get: { savedImport != nil }, set: { if !$0 { savedImport = nil } }),
               presenting: savedImport) { record in
            Button(LilaCopy.localized("立即恢复", "Restore Now")) { compare(record, forRestore: true) }
                .disabled(model.restoreBlocker(record) != nil)
            Button(LilaCopy.localized("稍后恢复", "Later"), role: .cancel) { savedImport = nil }
        } message: { record in
            Text(model.restoreBlocker(record) ?? (record.importedDisplayName ?? record.cardTitle))
        }
        .alert(LilaCopy.localized("对比当前配置", "Compare Configuration"),
               isPresented: Binding(get: { comparison != nil }, set: { if !$0 { comparison = nil } })) {
            Button(L("OK"), role: .cancel) { comparison = nil }
        } message: { Text(comparison ?? "") }
        .sheet(isPresented: Binding(get: { readOnlyPreview != nil }, set: { if !$0 { readOnlyPreview = nil } })) {
            if let preview = readOnlyPreview {
                NavigationStack {
                    List {
                        Text(preview.proof.label).foregroundStyle(.secondary)
                        ForEach(model.previewFields(preview), id: \.self) { field in Text(verbatim: field) }
                    }
                    .navigationTitle(LilaCopy.localized("仅查看 · 配置字段", "Preview · Fields"))
                    .toolbar { Button(L("Done")) { readOnlyPreview = nil } }
                }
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
                    if record.isOriginalBackup { confirmOriginalDeletion = record }
                    else { delete(record) }
                }
                deletes = nil
            }
        } message: { Text(L("This removes the local backup permanently. It does not change the device file.")) }
    }

    var body: some View {
        selectionDialogs
        .alert(LilaCopy.localized("这份备份受保护，暂时不能删除", "This backup is protected and cannot be deleted yet"),
               isPresented: Binding(get: { deletionNotice != nil },
                                    set: { if !$0 { deletionNotice = nil } })) {
            Button(L("OK"), role: .cancel) { deletionNotice = nil }
        } message: { Text(deletionNotice ?? "") }
        .alert(LilaCopy.localized("再次确认删除首次原始备份？", "Delete the initial backup permanently?"),
               isPresented: Binding(get: { confirmOriginalDeletion != nil },
                                    set: { if !$0 { confirmOriginalDeletion = nil } }),
               presenting: confirmOriginalDeletion) { record in
            Button(L("Cancel"), role: .cancel) { confirmOriginalDeletion = nil }
            Button(L("Delete"), role: .destructive) { delete(record) }
        } message: { _ in
            Text(LilaCopy.localized("删除后将失去此恢复点。建议先导出完整备份。", "This recovery point will be lost. Export a full copy first."))
        }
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
                        await model.restoreHardwareIdentity(from: record)
                    }
                }
                hardwareRestores = nil
            }
                .disabled(model.isBusy || model.changeCount > 0)
        } message: {
            Text(L("Restore only the original product, board, CPU and model number from this backup. AI and region settings are kept. Restart and test Face ID and dictation afterward."))
        }
        .alert(L("Clear & Rebuild Cache"), isPresented: $confirmsRebuild) {
            Button(L("Cancel"), role: .cancel) { }
            Button(L("Clear & Rebuild Cache"), role: .destructive) { Task { await model.rebuildCache() } }
                .disabled(model.isBusy || model.changeCount > 0)
        } message: {
            Text(L("Deletes the system cache so iOS rebuilds it from the hardware on restart. A backup is taken first."))
        }
        .alert(LilaCopy.localized("清除重装识别记录？", "Clear the reinstall recognition record?"), isPresented: $confirmsClearAnchor) {
            Button(L("Cancel"), role: .cancel) { }
            Button(LilaCopy.localized("清除", "Clear"), role: .destructive) {
                if DeviceAnchor.deleteAll() { previousInstall = false; previousManifest = [] }
                else { deletionNotice = LilaCopy.localized("重装识别记录未清除，请解锁设备后重试。", "Recognition record not removed. Unlock and retry.") }
            }
        } message: {
            Text(LilaCopy.localized("钥匙串里的安装 ID、备份名单和伪装身份备份镜像都会删除。此操作不可恢复：之后重装紫序将无法认出这台设备。", "The install ID, backup list and spoof identity-backup mirror in the Keychain will be deleted. This cannot be undone: a later reinstall of LilaShift will not recognise this device."))
        }
    }
    private func delete(_ record: BackupRecord) {
        guard !labels.favorites.contains(record.id) else { return }
        // Re-check at action time with a fresh read: the
        // protection holds even if the card was rendered from
        // earlier state, and a refusal surfaces its real reason
        // instead of deleting anyway or failing silently.
        if let blocker = BackupDeletionProtection.blocker(for: record) {
            deletionNotice = blocker
            return
        }
        Task {
            await model.deleteBackup(record)
            if !model.backups.contains(where: { $0.id == record.id }) {
                updateLabels { $0.notes[record.id] = nil }
            }
        }
    }

    private func saveReview(_ review: GestaltManager.WorkspaceBackupPreview,
                            policy: GestaltManager.DuplicatePolicy, restoreNow: Bool = false) {
        sandboxReview = nil
        sandboxPreviewTask?.cancel()
        sandboxPreviewTask = Task {
            let outcome = await model.saveSandboxBackup(review, acceptLegacy: review.requiresConfirmationWithoutProof,
                                                        duplicatePolicy: policy)
            guard review.sourceRecord == nil, !Task.isCancelled else { return }
            switch outcome {
            case .saved(let card), .existing(let card):
                query = ""; filter = nil; favoritesOnly = false; duplicatesOnly = false
                if restoreNow { compare(card, forRestore: true) }
                else { savedImport = card }
            case .failed, .cancelled: break
            }
        }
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
        if (review.requiresConfirmationWithoutProof && review.sourceRecord == nil) || review.proof == .proofUnverified {
            lines.append(LilaCopy.localized("仅支持查看。请在本机备份列表查找原件，或从原安装重新导出。", "Preview only. Find the local original or export again from the original installation."))
        } else {
            lines.append(LilaCopy.localized("保存副本不会修改设备。恢复前会重新读取设备并显示差异，确认后将先备份当前配置。", "Saving a copy does not change the device. Review the live differences before confirming. The current configuration will be backed up first."))
        }
        return lines.joined(separator: "\n")
    }
}
