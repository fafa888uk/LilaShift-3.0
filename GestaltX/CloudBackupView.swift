// SPDX-License-Identifier: GPL-3.0-only
//
//  CloudBackupView.swift
//  6.4: the cloud backup page. Copy discipline follows the rest
//  of the Backups area: what is covered, what can fail and why,
//  stated before the buttons — including the two honest limits
//  (a lost key means lost cloud backups; some signing shapes
//  cannot keep the key across a reinstall, and this page says
//  so and routes to the file export instead).

import SwiftUI
import UniformTypeIdentifiers

private enum CloudBackupFileIO {
    static func readEnvelope(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadKey() != nil else { throw CloudBackupError.keyUnavailable }
        let encrypted = try NetworkHubVault.read(url, limit: CloudBackupPackage.maxPayloadBytes * 2)
        try Task.checkCancellation()
        guard !encrypted.isEmpty else { throw CloudBackupError.invalidPackage }
        return encrypted
    }
}

struct CloudBackupView: View {
    @State private var deviceTail: String?
    @State private var bindingID: String?
    @State private var versions: [CloudBackupService.RemoteVersion] = []
    @State private var keyMissing = false
    @State private var listError: String?
    @State private var refreshID = UUID()
    @State private var loadingVersions = false
    private struct KeyReplacement {
        let data: Data
        let previousDigest: String
    }
    @State private var pendingKey: KeyReplacement?
    @State private var awaitingReadback = false
    @State private var pendingNewVersion: String?
    @State private var pendingUnbind: String?
    @State private var transferID: UUID?
    @State private var fileTask: Task<Void, Never>?
    @State private var bindCode = ""
    @State private var autoEnabled = CloudBackupAuto.isEnabled
    @State private var message: String?
    @State private var isWorking = false
    @State private var isBinding = false
    @State private var pendingRestore: CloudBackupService.RemoteVersion?
    @State private var exportBackupURL: URL?
    @State private var exportKeyURL: URL?
    @State private var importingBackup = false
    @State private var importingKey = false
    @State private var pendingFileRestore: Data?

