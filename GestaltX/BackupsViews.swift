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

    @ViewBuilder
    private func backupActions(_ record: BackupRecord) -> some View {
        HStack {
            Button(L("Open")) { Task { await model.openBackup(record) } }
                .disabled(model.changeCount > 0)
            Spacer()
            Button(L("Export")) { exportWarningRecord = record }
            Spacer()
            if model.sourceIsDevice {
                Button(L("Restore")) {
                    Task {
                        guard let preview = await model.previewDeviceRestore(record) else { return }
                        devicePreview = preview
                        restores = record
                    }
                }
                    .disabled(model.changeCount > 0 || record.source != .device)
            }
        }.font(.subheadline).buttonStyle(.borderless).padding(.top, 6)
        Button {
            sandboxPreviewTask?.cancel()
            sandboxPreviewTask = Task {
                let prepared = await model.prepareSandboxBackup(record)
                guard !Task.isCancelled else { return }
                sandboxReview = prepared
            }
        } label: {
            Label(AL("Restore a workspace copy"), systemImage: "doc.badge.plus")
        }
        .font(.subheadline).buttonStyle(.borderless)
        .disabled(model.isBusy)
        // Face ID recovery: restore only the four
        // hardware-identity fields from a verified
        // same-device backup, keeping AI and region.
        // Only a device backup with a recorded digest
        // can prove it belongs to this device.
        if record.source == .device && record.sha256 != nil {
            Button(L("Restore Hardware Identity")) { hardwareRestores = record }
                .disabled(model.changeCount > 0 || !model.hasDocument)
                .font(.subheadline).buttonStyle(.borderless).padding(.top, 2)
        }
    }

    private func backupSection(_ record: BackupRecord, info: BackupLabels, duplicate: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: record.source == .device ? "iphone" : "doc.text").foregroundStyle(Color.gestaltAccent)
                    Text(L(record.reason)).fontWeight(.medium)
                    Spacer()
                }
                Text(record.date, format: .dateTime.year().month().day().hour().minute().second()).font(.subheadline)
                if let version = record.sourceVersionLabel {
                    Text(verbatim: version).font(.caption).foregroundStyle(.secondary)
                }
                controls(for: record, info: info, duplicate: duplicate)
                Text(verificationLabel(record)).font(.caption).foregroundStyle(.secondary)
                Text(record.provenanceLabel).font(.caption).foregroundStyle(.secondary)
                let source = L(record.source == .device ? "Device Backup" : "Local File Backup")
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
            Section(AL("Local configuration copy")) {
                Label(AL(receipt.changed
                         ? "Configuration copy restored and read back in the local workspace."
                         : "The verified workspace copy already matches the backup."),
                      systemImage: "checkmark.circle")
                LabeledContent(AL("Configuration fields"), value: receipt.fieldCount.formatted())
                Text(receipt.verifiedAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
                Text(receipt.proof.label)
                    .font(.footnote).foregroundStyle(.secondary)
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
        .alert(AL("Restore a workspace copy"), isPresented: Binding(
            get: { sandboxReview != nil },
            set: { if !$0 { sandboxReview = nil } }
        )) {
            Button(L("Cancel"), role: .cancel) { sandboxReview = nil }
            Button(AL("Save in local workspace")) {
                if let selected = sandboxReview {
                    Task { await model.saveSandboxBackup(selected, acceptLegacy: selected.requiresConfirmationWithoutProof) }
                }
                sandboxReview = nil
            }
        } message: {
            if let review = sandboxReview {
                Text(workspacePreviewSummary(review))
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
            Button(L("Restore"), role: .destructive) { if let record = hardwareRestores { Task { await model.restoreHardwareIdentity(from: record) } }; hardwareRestores = nil }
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
    }
    private func workspacePreviewSummary(_ review: GestaltManager.WorkspaceBackupPreview) -> String {
        let count = review.fieldCount.formatted()
        let fields = "\(AL("Configuration fields")): \(count)"
        let scope = AL("This only writes the app workspace. It does not change system settings or the original backup.")
        return [review.name, fields, review.proof.label, scope].joined(separator: "\n")
    }
}
