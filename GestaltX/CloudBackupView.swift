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

struct CloudBackupView: View {
    @State private var deviceTail: String?
    @State private var bindingID: String?
    @State private var versions: [CloudBackupService.RemoteVersion] = []
    @State private var keyMissing = false
    @State private var listError: String?
    @State private var refreshID = UUID()
    @State private var loadingVersions = false
    @State private var pendingKey: Data?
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
                Text(L("Official install (dedicated ID): full support. With other signing, a reinstall under a different Keychain group can make the key unreadable; this page detects that and points you to the export-file route below."))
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
                        .onChange(of: autoEnabled) { _, newValue in CloudBackupAuto.isEnabled = newValue }
                    Text(L("When on, changes are uploaded (encrypted) the next time you return to the app."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(L("Back up now")) { run { try await CloudBackupService.backUpNow(); return L("Backup uploaded.") } }
                        .buttonStyle(.borderedProminent)
                        .disabled(isWorking || loadingVersions || keyMissing || listError != nil)
                    Button(L("Unbind"), role: .destructive) {
                        run { try await CloudBackupService.revoke(); return L("This device is no longer bound for cloud backup.") }
                    }
                    .disabled(isWorking)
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
                Text(L("Keep the exported file somewhere safe. It is encrypted with the same key; without the key it cannot be opened."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Export key file")) { exportKey() }
                    .disabled(isWorking)
                Button(L("Import key file")) { importingKey = true }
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
        .onDisappear { discardExports() }
        .refreshable { if !isWorking { await refresh() } }
        .confirmationDialog(LilaCopy.localized("替换本机备份密钥？", "Replace this device’s backup key?"),
                            isPresented: Binding(get: { pendingKey != nil }, set: { if !$0 { pendingKey = nil } }),
                            titleVisibility: .visible, presenting: pendingKey) { data in
            Button(L("Import key file"), role: .destructive) { saveKey(data) }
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
                    let report = try await CloudBackupService.restore(version: version.version)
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
        ) { payload in
            Button(L("Restore")) {
                pendingFileRestore = nil
                run { Self.restoreMessage(try await CloudBackupPackage.apply(payload)) }
            }
            Button(L("Cancel"), role: .cancel) { pendingFileRestore = nil }
        } message: { _ in
            Text(LilaCopy.localized("将合并备份库并恢复包内偏好设置。", "Merge the backup library and restore included preferences."))
        }
        .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                guard let key = CloudBackupKeyStore.loadKey() else {
                    message = L("The backup could not be decrypted. No changes were made.")
                    return
                }
                let envelope = try NetworkHubVault.read(url, limit: CloudBackupPackage.maxPayloadBytes * 2)
                pendingFileRestore = try CloudBackupCrypto.open(envelope, key: key)
            } catch {
                message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importingKey, allowedContentTypes: [.text, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try NetworkHubVault.read(url, limit: 4096)
                let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let keyData = Data(base64Encoded: text) ?? raw
                guard keyData.count == 32 else { message = L("That file is not a valid key file."); return }
                if let old = CloudBackupKeyStore.keyData(), old != keyData { pendingKey = keyData }
                else { saveKey(keyData) }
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

    private func saveKey(_ data: Data) {
        pendingKey = nil
        if CloudBackupKeyStore.importKey(data: data) {
            discardExports()
            UserDefaults.standard.removeObject(forKey: CloudBackupAuto.digestDefaultsKey)
            UserDefaults.standard.removeObject(forKey: CloudBackupAuto.confirmedUploadKey)
            message = LilaCopy.localized("密钥已保存，恢复时还会验证备份。", "Key saved. Each backup is verified at restore time.")
            Task { await refresh() }
        } else { message = L("That file is not a valid key file.") }
    }

    static func restoreMessage(_ report: CloudBackupPackage.ApplyReport) -> String {
        var rows = [String(format: L("Restored %d backups into the backup list. Apply one from the Backups page to write it back to the device."),
                           report.installedBackups)]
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
        let binding = CloudBackupKeyStore.loadToken()
        let tail = binding?.deviceTail
        let identity = binding.map { BackupEngine.sha256Hex(of: Data($0.token.utf8)) }
        if identity != bindingID {
            versions = []; pendingRestore = nil; keyMissing = false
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

    private func exportBackup() {
        isWorking = true
        Task {
            do {
                if CloudBackupKeyStore.loadKey() == nil, CloudBackupKeyStore.loadToken() != nil {
                    let existing = try await CloudBackupService.list()
                    guard existing.isEmpty else { throw CloudBackupError.keyUnavailable }
                }
                guard let key = CloudBackupKeyStore.ensureKey() else {
                    throw CloudBackupError.keyUnavailable
                }
                let payload = try await CloudBackupPackage.buildPayload()
                let envelope = try CloudBackupCrypto.seal(payload, key: key)
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("LilaShift-CloudBackup-" + UUID().uuidString + ".lilacloud")
                try envelope.write(to: url, options: [.atomic, .completeFileProtection])
                if let oldURL = exportBackupURL { try? FileManager.default.removeItem(at: oldURL) }
                exportBackupURL = url
                message = L("Encrypted backup file is ready to share.")
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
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
            try Data(data.base64EncodedString().utf8).write(to: url, options: [.atomic, .completeFileProtection])
            if let oldURL = exportKeyURL { try? FileManager.default.removeItem(at: oldURL) }
            exportKeyURL = url
            message = L("Key file is ready to share. Store it like a password.")
        } catch {
            message = error.localizedDescription
        }
    }
}
