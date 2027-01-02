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

/// A failed or in-flight refresh is never advertised as "no backups".
enum CloudBackupDisplayState: Equatable {
    case unbound, loading, refreshFailed, missingKey, empty, available

    static func resolve(bound: Bool, loading: Bool, failed: Bool, missingKey: Bool,
                        hasVersions: Bool) -> Self {
        guard bound else { return .unbound }
        if loading { return .loading }
        if failed { return .refreshFailed }
        if missingKey { return .missingKey }
        return hasVersions ? .available : .empty
    }

    var permitsUpload: Bool { self == .available || self == .empty }
    var permitsRestore: Bool { self == .available }
}

/// Cloud and file transfers share the envelope format, but importing a file
/// never binds, uploads, or applies it. Confirmation remains in the view.
enum CloudBackupFileIO {
    static func read(_ url: URL) async throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        guard CloudBackupKeyStore.loadKey() != nil else { throw CloudBackupError.keyUnavailable }
        let encrypted = try NetworkHubVault.read(url, limit: CloudBackupPackage.maxPayloadBytes * 2)
        try Task.checkCancellation()
        guard !encrypted.isEmpty else { throw CloudBackupError.invalidPackage }
        return encrypted
    }

    static func export() async throws -> URL {
        let envelope = try await CloudBackupService.localExport()
        try Task.checkCancellation()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift-CloudBackup-" + UUID().uuidString + ".lilacloud")
        try writeVerifiedExport(envelope, to: url)
        return url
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
}

