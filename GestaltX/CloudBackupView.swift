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
    @State private var versions: [CloudBackupService.RemoteVersion] = []
    @State private var keyMissing = false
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
                        .disabled(isWorking)
                    Button(L("Unbind"), role: .destructive) {
                        run { try await CloudBackupService.revoke(); return L("This device is no longer bound for cloud backup.") }
                    }
                    .disabled(isWorking)
                } else {
                    Text(L("Get a binding code from your device page on the install site (it recognises this device), then enter it here. Codes work once and expire in 10 minutes."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    TextField(L("Binding code"), text: $bindCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .onChange(of: bindCode) { _, newValue in
                            // Live-normalise: the site's page shows
                            // the code grouped with a hyphen, so a
                            // pasted code becomes the bare 8
                            // characters that actually bind.
                            let normalized = String(
                                CloudBackupService.normalizedBindCode(newValue).prefix(8))
                            if normalized != newValue { bindCode = normalized }
                        }
                    if normalizedBindCode.count < 8 {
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
                                .disabled(isWorking)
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
            if let message {
                Section { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(L("Cloud Backup"))
        .task { await refresh() }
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
            Text(String(format: L("Backed up %@ · %@. Current local records stay untouched; restored backups appear in the backup list."),
                        version.date.formatted(date: .abbreviated, time: .shortened),
                        ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file)))
        }
        .confirmationDialog(
            L("Restore this backup?"),
            isPresented: Binding(get: { pendingFileRestore != nil },
                                 set: { if !$0 { pendingFileRestore = nil } })
        ) {
            Button(L("Restore")) {
                guard let payload = pendingFileRestore else { return }
                pendingFileRestore = nil
                run { Self.restoreMessage(try await CloudBackupPackage.apply(payload)) }
            }
            Button(L("Cancel"), role: .cancel) { pendingFileRestore = nil }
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
                pendingFileRestore = try CloudBackupCrypto.open(Data(contentsOf: url), key: key)
            } catch {
                message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importingKey, allowedContentTypes: [.text, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try Data(contentsOf: url)
                let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let keyData = Data(base64Encoded: text) ?? raw
                message = CloudBackupKeyStore.importKey(data: keyData)
                    ? L("Key imported. Cloud and exported backups can now be decrypted on this device.")
                    : L("That file is not a valid key file.")
                Task { await refresh() }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private static func restoreMessage(_ report: CloudBackupPackage.ApplyReport) -> String {
        String(format: L("Restored %d backups into the backup list. Apply one from the Backups page to write it back to the device."),
               report.installedBackups)
    }

    /// The code as it will be submitted: the field is kept
    /// normalised live, so this is also exactly what the field
    /// shows — hyphens and spaces from the site's grouped
    /// display never reach the server.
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
        deviceTail = CloudBackupKeyStore.loadToken()?.deviceTail
        if deviceTail != nil {
            versions = (try? await CloudBackupService.list()) ?? []
            keyMissing = await CloudBackupAuto.cloudBackupsExistWithoutKey()
        } else {
            versions = []
            keyMissing = false
        }
    }

    private func run(_ operation: @escaping () async throws -> String) {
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
                guard let key = CloudBackupKeyStore.ensureKey() else {
                    throw CloudBackupError.keyUnavailable
                }
                let payload = try await CloudBackupPackage.buildPayload()
                let envelope = try CloudBackupCrypto.seal(payload, key: key)
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("LilaShift-CloudBackup.lilacloud")
                try envelope.write(to: url, options: [.atomic])
                exportBackupURL = url
                message = L("Encrypted backup file is ready to share.")
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func exportKey() {
        guard CloudBackupKeyStore.ensureKey() != nil,
              let data = CloudBackupKeyStore.keyData() else {
            message = CloudBackupError.keyUnavailable.localizedDescription
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift-CloudBackup-Key.txt")
        do {
            try Data(data.base64EncodedString().utf8).write(to: url, options: [.atomic])
            exportKeyURL = url
            message = L("Key file is ready to share. Store it like a password.")
        } catch {
            message = error.localizedDescription
        }
    }
}