    var body: some View {
        List {
            Section {
                Label(L("Cloud Backup"), systemImage: "icloud.fill")
                    .font(.title3.bold()).foregroundStyle(LilaColors.brand)
                if loadingVersions {
                    ProgressView(LilaCopy.localized("正在同步版本…", "Updating versions…"))
                } else if let listError {
                    Label(listError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button(L("Refresh")) { Task { await refresh() } }.disabled(isWorking)
                } else if let latest = versions.last {
                    Text(LilaCopy.localized("最近备份 · 版本 ", "Latest backup · Version ") + String(latest.version))
                        .font(.headline)
                    Text(latest.date, format: .dateTime).font(.subheadline).foregroundStyle(.secondary)
                } else if deviceTail != nil {
                    Text(LilaCopy.localized("尚无云端版本", "No cloud versions yet"))
                } else {
                    Text(LilaCopy.localized("绑定本机后可查看历史版本。", "Bind this device to view past versions."))
                }
                Text(LilaCopy.localized("恢复会合并备份记录并处理偏好设置，不会直接写入设备系统。桌面布局仅保存目录。",
                                        "Restore merges records and processes preferences without writing system settings. Only the layout index is included."))
                    .font(.footnote).foregroundStyle(.secondary)
            }.listRowBackground(LilaColors.brand.opacity(0.08))
            if let message {
                Section { Text(message).font(.subheadline).textSelection(.enabled) }
            }
            Section {
                Text(L("Cloud backup encrypts your backups on this device before uploading. The server only stores ciphertext — it never sees your data or your key."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("The encryption key stays in this device's Keychain and syncs through iCloud Keychain when it is on. If the key is lost, cloud backups cannot be decrypted — not even by us."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("Reinstalling with a different signing identity or Keychain group can make your old key unavailable. Export the encrypted backup and keep the key file separately before switching."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: {
                Text(L("How it works"))
            }

            if keyMissing {
                Section {
                    Label(L("Key missing on this device"), systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    Text(L("A cloud backup exists for this device, but its encryption key is not in this Keychain, so it cannot be decrypted here. Import the key file from your old install, or export a fresh backup file from it instead."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }

            Section {
                if let deviceTail {
                    LabeledContent(L("Bound device"), value: "…\(deviceTail)")
                    Toggle(L("Automatic backup"), isOn: $autoEnabled)
                        .onChange(of: autoEnabled) { _, newValue in
                            CloudBackupAuto.isEnabled = newValue
                            autoEnabled = CloudBackupAuto.isEnabled
                        }
                    Text(L("When on, changes are uploaded (encrypted) the next time you return to the app."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if awaitingReadback {
                        Label(LilaCopy.localized("上次上传尚未核实。先回读原版本，避免重复上传。",
                                                 "The last upload is unconfirmed. Check it before sending another copy."),
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                        Button(LilaCopy.localized("单独新建一份备份…", "Create a separate backup…")) {
                            pendingNewVersion = bindingID
                        }
                        .disabled(isWorking || loadingVersions || keyMissing || listError != nil)
                    }
                    Button(awaitingReadback ? LilaCopy.localized("核实后继续备份", "Verify and continue") : L("Back up now")) {
                        if let bindingID { backUp(bindingID, allowNewVersion: false) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || loadingVersions || keyMissing || listError != nil)
                    .confirmationDialog(
                        LilaCopy.localized("新建版本会占用云端名额，空间已满时会轮换最早的版本。",
                                           "Creating a version uses a cloud slot and may rotate out the oldest backup."),
                        isPresented: Binding(get: { pendingNewVersion != nil },
                                             set: { if !$0 { pendingNewVersion = nil } }),
                        titleVisibility: .visible, presenting: pendingNewVersion
                    ) { expected in
                        Button(LilaCopy.localized("新建版本", "Create new version"), role: .destructive) {
                            pendingNewVersion = nil
                            backUp(expected, allowNewVersion: true)
                        }
                        Button(L("Cancel"), role: .cancel) { pendingNewVersion = nil }
                    }
                    Button(L("Unbind"), role: .destructive) { pendingUnbind = bindingID }
                        .disabled(isWorking || loadingVersions || bindingID == nil)
                } else {
                    Text(LilaCopy.localized("在安装页获取本机的一次性绑定码，有效期 30 分钟。", "Get a one-time code from this device’s install page. It expires in 30 minutes."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    TextField(L("Binding code"), text: $bindCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .onChange(of: bindCode) { _, newValue in
                            // Live-normalise: the site's page shows
                            // the code grouped with a hyphen, so a
                            // pasted code becomes the bare 8
                            // characters that actually bind.
                            let normalized = CloudBackupService.normalizedBindCode(newValue)
                            if normalized != newValue { bindCode = normalized }
                        }
                    if normalizedBindCode.count > 8 {
                        Text(LilaCopy.localized("绑定码只有 8 位，请检查粘贴的内容。", "Binding codes have exactly 8 characters. Check the pasted text."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if normalizedBindCode.count < 8 {
                        Text(String(format: LilaCopy.localized(
                            "绑定码是 8 位，还差 %d 位",
                            "Binding codes are 8 characters — %d more to go"),
                            8 - normalizedBindCode.count))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(L("Bind this device")) { bindDevice() }
                        .disabled(isWorking || normalizedBindCode.count != 8)
                    if isBinding {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text(LilaCopy.localized("正在绑定…", "Binding…"))
                        }
                        .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(L("Cloud Backup"))
            }

            if deviceTail != nil && !versions.isEmpty {
                Section {
                    ForEach(versions.reversed()) { version in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(version.date, format: .dateTime)
                                    .font(.subheadline)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L("Restore")) { pendingRestore = version }
                                .disabled(isWorking || loadingVersions || keyMissing || listError != nil)
                        }
                    }
                } header: {
                    Text(L("Cloud versions"))
                }
            }

            Section {
                Button(L("Export encrypted backup file")) { exportBackup() }
                    .disabled(isWorking)
                Button(L("Import backup file")) { importingBackup = true }
                    .disabled(isWorking)
                Text(L("Keep the exported file somewhere safe. It is encrypted with the same key; without the key it cannot be opened."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Export key file")) { exportKey() }
                    .disabled(isWorking)
                Button(L("Import key file")) { importingKey = true }
                    .disabled(isWorking)
                Text(L("The key file unlocks every cloud and exported backup. Anyone who has it can read your backups — store it like a password."))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let exportBackupURL {
                    ShareLink(item: exportBackupURL) {
                        Label(L("Share backup file"), systemImage: "square.and.arrow.up")
                    }
                }
                if let exportKeyURL {
                    ShareLink(item: exportKeyURL) {
                        Label(L("Share key file"), systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text(L("Backup file"))
            }

            if isWorking { ProgressView() }
        }
        .navigationTitle(L("Cloud Backup"))
        .task { await refresh() }
        .onDisappear {
            fileTask?.cancel()
            if transferID != nil { isWorking = false }
            fileTask = nil
            transferID = nil
            pendingFileRestore = nil
            pendingKey = nil
            pendingNewVersion = nil
            pendingUnbind = nil
            pendingRestore = nil
            discardExports()
        }
        .refreshable { if !isWorking { await refresh() } }
        .confirmationDialog(LilaCopy.localized("确认解除本机云备份绑定？", "Unbind cloud backup on this device?"),
                            isPresented: Binding(get: { pendingUnbind != nil },
                                                 set: { if !$0 { pendingUnbind = nil } }),
                            titleVisibility: .visible, presenting: pendingUnbind) { expected in
            Button(L("Unbind"), role: .destructive) {
                pendingUnbind = nil
                run {
                    try await CloudBackupService.revoke(expectedBindingID: expected)
                    return L("This device is no longer bound for cloud backup.")
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingUnbind = nil }
        }
        .confirmationDialog(LilaCopy.localized("替换本机备份密钥？", "Replace this device’s backup key?"),
                            isPresented: Binding(get: { pendingKey != nil }, set: { if !$0 { pendingKey = nil } }),
                            titleVisibility: .visible, presenting: pendingKey) { data in
            Button(L("Import key file"), role: .destructive) { saveKey(data.data, replacing: data.previousDigest) }
            Button(L("Cancel"), role: .cancel) { pendingKey = nil }
        } message: { _ in
            Text(LilaCopy.localized("请先导出原密钥。替换后旧备份可能无法解密。", "Export the old key first. Old backups may become unreadable."))
        }
        .confirmationDialog(
            L("Restore this backup?"),
            isPresented: Binding(get: { pendingRestore != nil },
                                 set: { if !$0 { pendingRestore = nil } }),
            presenting: pendingRestore
        ) { version in
            Button(L("Restore")) {
                pendingRestore = nil
                run {
                    let report = try await CloudBackupService.restore(version: version)
                    return Self.restoreMessage(report)
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingRestore = nil }
        } message: { version in
            Text(String(format: LilaCopy.localized("备份时间 %@ · %@。将合并备份库并恢复包内偏好设置，请先保存当前设置。", "Backup %@ · %@. This merges the library and restores included preferences. Save current settings first."),
                        version.date.formatted(date: .abbreviated, time: .shortened),
                        ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file)))
        }
        .confirmationDialog(
            L("Restore this backup?"),
            isPresented: Binding(get: { pendingFileRestore != nil },
                                 set: { if !$0 { pendingFileRestore = nil } }),
            presenting: pendingFileRestore
        ) { envelope in
            Button(L("Restore")) {
                pendingFileRestore = nil
                run { Self.restoreMessage(try await CloudBackupService.restoreLocal(envelope)) }
            }
            Button(L("Cancel"), role: .cancel) { pendingFileRestore = nil }
        } message: { _ in
            Text(LilaCopy.localized("将合并备份库并恢复包内偏好设置。", "Merge the backup library and restore included preferences."))
        }
        .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json, .data]) { result in
            switch result {
            case .success(let url): importBackup(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importingKey, allowedContentTypes: [.text, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try NetworkHubVault.read(url, limit: 4096)
                let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let keyData = raw.count == 32 ? raw : (Data(base64Encoded: text) ?? raw)
                guard keyData.count == 32 else { message = L("That file is not a valid key file."); return }
                if let old = CloudBackupKeyStore.keyData(), old != keyData {
                    pendingKey = KeyReplacement(data: keyData, previousDigest: BackupEngine.sha256Hex(of: old))
                } else { saveKey(keyData) }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func discardExports() {
        for url in [exportKeyURL, exportBackupURL].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
        exportKeyURL = nil
        exportBackupURL = nil
    }

    private func saveKey(_ data: Data, replacing prior: String? = nil) {
        pendingKey = nil
        guard CloudBackupAuto.uploadGate.begin() else {
            message = CloudBackupError.transferBusy.localizedDescription
            return
        }
        defer { CloudBackupAuto.uploadGate.end() }
        if CloudBackupKeyStore.importKey(data: data, replacing: prior) {
            discardExports()
            pendingFileRestore = nil
            message = LilaCopy.localized("密钥已保存，恢复时还会验证备份。", "Key saved. Each backup is verified at restore time.")
            Task { await refresh() }
        } else {
            message = LilaCopy.localized("密钥保存未核实。请解锁后重新检查本机密钥。",
                                        "Key storage was not verified. Unlock and check the current key again.")
        }
    }

    private func backUp(_ expected: String, allowNewVersion: Bool) {
        run {
            try await CloudBackupService.backUpNow(expectedBindingID: expected, allowNewVersion: allowNewVersion)
            return LilaCopy.localized("云端备份已回读核实。", "Cloud backup verified by readback.")
        }
    }

    static func restoreMessage(_ report: CloudBackupPackage.ApplyReport) -> String {
        var rows = [String(format: L("Restored %d backups into the backup list. Apply one from the Backups page to write it back to the device."),
                           report.installedBackups)]
        if report.skippedLibraryFiles > 0 {
            rows.append(LilaCopy.localized("已略过重复、不完整或与本机不匹配的文件。",
                                           "Duplicate, incomplete or device-incompatible files were skipped."))
        }
        if report.preferenceRestoreIncomplete {
            rows.append(LilaCopy.localized("备份库已合并，但偏好恢复未完成。请核对设置后重试；本次已停止后续身份恢复。", "The library was merged, but preferences were not fully restored. Review settings before retrying. Identity restore was skipped."))
        }
        if report.identityUnconfirmed {
            rows.append(LilaCopy.localized("身份备份恢复未确认。请保留现有备份，核对本机记录。", "Identity recovery is unconfirmed. Keep your backups and check local records."))
        }
        if report.recognitionUnconfirmed {
            rows.append(LilaCopy.localized("重装识别记录未能核实，请保留导出文件。", "The reinstall record is unconfirmed. Keep the exported file."))
        }
        if report.preferencesApplied { rows.append(LilaCopy.localized("偏好已恢复。", "Preferences restored.")) }
        if report.preferencesAlreadyMatched { rows.append(LilaCopy.localized("偏好已一致。", "Preferences already matched.")) }
        if report.journalPending { rows.append(LilaCopy.localized("恢复日志待核对。", "Restore journal needs review.")) }
        if report.identityRestored { rows.append(LilaCopy.localized("身份备份已恢复。", "Identity backup restored.")) }
        if report.originalValuesInstalled { rows.append(LilaCopy.localized("原始值已导入。", "Original values imported.")) }
        return rows.joined(separator: " ")
    }

    private var normalizedBindCode: String {
        CloudBackupService.normalizedBindCode(bindCode)
    }

    private func bindDevice() {
        isBinding = true
        run {
            defer { isBinding = false }
            let tail = try await CloudBackupService.bind(code: bindCode)
            bindCode = ""
            return String(format: L("Bound to this device (…%@)."), tail)
        }
    }

    private func refresh() async {
        let id = UUID()
        refreshID = id
        awaitingReadback = UserDefaults.standard.data(forKey: CloudBackupAuto.pendingUploadKey) != nil
        let binding = CloudBackupKeyStore.loadToken()
        let tail = binding?.deviceTail
        let identity = binding.map { CloudBackupService.identity($0.token) }
        if identity != bindingID {
            versions = []; pendingRestore = nil; keyMissing = false
            pendingUnbind = nil; pendingNewVersion = nil; pendingKey = nil
            discardExports()
            bindingID = identity
        }
        deviceTail = tail
        listError = nil
        loadingVersions = tail != nil
        guard tail != nil else { return }
        defer { if id == refreshID { loadingVersions = false } }
        do {
            let listed = try await CloudBackupService.list()
            guard id == refreshID else { return }
            guard let current = CloudBackupKeyStore.loadToken(),
                  bindingID == CloudBackupService.identity(current.token),
                  listed.allSatisfy({ $0.belongs(to: current.token) }) else {
                versions = []; pendingRestore = nil; deviceTail = nil
                pendingUnbind = nil; pendingNewVersion = nil; pendingKey = nil
                bindingID = nil
                discardExports()
                throw CloudBackupError.changedSelection
            }
            if let selection = pendingRestore, !listed.contains(selection) { pendingRestore = nil }
            versions = listed
            keyMissing = !listed.isEmpty && CloudBackupKeyStore.loadKey() == nil
        } catch {
            guard id == refreshID else { return }
            listError = LilaCopy.localized("版本刷新失败，已保留上次结果。", "Refresh failed. Last known versions are retained.")
        }
    }

    private func run(_ operation: @escaping () async throws -> String) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do {
                message = try await operation()
            } catch {
                message = error.localizedDescription
            }
            await refresh()
            isWorking = false
        }
    }

    private func finishTransfer(_ id: UUID) {
        guard transferID == id else { return }
        transferID = nil
        fileTask = nil
        isWorking = false
    }

    private func importBackup(_ url: URL) {
        guard !isWorking else { return }
        let id = UUID()
        transferID = id
        isWorking = true
        fileTask = Task { @MainActor in
            defer { finishTransfer(id) }
            do {
                let envelope = try await CloudBackupFileIO.readEnvelope(url)
                guard transferID == id, !Task.isCancelled else { return }
                pendingFileRestore = envelope
            } catch {
                guard transferID == id, !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }

    private func exportBackup() {
        guard !isWorking else { return }
        let id = UUID()
        transferID = id
        isWorking = true
        fileTask = Task { @MainActor in
            defer { finishTransfer(id) }
            do {
                let envelope = try await CloudBackupService.localExport()
                guard transferID == id, !Task.isCancelled else { return }
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("LilaShift-CloudBackup-" + UUID().uuidString + ".lilacloud")
                try Self.writeVerifiedExport(envelope, to: url)
                if let oldURL = exportBackupURL { try? FileManager.default.removeItem(at: oldURL) }
                exportBackupURL = url
                message = L("Encrypted backup file is ready to share.")
            } catch {
                guard transferID == id, !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }

    static func writeVerifiedExport(_ data: Data, to url: URL) throws {
        // Callers generate fresh paths in the app's private temporary directory.
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CloudBackupError.exportUnverified }
        try data.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
        do {
            guard try Data(contentsOf: url, options: .uncached) == data else { throw CloudBackupError.exportUnverified }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw CloudBackupError.exportUnverified
        }
    }

    private func exportKey() {
        // Export only the existing key; never manufacture a replacement.
        guard let data = CloudBackupKeyStore.keyData(), data.count == 32 else {
            message = CloudBackupError.keyUnavailable.localizedDescription
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift-CloudBackup-Key-" + UUID().uuidString + ".txt")
        do {
            try Self.writeVerifiedExport(Data(data.base64EncodedString().utf8), to: url)
            guard CloudBackupKeyStore.keyData() == data else {
                try? FileManager.default.removeItem(at: url)
                throw CloudBackupError.keyUnavailable
            }
            if let oldURL = exportKeyURL { try? FileManager.default.removeItem(at: oldURL) }
            exportKeyURL = url
            message = L("Key file is ready to share. Store it like a password.")
        } catch {
            message = error.localizedDescription
        }
    }
}