struct CloudBackupView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var model: GestaltManager
    @State private var localTail: String?
    @State private var localUDID: String?
    @State private var signingScopeOurs = true
    @State private var autoBindConsent = CloudBackupKeyStore.autoBindConsented
    @State private var bindingForeign = false
    @State private var pendingUnbind: String?
    @State private var transferID: UUID?
    @State private var fileTask: Task<Void, Never>?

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
    @AppStorage(CloudBackupAuto.pendingUploadKey) private var pendingReceipt: Data?
    @State private var pendingNewVersion: String?
    @State private var pendingDiscard: String?
    @State private var bindingUnreadable = false
    @State private var bindCode = ""
    @State private var autoEnabled = CloudBackupAuto.isEnabled
    @AppStorage(CloudBackupScope.defaultsKey) private var selectedMask = CloudBackupScope.all.rawValue
    @AppStorage(CloudBackupAuto.confirmedVersionKey) private var confirmedVersion = 0
    @AppStorage(CloudBackupAuto.confirmedUploadKey) private var confirmedAt = 0.0
    @State private var message: String?
    @State private var isWorking = false
    @State private var isBinding = false
    @State private var pendingRestore: CloudBackupService.RemoteVersion?
    @State private var exportBackupURL: URL?
    @State private var exportKeyURL: URL?
    @State private var importingBackup = false
    @State private var importingKey = false
    @State private var pendingFileRestore: Data?

    private var display: CloudBackupDisplayState {
        .resolve(bound: bindingID != nil && deviceTail != nil, loading: loadingVersions,
                 failed: listError != nil, missingKey: keyMissing, hasVersions: !versions.isEmpty)
    }

    private var headline: String {
        switch display {
        case .unbound:
            return bindingUnreadable ? LilaCopy.localized("绑定状态待确认", "Binding unconfirmed")
                : LilaCopy.localized("尚未绑定", "Not bound")
        case .loading: return LilaCopy.localized("正在同步", "Refreshing")
        case .refreshFailed: return LilaCopy.localized("版本待确认", "Versions unconfirmed")
        case .missingKey: return LilaCopy.localized("需要原密钥", "Original key needed")
        case .empty: return LilaCopy.localized("尚无云端版本", "No cloud versions yet")
        case .available:
            return LilaCopy.localized("最近备份 · 版本 ", "Latest backup · Version ") + String(versions.last?.version ?? 0)
        }
    }

    private var detail: String {
        switch display {
        case .available:
            guard let version = versions.last else { return "" }
            return version.date.formatted(date: .abbreviated, time: .shortened) + " · " +
                ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file)
        case .unbound:
            if bindingUnreadable {
                return LilaCopy.localized("先解锁设备，再下拉刷新。本次不消耗绑定码。",
                                          "Unlock and pull to refresh. No code will be used.")
            }
            return LilaCopy.localized("绑定设备后可同步版本，也可使用本地加密文件。", "Bind your device to sync versions, or use an encrypted file.")
        case .missingKey:
            return LilaCopy.localized("先从原安装环境导入密钥。", "Import your original key first.")
        case .refreshFailed:
            return LilaCopy.localized("刷新成功前暂停手动上传与恢复。", "Refresh before uploading or restoring.")
        case .empty:
            return LilaCopy.localized("可创建第一份云备份。", "You can make your first cloud backup.")
        case .loading:
            return LilaCopy.localized("正在核对本机绑定与云端版本。", "Checking this binding and its versions.")
        }
    }

    @ViewBuilder private var cloudSummary: some View {
        Section {
            LilaSignatureBanner(title: L("Cloud Backup"), value: headline, detail: detail, symbol: "icloud.fill")
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                .accessibilityIdentifier("cloud-backup-banner")
            if loadingVersions {
                ProgressView(LilaCopy.localized("正在同步版本…", "Updating versions…"))
            } else if let listError {
                Label(listError, systemImage: "exclamationmark.triangle").foregroundStyle(LilaColors.warning)
                Button(L("Refresh")) { Task { await refresh() } }.disabled(isWorking)
            } else if let latest = versions.last, display.permitsRestore, latest.bindingID == bindingID {
                Button { pendingRestore = latest } label: {
                    Label(LilaCopy.localized("恢复最近一次备份", "Restore latest backup"), systemImage: "icloud.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)
                .accessibilityIdentifier("cloud-restore-latest")
            }
            if bindingID != nil && confirmedAt > 0 && confirmedVersion > 0 {
                LabeledContent(LilaCopy.localized("上次上传回读 · v\(confirmedVersion)", "Last upload verified · v\(confirmedVersion)"),
                               value: Date(timeIntervalSince1970: confirmedAt).formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text(LilaCopy.localized("备份在本机加密，请单独保管密钥。恢复会合并记录与偏好，不直接回写系统。桌面布局仅保存目录。",
                                    "Encrypted locally. Keep the key separately. Restore merges records and preferences, not system settings. Layout is an index only."))
        }
    }

    @ViewBuilder private var bindingSection: some View {
        Section {
            if let deviceTail, let bindingID {
                LabeledContent(L("Bound device"), value: "…\(deviceTail)")
                    .privacySensitive()
                LabeledContent(LilaCopy.localized("本机识别", "This device"),
                               value: localTail.map { "…\($0)" } ?? LilaCopy.localized("未读取", "Not read"))
                    .privacySensitive()
                if bindingForeign {
                    Label(LilaCopy.localized("这份绑定属于另一台设备，已停止上传。解除绑定后，用本机安装页的绑定码重新绑定。",
                                             "This binding belongs to another device, so uploads are stopped. Unbind, then bind this device with a code from its own install page."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
                Toggle(L("Automatic backup"), isOn: $autoEnabled)
                    .disabled(isWorking)
                    .onChange(of: autoEnabled) { _, newValue in
                        CloudBackupAuto.isEnabled = newValue
                        autoEnabled = CloudBackupAuto.isEnabled
                    }
                Text(LilaCopy.localized("首次请点「立即备份」。开启后，创建本机备份或返回紫序时会检查变化并加密上传。如已有云端记录，先核对最近版本。",
                                        "Start with Back up now. When enabled, saving a local backup or returning checks for changes and uploads them encrypted. Review existing versions first."))
                    .font(.footnote).foregroundStyle(.secondary)
                if let failureReason = CloudBackupAuto.lastFailureReason {
                    Label(failureReason, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
                if pendingReceipt != nil {
                    Label(LilaCopy.localized("上次上传待核实。先检查原版本，避免重复占用空间。",
                                             "Check the last upload before using another backup slot."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                    Button(LilaCopy.localized("单独新建一份备份…", "Create a separate backup…")) {
                        pendingNewVersion = bindingID
                    }
                    .disabled(isWorking || !display.permitsUpload || bindingForeign)
                    .confirmationDialog(
                        LilaCopy.localized("新建备份可能替换最早的云端版本，仍要继续吗？",
                                           "A separate backup may replace the oldest cloud version. Continue?"),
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
                    Button(LilaCopy.localized("核对待核实记录…", "Check the pending record…")) {
                        pendingDiscard = bindingID
                    }
                    .disabled(isWorking || !display.permitsUpload || bindingForeign)
                    .confirmationDialog(
                        LilaCopy.localized("继续后会先核对云端状态：云端确实没有这条备份时，才清除待核实记录并重新备份；已在云端时只完成核实，不会重复上传。仍要继续吗？",
                                           "Continuing checks the cloud first: only if this backup is truly absent will the pending record be cleared and a new backup made; if it is already in the cloud, it is only verified — nothing is uploaded again. Continue?"),
                        isPresented: Binding(get: { pendingDiscard != nil },
                                             set: { if !$0 { pendingDiscard = nil } }),
                        titleVisibility: .visible, presenting: pendingDiscard
                    ) { expected in
                        Button(LilaCopy.localized("先核对云端", "Check the cloud first")) {
                            pendingDiscard = nil
                            discardPendingAndBackUp(expected)
                        }
                        Button(L("Cancel"), role: .cancel) { pendingDiscard = nil }
                    }
                }
                Button { backUp(bindingID, allowNewVersion: false) } label: {
                    Label(pendingReceipt == nil ? L("Back up now")
                            : LilaCopy.localized("核实后继续备份", "Verify and continue"),
                          systemImage: "icloud.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(NativeDesign.prominentFill)
                .disabled(isWorking || !display.permitsUpload || bindingForeign)
                .accessibilityIdentifier("cloud-backup-upload")
            } else if !signingScopeOurs {
                Label(LilaCopy.localized("此签名来源不在云备份服务范围内。云备份只服务紫序证书签名的安装；本地备份功能照常可用。",
                                         "This signing source is outside the cloud backup service. Cloud backup serves LilaShift certificate-signed installs only; local backups keep working."),
                      systemImage: "lock.shield")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Toggle(LilaCopy.localized("自动绑定（证书签名）", "Auto-bind (certificate-signed)"), isOn: $autoBindConsent)
                    .disabled(isWorking)
                    .onChange(of: autoBindConsent) { _, newValue in
                        CloudBackupKeyStore.autoBindConsented = newValue
                        if newValue { attemptAutoBind() }
                    }
                Text(LilaCopy.localized("用紫序证书签名的安装打开后会自动识别本机并绑定，免输绑定码。绑定会把本机设备密钥的公钥登记到服务器，恢复与下载都要用本机密钥证明身份；备份内容仍在本机加密。首次绑定只对已在签名服务登记的设备开放。",
                                        "Certificate-signed installs identify this device and bind automatically — no code to type. Binding registers this device key's public half with the server; restore and download must prove the key. Contents stay encrypted on-device. First binding is limited to devices registered with the signing service."))
                    .font(.footnote).foregroundStyle(.secondary)
                if localUDID == nil {
                    Text(LilaCopy.localized("本机标识暂时读不到，自动绑定不可用，可用下方绑定码。",
                                             "This device's identity is not readable right now, so auto-binding is unavailable. Use the binding code below."))
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
                if let autoBindError = CloudBackupAuto.lastAutoBindError {
                    Label(autoBindError, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
                Divider()
                Text(LilaCopy.localized("在安装页获取本机的一次性绑定码，有效期 30 分钟。", "Get a one-time code from this device’s install page. It expires in 30 minutes."))
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField(L("Binding code"), text: $bindCode)
                    .font(.title3.monospaced().weight(.medium))
                    .frame(minHeight: LilaSpacing.minTapTarget)
                    .privacySensitive().disabled(isWorking || bindingUnreadable)
                    .accessibilityIdentifier("cloud-binding-code")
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
                } else if !normalizedBindCode.isEmpty && normalizedBindCode.count < 8 {
                    Text(String(format: LilaCopy.localized(
                        "绑定码是 8 位，还差 %d 位",
                        "Binding codes are 8 characters — %d more to go"),
                        8 - normalizedBindCode.count))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if normalizedBindCode.count == 8 && !CloudBackupService.isValidBindCode(normalizedBindCode) {
                    Text(LilaCopy.localized("绑定码仅包含英文字母和数字。", "Use only letters A–Z and numbers."))
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
                Button { bindDevice() } label: {
                    Label(L("Bind this device"), systemImage: "link")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
                }
                .buttonStyle(.borderedProminent)
                .tint(NativeDesign.prominentFill)
                .disabled(isWorking || bindingUnreadable || !CloudBackupService.isValidBindCode(normalizedBindCode))
                .accessibilityIdentifier("cloud-bind-device")
                if isBinding {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text(LilaCopy.localized("正在绑定…", "Binding…"))
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(LilaCopy.localized("本机与云端", "This device & cloud"))
        }
    }

    private func include(_ section: CloudBackupScope) -> Binding<Bool> {
        Binding(get: { CloudBackupScope(rawValue: selectedMask).contains(section) }, set: { enabled in
            var selection = CloudBackupScope.current()
            if enabled { selection.insert(section) } else { selection.remove(section) }
            selectedMask = selection.rawValue
        })
    }

    @ViewBuilder private var scopeSection: some View {
        Section {
            Label(LilaCopy.localized("设备配置备份库与原始值", "Configuration library and original values"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.gestaltAccent)
            Toggle(LilaCopy.localized("紫序偏好和工具排序", "Preferences and tool order"), isOn: include(.preferences))
            Toggle(LilaCopy.localized("身份恢复资料（如有）", "Identity recovery data, if available"), isOn: include(.recovery))
            Toggle(LilaCopy.localized("桌面布局目录（仅索引）", "Home layout index only"), isOn: include(.layoutIndex))
        } header: {
            Text(LilaCopy.localized("备份范围", "Backup scope"))
        } footer: {
            Text(LilaCopy.localized("适用于新建云备份及导出的加密文件。未勾选的项目不再加入新版本，不删除已有版本。系统配置从本机备份库收集，不是整机镜像。",
                                    "For new cloud backups and encrypted exports. Excluded sections stay in old versions. Configurations come from the local library, not a full device image."))
        }.disabled(isWorking)
    }

    @ViewBuilder private var versionSection: some View {
        let rows = display.permitsRestore ? Array(versions.dropLast()) : versions
        if deviceTail != nil && !rows.isEmpty {
            Section {
                ForEach(rows.reversed()) { version in
                    let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(LilaCopy.localized("版本 ", "Version ") + String(version.version))
                                .font(.subheadline.weight(.semibold))
                            Text(version.date, format: .dateTime)
                                .font(.subheadline)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(version.size), countStyle: .file))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if typeSize < .xxLarge { Spacer(minLength: 0) }
                        Button(L("Restore")) { pendingRestore = version }
                            .buttonStyle(.bordered)
                            .disabled(isWorking || !display.permitsRestore || version.bindingID != bindingID)
                    }
                }
            } header: {
                Text(listError == nil ? LilaCopy.localized("更早的版本", "Earlier versions") : LilaCopy.localized("上次读取的版本", "Last known versions"))
            }
        }
    }

    @ViewBuilder private var fileSection: some View {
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
    }

    private var cloudList: some View {
        List {
            cloudSummary
            if let message {
                Section { Text(message).font(.subheadline).textSelection(.enabled) }
            }
            Section {
                DisclosureGroup {
                    Text(L("Cloud backup encrypts your backups on this device before uploading. The server only stores ciphertext — it never sees your data or your key."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(L("The encryption key stays in this device's Keychain and syncs through iCloud Keychain when it is on. If the key is lost, cloud backups cannot be decrypted — not even by us."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(L("Reinstalling with a different signing identity or Keychain group can make your old key unavailable. Export the encrypted backup and keep the key file separately before switching."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } label: {
                    Label(L("How it works"), systemImage: "lock.shield")
                        .frame(minHeight: LilaSpacing.minTapTarget)
                }
                .accessibilityIdentifier("cloud-backup-coverage")
            }

            if keyMissing {
                Section {
                    Label(L("Key missing on this device"), systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    Text(L("A cloud backup exists for this device, but its encryption key is not in this Keychain, so it cannot be decrypted here. Import the key file from your old install, or export a fresh backup file from it instead."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }

            bindingSection
            scopeSection
            versionSection
            fileSection
            if let bindingID {
                Section {
                    Button(L("Unbind"), role: .destructive) { pendingUnbind = bindingID }
                        .disabled(isWorking || loadingVersions)
                        .accessibilityIdentifier("cloud-unbind")
                } footer: {
                    Text(LilaCopy.localized("更换设备前，请先单独保存备份文件和密钥。", "Keep separate copies of the backup and key before changing devices."))
                }
            }
            if isWorking { ProgressView() }
        }
    }

    var body: some View {
        cloudList
        .navigationTitle(L("Cloud Backup"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .task {
            signingScopeOurs = CloudBackupSigningScope.isOurs
            CloudBackupAuto.identityProvider = { [weak model] in
                model?.snapshot?.document.extra["UniqueDeviceID"] as? String
            }
            await refresh()
        }
        .onDisappear { discardExports() }
        .refreshable { if !isWorking { await refresh() } }
        .confirmationDialog(LilaCopy.localized("解除本机云备份绑定？", "Unbind this device from cloud backup?"),
                            isPresented: Binding(get: { pendingUnbind != nil }, set: { if !$0 { pendingUnbind = nil } }),
                            titleVisibility: .visible, presenting: pendingUnbind) { expected in
            Button(L("Unbind"), role: .destructive) {
                pendingUnbind = nil
                run {
                    try await CloudBackupService.revoke(expectedBindingID: expected)
                    return L("This device is no longer bound for cloud backup.")
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingUnbind = nil }
        } message: { _ in
            Text(LilaCopy.localized("本机将停止云端同步，再次访问需要重新绑定。不会删除本地备份和密钥。",
                                    "Sync will stop until you bind again. Local backups and the key will be kept."))
        }
        .confirmationDialog(LilaCopy.localized("替换本机备份密钥？", "Replace this device’s backup key?"),
                            isPresented: Binding(get: { pendingKey != nil }, set: { if !$0 { pendingKey = nil } }),
                            titleVisibility: .visible, presenting: pendingKey) { data in
            Button(L("Import key file"), role: .destructive) {
                saveKey(data.data, replacing: data.previousDigest)
            }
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
            case .success(let file): importBackup(file)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { message = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $importingKey, allowedContentTypes: [.text, .data]) { result in
            guard case .success(let url) = result else {
                if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                    message = error.localizedDescription
                }
                return
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try NetworkHubVault.read(url, limit: 4096)
                let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let keyData = Data(base64Encoded: text) ?? raw
                guard keyData.count == 32 else { message = L("That file is not a valid key file."); return }
                if let old = CloudBackupKeyStore.keyData(), old != keyData {
                    pendingKey = KeyReplacement(data: keyData, previousDigest: BackupEngine.sha256Hex(of: old))
                }
                else { saveKey(keyData) }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func discardExports() {
        pendingKey = nil
        pendingNewVersion = nil
        pendingDiscard = nil
        pendingRestore = nil
        pendingUnbind = nil
        pendingFileRestore = nil
        if transferID != nil {
            transferID = nil
            fileTask?.cancel()
            fileTask = nil
            isWorking = false
        }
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

    private func discardPendingAndBackUp(_ expected: String) {
        guard !bindingForeign else {
            message = LilaCopy.localized("这份绑定属于另一台设备，已停止上传。解除绑定后，用本机安装页的绑定码重新绑定。",
                                         "This binding belongs to another device, so uploads are stopped. Unbind, then bind this device with a code from its own install page.")
            return
        }
        guard display.permitsUpload, bindingID == expected else {
            message = CloudBackupError.bindingChanged.localizedDescription
            return
        }
        run {
            // The service checks the server inside the upload gate
            // before anything is cleared; the copy below states
            // only the outcome that actually happened.
            switch try await CloudBackupService.discardPendingAfterServerCheck(expectedBindingID: expected) {
            case .verifiedOnServer(let version):
                return LilaCopy.localized("已核对：这条备份已在云端，版本 v\(version) 已核实，未清除记录、未重复上传。",
                                          "Checked: this backup is already in the cloud. Version v\(version) is verified; nothing was cleared or uploaded again.")
            case .discardedAndBackedUp(let version):
                return LilaCopy.localized("已核对：云端确实没有这条备份，已清除待核实记录并重新备份，云端备份 v\(version) 已回读核实。",
                                          "Checked: this backup was not in the cloud. The pending record was cleared and a new backup made; cloud backup v\(version) is verified by readback.")
            }
        }
    }

    private func backUp(_ expected: String, allowNewVersion: Bool) {
        guard !bindingForeign else {
            message = LilaCopy.localized("这份绑定属于另一台设备，已停止上传。解除绑定后，用本机安装页的绑定码重新绑定。",
                                         "This binding belongs to another device, so uploads are stopped. Unbind, then bind this device with a code from its own install page.")
            return
        }
        guard display.permitsUpload, bindingID == expected else {
            message = CloudBackupError.bindingChanged.localizedDescription
            return
        }
        run {
            let version = try await CloudBackupService.backUpNow(expectedBindingID: expected, allowNewVersion: allowNewVersion)
            return LilaCopy.localized("云端备份 v\(version) 已回读核实。", "Cloud backup v\(version) verified by readback.")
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

    private func attemptAutoBind() {
        guard !isWorking, !isBinding, let udid = localUDID, !udid.isEmpty else { return }
        isBinding = true
        run {
            defer { isBinding = false }
            guard CloudBackupKeyStore.loadToken() == nil else { throw CloudBackupError.bindingChanged }
            let tail = try await CloudBackupService.autoBind(udid: udid)
            CloudBackupAuto.lastAutoBindError = nil
            return String(format: LilaCopy.localized("已自动绑定本机（…%@）。", "This device was auto-bound (…%@)."), tail)
        }
    }

    private func bindDevice() {
        guard !isWorking, !isBinding, !bindingUnreadable, CloudBackupService.isValidBindCode(normalizedBindCode) else { return }
        let code = normalizedBindCode
        isBinding = true
        run {
            defer { isBinding = false }
            guard CloudBackupKeyStore.loadToken() == nil else { throw CloudBackupError.bindingChanged }
            let tail = try await CloudBackupService.bind(code: code)
            bindCode = ""
            return String(format: L("Bound to this device (…%@)."), tail)
        }
    }

    private func refresh() async {
        let id = UUID()
        refreshID = id
        let binding = CloudBackupKeyStore.loadToken()
        bindingUnreadable = binding == nil && !CloudBackupKeyStore.canBindNewToken()
        let tail = binding?.deviceTail
        let identity = binding.map { CloudBackupService.identity($0.token) }
        if identity != bindingID {
            versions = []; pendingRestore = nil; keyMissing = false
            pendingUnbind = nil; pendingNewVersion = nil; pendingKey = nil; pendingDiscard = nil
            bindingID = identity
        }
        deviceTail = tail
        // Auto-identify this device from its own identity document
        // and check the binding against it: a binding restored onto
        // a different device must not receive this device's uploads.
        let localUDIDValue = model.snapshot?.document.extra["UniqueDeviceID"] as? String
        localUDID = localUDIDValue
        localTail = CloudBackupDeviceCheck.tail(ofUDID: localUDIDValue)
        switch CloudBackupDeviceCheck.verdict(boundTail: tail, localUDID: localUDIDValue) {
        case .mismatch:
            bindingForeign = true
            if let identity { CloudBackupDeviceCheck.noteMismatch(forBindingIdentity: identity) }
        case .matches:
            bindingForeign = false
            CloudBackupDeviceCheck.clearMismatch()
        case .unknown:
            bindingForeign = identity.map { CloudBackupDeviceCheck.isFlaggedForeign(bindingIdentity: $0) } ?? false
        }
        autoEnabled = CloudBackupAuto.isEnabled
        listError = nil
        loadingVersions = tail != nil
        guard tail != nil else { return }
        defer { if id == refreshID { loadingVersions = false } }
        do {
            let listed = try await CloudBackupService.list()
            guard id == refreshID else { return }
            try CloudBackupService.verifyBinding(identity, currentToken: CloudBackupKeyStore.loadToken()?.token)
            guard listed.allSatisfy({ $0.bindingID == identity }) else { throw CloudBackupError.bindingChanged }
            versions = listed
            keyMissing = !listed.isEmpty && CloudBackupKeyStore.loadKey() == nil
        } catch {
            guard id == refreshID else { return }
            if (error as? CloudBackupError) == .bindingChanged || (error as? CloudBackupError) == .notBound {
                versions = []; pendingRestore = nil; pendingUnbind = nil
                pendingNewVersion = nil; pendingKey = nil
                listError = CloudBackupError.bindingChanged.localizedDescription
            } else if (error as? CloudBackupError) == .unauthorized {
                listError = LilaCopy.localized("绑定已失效。请先解除本机绑定，再获取新的绑定码。", "Binding expired. Unbind this device, then request a new code.")
            } else {
                listError = versions.isEmpty
                    ? LilaCopy.localized("版本读取失败，请检查网络后重试。", "Version check failed. Check the network and retry.")
                    : LilaCopy.localized("版本刷新失败，已保留上次结果。", "Refresh failed. Last known versions are retained.")
            }
        }
    }

    private func run(_ operation: @escaping () async throws -> String) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do {
                message = try await operation()
            } catch {
                message = CloudBackupError.failureReason(for: error)
            }
            await refresh()
            isWorking = false
        }
    }

    private func importBackup(_ file: URL) {
        guard !isWorking else { return }
        let id = UUID()
        transferID = id
        isWorking = true
        message = nil
        fileTask = Task {
            defer { finishTransfer(id) }
            do {
                let envelope = try await CloudBackupFileIO.read(file)
                guard id == transferID, !Task.isCancelled else { return }
                pendingFileRestore = envelope
            } catch {
                if id == transferID && !Task.isCancelled { message = CloudBackupError.failureReason(for: error) }
            }
        }
    }

    private func finishTransfer(_ id: UUID) {
        guard id == transferID else { return }
        transferID = nil
        fileTask = nil
        isWorking = false
    }

    private func exportBackup() {
        guard !isWorking else { return }
        let id = UUID()
        transferID = id
        isWorking = true
        message = nil
        fileTask = Task {
            defer { finishTransfer(id) }
            do {
                let url = try await CloudBackupFileIO.export()
                guard id == transferID, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                if let oldURL = exportBackupURL { try? FileManager.default.removeItem(at: oldURL) }
                exportBackupURL = url
                message = L("Encrypted backup file is ready to share.")
            } catch {
                if id == transferID && !Task.isCancelled { message = CloudBackupError.failureReason(for: error) }
            }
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
            try CloudBackupFileIO.writeVerifiedExport(Data(data.base64EncodedString().utf8), to: url)
            if let oldURL = exportKeyURL { try? FileManager.default.removeItem(at: oldURL) }
            exportKeyURL = url
            message = L("Key file is ready to share. Store it like a password.")
        } catch {
            message = error.localizedDescription
        }
    }
}
