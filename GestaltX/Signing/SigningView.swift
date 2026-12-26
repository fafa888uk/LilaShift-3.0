// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Document picker for signing material.
///
/// On device (57000005) the SwiftUI fileImporter with the
/// imported UTType declarations plus a public.item fallback
/// still left .p12 greyed out in single-selection mode, and a
/// checked .mobileprovision could not be opened with the
/// Open button. The system assigns .p12 its own type, which
/// does not conform to our imported declaration, and mixing
/// the specific types with public.item does not reliably
/// widen the filter. Use UIDocumentPickerViewController in
/// copy mode with public.item only (every file conforms);
/// the pick handler validates extension and content and
/// rejects files of the wrong kind, so a profile still
/// cannot be imported as a certificate (and vice versa).
struct SigningFilePicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let allowsMultipleSelection: Bool
    let complete: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(complete: complete, cancel: { dismiss() })
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = allowsMultipleSelection
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: ([URL]) -> Void
        let cancel: () -> Void
        init(complete: @escaping ([URL]) -> Void, cancel: @escaping () -> Void) {
            self.complete = complete
            self.cancel = cancel
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancel() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls)
            cancel()
        }
    }
}

struct SigningView: View {
    @ObservedObject private var center = SigningCenter.shared
    @ObservedObject private var sources = AppSourceCenter.shared
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var editingID = ""
    @State private var note = ""
    @State private var deletingID = ""
    @State private var importGeneration = UUID()
    @State private var picker: SigningIntake = .identity
    @State private var picking = false
    @State private var archive: Data?
    @State private var certificateInfo: SigningCertificateInfo?
    @State private var identityExpiry: Date?
    @State private var profiles: [Data] = []
    @State private var password = ""
    @State private var teamEnabled = false
    @State private var issuer = ""
    @State private var keyID = ""
    @State private var deviceField = PairingField()
    private var device: String { deviceField.value }
    private var deviceInput: Binding<String> {
        Binding(get: { deviceField.value }, set: { deviceField.edit($0) })
    }
    @State private var teamKey = ""
    @State private var problem = ""
    @State private var confirmingErase = false
    @State private var confirmInstall = false
    @State private var confirmRenew = false
    @State private var appleUsername = ""
    @State private var applePassword = ""
    @State private var anisetteServer = AnisetteClient.defaultServers[0]
    @State private var customServer = ""
    @State private var twoFactorCode = ""
    @State private var confirmingForgetAppleID = false
    @State private var lastProfileAdded = 0
    @State private var confirmRemoveApp: SignedAppRecord?
    @State private var confirmCache: SignedAppRecord?
    @State private var confirmReinstall: SignedAppRecord?
    @State private var checkingSources: Set<String> = []
    @State private var versions: [String: String] = [:]
    @State private var copiedDeviceID = false
    /// Rename-to-bound-identifier confirmation for a manual
    /// import the saved certificate cannot sign as-is.
    /// Explicit opt-in; the confirm dialog names the
    /// original and new identifiers before anything runs.
    @State private var renameEnabled = false
    @State private var renameTargetSelection = ""
    /// Sign-time enhancements for the pending import
    /// (120 Hz, memory, rename, icon, Info.plist edits).
    /// Reset for each newly imported package.
    @State private var enhanceDraft = SigningEnhanceDraft()
    /// Plugin injection selection for the next manual
    /// install (enabled library plugins, ticked by default).
    @State private var selectedPluginIDs: [UUID] = []
    @State private var pluginWeakDowngrade = false
    private var selectedPluginIDStrings: [String] {
        selectedPluginIDs.map(\.uuidString)
    }

    @State private var taskCertificateID: String?
    private var taskCertificate: StoredCertificate? {
        center.overview.certificates.first { $0.id == (taskCertificateID ?? center.overview.selectedID) }
    }
    private var candidatesForTask: [String] {
        guard taskCertificateID != nil, let pending = center.overview.pendingImport else {
            return center.overview.pendingRenameCandidates
        }
        return SigningPolicy.renameCandidates(mainID: pending.bundleID,
            profiles: taskCertificate?.matchFacts ?? [], now: Date())
    }
    private var diagnosisForTask: SigningPolicy.ProfileMatchDiagnosis? {
        guard taskCertificateID != nil, let pending = center.overview.pendingImport else {
            return center.overview.pendingDiagnosis
        }
        let result = SigningPolicy.diagnoseProfile(componentID: pending.bundleID,
            profiles: taskCertificate?.matchFacts ?? [], now: Date())
        return result == .ok ? nil : result
    }
    private var renameTarget: String? {
        let candidates = candidatesForTask
        return candidates.contains(renameTargetSelection)
            ? renameTargetSelection : candidates.first
    }
    private var confirmedRenameTarget: String? {
        renameEnabled ? renameTarget : nil
    }
    /// One-line enhancement summary for the confirm dialog,
    /// so the last tap before signing restates every change.
    private var enhanceSummary: String {
        let draft = enhanceDraft
        guard !draft.isEmpty else {
            return signCopy("未开启签名增强，按原包签名。",
                            "No sign-time enhancements; signing the package as-is.")
        }
        var parts: [String] = []
        if draft.enable120Hz { parts.append("120Hz") }
        if draft.increasedMemory {
            parts.append(signCopy("大内存", "increased memory"))
        }
        let name = draft.displayName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            parts.append(signCopy("改名为「\(name)」", "rename to \(name)"))
        }
        if draft.iconPNG != nil {
            parts.append(signCopy("换图标", "new icon"))
        }
        if !draft.plistEdits.isEmpty {
            parts.append(signCopy("Info.plist 修改 \(draft.plistEdits.count) 项",
                                  "\(draft.plistEdits.count) Info.plist edits"))
        }
        return signCopy("签名增强：", "Enhancements: ")
            + parts.joined(separator: signCopy("、", ", "))
            + signCopy("。改动在签名前写入，失败会明确报错且不安装。",
                       ". Written before signing; any failure is reported and nothing installs.")
    }
    private func renameExplanation(original: String, target: String) -> String {
        String(format: hubText(
            "将把包名从 %@ 改为证书描述文件绑定的 %@，扩展包名同步改为新包名加原后缀。安装后是新包名的应用，与原包名应用互不覆盖、数据不互通；应用组等权限按描述文件实际授予为准。",
            "The bundle ID will change from %@ to %@, the identifier the certificate's profile is bound to; extension identifiers keep their suffix under the new identifier. The installed app uses the new identifier, does not replace the original-identifier app and does not share its data. App Groups and other rights follow what the profile actually grants."),
            original, target)
    }

    private func renameNote(bundleID: String, target: String) -> String {
        if renameEnabled {
            return renameExplanation(original: bundleID, target: target)
        }
        let diagnosis = diagnosisForTask
            ?? .identifierMismatch(available: [target])
        return signingProfileDiagnosisDescription(
            SigningProfileError(componentID: bundleID, diagnosis: diagnosis))
    }

    private func teamSubtitle(_ team: AppleTeam) -> String {
        let kind: String = team.isFree
            ? signCopy("免费个人团队", "Free personal team")
            : signCopy("付费团队", "Paid team")
        let installed: String = team.id == center.overview.installed?.team
            ? signCopy(" · 当前安装团队", " · installed copy's team") : ""
        return team.id + " · " + kind + installed
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pick(_ kind: SigningIntake) {
        problem = ""
        picker = kind
        picking = true
    }

    var body: some View { signingPresentations }

    private var overviewStatus: String {
        let state = center.overview
        if center.overviewStale || center.overviewReadAt == nil {
            return signCopy("签名资料尚未核实", "Signing details not verified")
        }
        guard state.materialSaved else {
            return state.certificates.isEmpty ? signCopy("尚未导入证书", "No certificate imported")
                : signCopy("请选择默认证书", "Select a default certificate")
        }
        guard let expiry = state.certificateExpiry else { return signCopy("证书读取失败", "Certificate unreadable") }
        guard expiry > Date() else { return signCopy("默认证书已到期", "Default certificate expired") }
        return state.hasUsableProfile
            ? signCopy("默认证书到期：", "Default certificate expires: ") + expiry.formatted(date: .abbreviated, time: .omitted)
            : signCopy("需要匹配本机的描述文件", "Device profile required")
    }

    private var signingHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LILASHIFT SIGNING")
                        .font(.caption2.weight(.bold)).tracking(1.3)
                        .foregroundStyle(LilaColors.brand)
                    Text(signCopy("签名中心", "Signing Center"))
                        .font(.title2.weight(.bold))
                    Text(overviewStatus)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "signature")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(LilaColors.brand)
                    .frame(width: 58, height: 58)
                    .background(LilaColors.brand.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 18))
            }
            let metrics = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            metrics {
                signingMetric(signCopy("描述文件", "Profiles"), String(center.overview.profileCount))
                signingMetric(signCopy("已签应用", "Signed apps"), String(center.overview.signedApps.count))
                signingMetric(signCopy("待处理", "Pending"), center.overview.pendingImport == nil ? "0" : "1")
            }
        }
        .padding(16)
        .nativeGlassPanel(cornerRadius: 22)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("signing-hero")
    }

    private func signingMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title3.weight(.bold).monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
    }

    @ViewBuilder private var library: some View {
        Section {
            if center.overview.certificates.isEmpty {
                Label(signCopy("尚未导入证书", "No certificate imported"), systemImage: "lock.open")
            } else if center.overview.selectedID == nil {
                Label(signCopy("请选择默认证书", "Choose a default certificate"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            ForEach(center.overview.certificates) { cert in
                DisclosureGroup {
                    Text(cert.id).font(.caption.monospaced()).textSelection(.enabled)
                    if let error = cert.error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text(signCopy("私钥匹配 · 撤销状态未验证", "Key matched · revocation not verified"))
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(cert.profiles, id: \.uuid) { profile in
                            DisclosureGroup(profile.identifier) {
                                Text(profile.team + " · " + profile.uuid)
                                Text(profile.expiration.formatted())
                                Text(profile.provisionsAllDevices
                                    ? signCopy("全设备分发", "All devices")
                                    : signCopy("限指定设备", "Restricted devices"))
                                Text(profile.grantedKeys.joined(separator: "\n"))
                                    .font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                        if cert.id != center.overview.selectedID {
                            Button(signCopy("设为默认", "Make default")) {
                                Task { await center.editCertificate(cert.id, action: .select) }
                            }
                        }
                        Button(signCopy("修改备注", "Edit note")) {
                            note = cert.note ?? ""
                            editingID = cert.id
                        }
                    }
                    Button(signCopy("删除此证书", "Delete certificate"), role: .destructive) { deletingID = cert.id }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(cert.label, systemImage: cert.id == center.overview.selectedID
                              ? "checkmark.seal.fill" : "seal")
                        if let expiry = cert.expiry {
                            Text(signingRemainingText(expiry: expiry) + " · " + expiry.formatted())
                                .font(.caption).foregroundStyle(expiry <= Date() ? Color.red : Color.secondary)
                        }
                    }
                }
            }
        } header: { Text(signCopy("证书库", "Certificates")) }
    }

    @ViewBuilder private var activity: some View {
        Section {
            Toggle(signCopy("应用源自动更新", "Source auto-update"), isOn: Binding(
                get: { sources.autoUpdateActive(renewalEnabled: center.automatic) },
                set: { enabled in Task { await sources.setAutoUpdateEnabled(enabled) } }))
                .disabled(sources.changingAutoUpdate)
            if !center.history.isEmpty {
                DisclosureGroup(signCopy("本次运行记录", "Session history")) {
                    ForEach(Array(center.history.enumerated()), id: \.offset) { entry in
                        Text(entry.element).font(.footnote).textSelection(.enabled)
                    }
                }
            }
        } header: { Text(signCopy("任务与设置", "Tasks and settings")) }
    }

    @ViewBuilder private var otherAppsSection: some View {
        Section {
            Button { pick(.app) } label: {
                Label(signCopy("导入 IPA", "Import IPA"), systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("signing-ipa")
            if let app = center.overview.extraApp {
                Text(app).font(.footnote.monospaced()).textSelection(.enabled)
                Picker(signCopy("本次签名证书", "Certificate for this task"), selection: $taskCertificateID) {
                    Text(signCopy("使用默认", "Use default")).tag(nil as String?)
                    ForEach(center.overview.certificates.filter { $0.error == nil }) { cert in
                        Text(cert.label).tag(Optional(cert.id))
                    }
                }
                .onChange(of: taskCertificateID) { _, _ in
                    renameTargetSelection = ""
                    renameEnabled = false
                }
                if let target = renameTarget,
                   let pending = center.overview.pendingImport {
                    Toggle(hubText("改包名重签（证书绑定包名与 IPA 不一致时）",
                                   "Rename bundle ID when signing (profile bound to a different identifier)"),
                           isOn: $renameEnabled)
                        .accessibilityIdentifier("signing-rename-toggle")
                    if candidatesForTask.count > 1 {
                        Picker(hubText("改成包名", "Rename to"),
                               selection: Binding(
                                   get: { target },
                                   set: { renameTargetSelection = $0 })) {
                            ForEach(candidatesForTask,
                                    id: \.self) { candidate in
                                Text(verbatim: candidate).tag(candidate)
                            }
                        }
                        .accessibilityIdentifier("signing-rename-target")
                    }
                    Text(renameNote(bundleID: pending.bundleID, target: target))
                        .font(.footnote)
                        .foregroundStyle(renameEnabled ? Color.secondary : Color.orange)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("signing-rename-note")
                } else if let diagnosis = diagnosisForTask,
                   let pending = center.overview.pendingImport {
                    Text(signingProfileDiagnosisDescription(
                        SigningProfileError(componentID: pending.bundleID,
                                            diagnosis: diagnosis)))
                        .font(.footnote).foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("signing-install-warning")
                }
                SigningEnhanceSection(draft: $enhanceDraft)
                PluginSelectionSection(selectedIDs: $selectedPluginIDs,
                                       weakDowngrade: $pluginWeakDowngrade)
                Button(signCopy("签名并安装", "Sign and install")) { confirmInstall = true }
                    .disabled((taskCertificate?.expiry ?? .distantPast) <= Date()
                        || center.overviewStale || center.busy)
                    .accessibilityIdentifier("signing-install")
            }
            // Install progress and its outcome live beside
            // the button that started it. The status
            // section at the top of the form is off-screen
            // down here, which made a fast failure (for
            // example a bundle-ID mismatch) look like the
            // confirm tap had done nothing.
            if center.busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(center.message.isEmpty
                         ? signCopy("正在处理…", "Working…") : center.message)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("signing-install-progress")
            } else if !center.message.isEmpty {
                Text(center.message)
                    .font(.footnote)
                    .foregroundStyle(center.messageFailed ? Color.red : Color.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("signing-install-status")
            }
            if !problem.isEmpty {
                Text(problem).font(.footnote).foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            ForEach(center.overview.signedApps) { app in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        if let data = app.thumbnail, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit().frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading) {
                            if let name = app.displayName { Text(name).font(.headline) }
                            Text(app.bundleID).font(.footnote.monospaced())
                        }
                    }
                    if let status = versions[app.bundleID] {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                    DisclosureGroup(signCopy("签名详情", "Signing details")) {
                        Text(app.signedAt.formatted())
                        Text(app.teamID ?? "—")
                        Text(app.certificateID ?? signCopy("旧记录未绑定证书，请重新导入安装", "Legacy record: reimport to bind a certificate"))
                        Text(app.profileIDs?.joined(separator: "\n") ?? "—")
                        if let link = sources.links[app.bundleID] {
                            Text(link.appName + " · " + (link.sourceURL.host ?? "—"))
                            Toggle(signCopy("自动更新", "Auto-update"), isOn: Binding(
                                get: { link.autoUpdate },
                                set: { sources.setLinkAutoUpdate(link, enabled: $0) }))
                            if let issue = link.lastError { Text(issue).foregroundStyle(.orange) }
                        }
                        if app.signedOutput == true, !center.overview.cacheMissingIDs.contains(app.bundleID) {
                            ShareLink(item: SigningCacheStore(root: SigningStorage.folder).cacheURL(app.bundleID)) {
                                Label(signCopy("导出已签 IPA", "Export signed IPA"), systemImage: "square.and.arrow.up")
                            }
                        }
                    }.font(.footnote)
                    if let renamedFrom = app.renamedFrom {
                        Text(String(format: hubText(
                            "原包名 %@（已改包名安装）",
                            "Original bundle ID %@ (installed renamed)"),
                            renamedFrom))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(signCopy("版本 \(app.version) (\(app.build)) · 其他应用签名到期 ",
                                  "Version \(app.version) (\(app.build)) · other-app signing expires ")
                         + app.expiry.formatted(date: .abbreviated, time: .shortened)
                         + "（" + signingRemainingText(expiry: app.expiry) + "）")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let suspension = app.suspension {
                        Text(signingSuspensionDescription(suspension))
                            .font(.footnote).foregroundStyle(.orange)
                    } else if center.overview.cacheMissingIDs.contains(app.bundleID) {
                        Text(signingSuspensionDescription(.cacheMissing))
                            .font(.footnote).foregroundStyle(.orange)
                    } else if app.autoRenewEnabled == false {
                        Text(signCopy("自动续签已停止（记录与缓存保留，可手动续签）。",
                                      "Auto-renewal stopped (record and cache kept; manual renewal still works)."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(signCopy("立即续签", "Renew now")) {
                            Task { await center.renewSignedApp(app) }
                        }
                        .disabled(!center.overview.certificates.contains {
                            $0.id == app.certificateID && ($0.expiry ?? .distantPast) > Date()
                        })
                        .accessibilityIdentifier("signing-renew-app")
                        Menu(signCopy("管理", "Manage")) {
                            if sources.links[app.bundleID] != nil {
                                Button(signCopy("检查更新", "Check for updates")) {
                                    checkingSources.insert(app.bundleID)
                                    Task {
                                        let result = await sources.checkVersion(app)
                                        checkingSources.remove(app.bundleID)
                                        if center.overview.signedApps.contains(app) { versions[app.bundleID] = result }
                                    }
                                }.disabled(checkingSources.contains(app.bundleID))
                            }
                            Button(signCopy("从缓存重新安装", "Reinstall cached app")) {
                                confirmReinstall = app
                            }.disabled(app.certificateID == nil || center.overview.cacheMissingIDs.contains(app.bundleID))
                            if app.suspension != nil {
                                Button(signCopy("恢复续签", "Resume renewal")) {
                                    Task { await center.resumeSignedApp(app) }
                                }
                            }
                            if app.autoRenewEnabled == false {
                                Button(signCopy("恢复自动续签", "Resume auto-renewal")) {
                                    Task { await center.setAutoRenew(app, enabled: true) }
                                }
                            } else {
                                Button(signCopy("停止自动续签", "Stop auto-renewal")) {
                                    Task { await center.setAutoRenew(app, enabled: false) }
                                }
                            }
                            Button(signCopy("清理续签缓存", "Clear renewal cache")) {
                                confirmCache = app
                            }
                            Button(signCopy("移除续签记录", "Remove renewal record"),
                                   role: .destructive) {
                                confirmRemoveApp = app
                            }
                        }
                        .accessibilityIdentifier("signing-manage-app")
                    }
                }
            }
        } header: {
            Text(signCopy("其他应用", "Other apps"))
        } footer: {
            Text(signCopy("仅导入有权签名的未加密应用。主程序和每个扩展都要有标识符匹配的描述文件；证书绑定包名与 IPA 不一致时可开启改包名重签，把主程序与扩展包名改成证书绑定包名加原后缀。安装成功后 IPA 保存在本机并记录有效期，开启自动续签后到期前自动重签安装并通知结果；续签必须延长有效期，否则明确失败。安装后请打开应用验证。",
                          "Import only unencrypted apps you are authorized to sign. Each app and extension needs a matching profile; when the certificate is bound to a different identifier, Rename bundle ID when signing rewrites the app and extension identifiers to the bound identifier plus their original suffix. After a verified install the IPA is kept on this device with its expiry; with auto-renewal on it is re-signed before expiry and the result notified. Renewal must extend validity or it fails clearly. Open the installed app to verify."))
        }
    }

    private var signingContent: some View {
        // Presentations attach to this Group, not to the
        // Form: the Form is disabled while busy, and a
        // confirmation dialog presented from a disabled
        // view inherits that state, so its confirm button
        // silently ignored taps whenever busy flipped on
        // (for example a background check) with the dialog
        // open.
        Group {
        Form {
            signingHero
            otherAppsSection
            library
            material
            activity
            renewalCentre
            if center.busy || !center.message.isEmpty || !center.deliveryWarning.isEmpty || !problem.isEmpty {
                Section {
                    if center.busy { ProgressView() }
                    if !center.message.isEmpty {
                        Label(center.message,
                              systemImage: center.messageFailed
                                  ? "exclamationmark.circle" : "checkmark.circle")
                            .foregroundStyle(center.messageFailed ? Color.red : Color.primary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("signing-message")
                    }
                    if !center.deliveryWarning.isEmpty {
                        Label(center.deliveryWarning, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red).textSelection(.enabled)
                    }
                    if !problem.isEmpty {
                        Label(problem, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red).textSelection(.enabled)
                    }
                }
            }
            appleIDSection
            if center.overview.certificateExpiry != nil || center.overview.profileCount > 0 || center.overview.hasTeam || center.overview.appleIDUsername != nil {
                Button(signCopy("清除本机签名资料", "Remove signing material"), role: .destructive) { confirmingErase = true }
            }
        }
        .disabled(center.busy)
        }
        .safeAreaInset(edge: .bottom) {
            if center.canCancel {
                VStack {
                    if let progress = center.stageProgress {
                        ProgressView(value: min(1, max(0, progress))) {
                            Text(center.message).font(.caption)
                        }
                    }
                    if center.signedVerified {
                        Text(signCopy("签名已回读，等待安装确认", "Signed output checked · awaiting install verification"))
                            .font(.caption)
                    }
                    Button(signCopy("取消签名任务", "Cancel signing")) { center.cancelSigning() }
                        .buttonStyle(.bordered)
                }.padding(8).nativeGlassPanel()
            }
        }
        .scrollContentBackground(.hidden)
        .lilaPageBackground()
        .tint(LilaColors.brand)
        .navigationTitle(signCopy("应用签名", "App Signing"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview(); refillDeviceIfNeeded() }
        .onChange(of: center.overview.pendingImport) { _, _ in
            taskCertificateID = nil
            // Each newly imported package starts from the
            // default: no rename until explicitly enabled.
            renameEnabled = false
            renameTargetSelection = ""
            enhanceDraft = SigningEnhanceDraft()
        }
        .onAppear { refillDeviceIfNeeded(); claimRoutedImports() }
        .onReceive(NotificationCenter.default.publisher(for: SharedRoutedInbox.notification)) { _ in
            claimRoutedImports()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refillDeviceIfNeeded()
        }
    }

    private var signingPresentations: some View {
        signingContent
        .alert(signCopy("证书备注", "Certificate note"), isPresented: Binding(
            get: { !editingID.isEmpty }, set: { if !$0 { editingID = "" } })) {
            TextField(signCopy("备注", "Note"), text: $note)
            Button(signCopy("保存", "Save")) {
                let id = editingID
                Task { await center.editCertificate(id, action: .rename(note)) }
            }
            Button(signCopy("取消", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(signCopy("删除证书及其描述文件？绑定的应用会保留，但续签需要重新导入原证书。",
                                     "Delete certificate and profiles? Apps remain; renewal requires reimport."),
                            isPresented: Binding(get: { !deletingID.isEmpty },
                                                 set: { if !$0 { deletingID = "" } }), titleVisibility: .visible) {
            Button(signCopy("删除", "Delete"), role: .destructive) {
                let id = deletingID
                Task { await center.editCertificate(id, action: .remove) }
            }
        }
        .confirmationDialog(signCopy("使用原证书重新签名并安装？这会覆盖同版本应用。", "Sign again with the original certificate and reinstall over the same version?"),
            isPresented: Binding(get: { confirmReinstall != nil }, set: { if !$0 { confirmReinstall = nil } }),
            titleVisibility: .visible, presenting: confirmReinstall) { app in
            Button(app.bundleID, role: .destructive) { Task { await center.reinstall(app) } }
        }
        .confirmationDialog(signCopy("清理缓存将暂停此应用的续签，不会卸载应用。", "Clearing the cache pauses renewal without uninstalling the app."),
            isPresented: Binding(get: { confirmCache != nil }, set: { if !$0 { confirmCache = nil } }),
            titleVisibility: .visible, presenting: confirmCache) { app in
            Button(signCopy("清理缓存", "Clear cache"), role: .destructive) {
                Task { await center.clearSignedAppCache(app) }
            }
        }
        .sheet(isPresented: $picking) {
            SigningFilePicker(allowsMultipleSelection: picker == .profiles || picker == .identity) { urls in
                handlePick(kind: picker, urls: urls)
            }
            .ignoresSafeArea()
        }
        .confirmationDialog(signCopy("清除证书、密钥、描述文件、导入包和 Apple ID 登录资料并关闭自动续签？", "Delete local material, Apple ID sign-in and disable renewal?"),
                            isPresented: $confirmingErase, titleVisibility: .visible) {
            Button(signCopy("清除", "Remove"), role: .destructive) { reset(); Task { await center.forget() } }
        }
        .sheet(isPresented: Binding(
            get: { center.twoFactorPrompt != nil },
            set: { presented in if !presented { center.cancelTwoFactor() } })) {
            NavigationStack {
                Form {
                    Section {
                        Text(center.twoFactorPrompt ?? "").foregroundStyle(.secondary)
                        TextField(signCopy("6 位验证码", "6-digit code"), text: $twoFactorCode)
                            .keyboardType(.numberPad).textContentType(.oneTimeCode)
                            .accessibilityIdentifier("signing-two-factor-code")
                        Button(signCopy("提交验证码", "Submit code")) {
                            center.submitTwoFactor(trimmed(twoFactorCode))
                            twoFactorCode = ""
                        }
                        .disabled(trimmed(twoFactorCode).count != 6)
                    }
                }
                .navigationTitle(signCopy("双重验证", "Two-factor verification"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(signCopy("取消", "Cancel")) {
                            center.cancelTwoFactor()
                            twoFactorCode = ""
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: Binding(
            get: { center.teamChoices != nil },
            set: { presented in if !presented { center.cancelTeamChoice() } })) {
            NavigationStack {
                Form {
                    Section {
                        Text(signCopy("这个 Apple ID 有多个团队。续签当前安装包应选择当前安装的团队；免费团队没有 packet-tunnel 权限，只能续签 Free 包。",
                                      "This Apple ID has several teams. To renew this install, pick its current team; a free team has no packet-tunnel grant and can only renew the Free package."))
                            .foregroundStyle(.secondary)
                        ForEach(center.teamChoices ?? []) { team in
                            Button {
                                center.submitTeamChoice(team.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(team.name)
                                    Text(teamSubtitle(team))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("signing-team-choice")
                        }
                    }
                }
                .navigationTitle(signCopy("选择团队", "Choose a team"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(signCopy("取消", "Cancel")) { center.cancelTeamChoice() }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            confirmRemoveApp.map {
                signCopy("移除 \($0.bundleID) 的续签记录与缓存？设备上的应用不会被删除，之后不再自动续签它。",
                         "Remove the renewal record and cache for \($0.bundleID)? The installed app stays; it will no longer auto-renew.")
            } ?? "",
            isPresented: Binding(get: { confirmRemoveApp != nil },
                                 set: { if !$0 { confirmRemoveApp = nil } }),
            titleVisibility: .visible) {
            Button(signCopy("移除记录与缓存", "Remove record and cache"), role: .destructive) {
                if let app = confirmRemoveApp {
                    confirmRemoveApp = nil
                    Task { await center.removeSignedApp(app, clearCache: true) }
                }
            }
            Button(signCopy("只移除记录", "Remove record only")) {
                if let app = confirmRemoveApp {
                    confirmRemoveApp = nil
                    Task { await center.removeSignedApp(app, clearCache: false) }
                }
            }
        }
        .confirmationDialog(center.overview.extraApp ?? "", isPresented: $confirmInstall, titleVisibility: .visible) {
            if let target = confirmedRenameTarget,
               let pending = center.overview.pendingImport {
                Button(String(format: hubText("改包名为 %@ 并安装",
                                              "Rename to %@ and install"),
                              target)) {
                    Task {
                        await center.installPending(
                            pending, certificateID: taskCertificate?.id, renameTarget: target,
                            enhancements: enhanceDraft.enhancements,
                            pluginIDs: selectedPluginIDStrings,
                            pluginWeakDowngrade: pluginWeakDowngrade)
                    }
                }
                .accessibilityIdentifier("signing-install-renamed")
            } else {
                Button(signCopy("确认安装或覆盖", "Install or replace")) {
                    Task {
                        // Bind the confirmed identity, like the
                        // rename path; install() re-reading the
                        // pending import could sign a different
                        // package than the one just confirmed.
                        if let pending = center.overview.pendingImport {
                            await center.installPending(
                                pending, certificateID: taskCertificate?.id,
                                enhancements: enhanceDraft.enhancements,
                                pluginIDs: selectedPluginIDStrings,
                                pluginWeakDowngrade: pluginWeakDowngrade)
                        } else {
                            await center.install(renewSelf: false)
                        }
                    }
                }
            }
            Button(signCopy("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(enhanceSummary)
            if let target = confirmedRenameTarget,
               let pending = center.overview.pendingImport {
                Text(renameExplanation(original: pending.bundleID,
                                       target: target))
            } else if let diagnosis = diagnosisForTask,
               let pending = center.overview.pendingImport {
                Text(signingProfileDiagnosisDescription(
                    SigningProfileError(componentID: pending.bundleID,
                                        diagnosis: diagnosis)))
            } else {
                Text(signCopy("将用当前保存的证书与描述文件签名，并通过本机安装通道安装或覆盖。进度与结果会显示在「签名并安装」按钮下方。",
                              "Signs with the saved certificate and profiles and installs or replaces through the local install channel. Progress and the result appear under the Sign and install button."))
            }
        }
        .confirmationDialog(signCopy("用当前签名资料覆盖安装本机紫序？", "Reinstall this copy of LilaShift?"),
                            isPresented: $confirmRenew, titleVisibility: .visible) {
            Button(signCopy("续签并安装", "Renew and install")) { Task { await center.install(renewSelf: true) } }
        }
    }



    // MARK: - Renewal centre

    private var signingMethodText: String {
        let overview = center.overview
        if overview.appleIDUsername != nil {
            return overview.appleIDTeamIsFree == true
                ? signCopy("Apple ID 免费个人团队", "Apple ID free personal team")
                : signCopy("Apple ID 付费团队", "Apple ID paid team")
        }
        if overview.hasTeam {
            return signCopy("导入证书 + 开发者团队 API", "Imported certificate + developer team API")
        }
        if overview.certificateExpiry != nil {
            return signCopy("导入证书（.p12/.pfx）", "Imported certificate (.p12/.pfx)")
        }
        return signCopy("尚未配置", "Not configured")
    }

    private var variantText: String {
        switch center.overview.variant {
        case .free: return signCopy("Free 包（主程序 + 分享扩展，无隧道）",
                                    "Free package (app + share extension, no tunnel)")
        case .full: return signCopy("Full 包（主程序 + 分享扩展 + 隧道扩展）",
                                    "Full package (app + share + tunnel extensions)")
        case nil: return signCopy("未识别（请重新打开本页检查）", "Not recognised (reopen to check)")
        }
    }

    @ViewBuilder private var renewalCentre: some View {
        Section {
            Text(signCopy("轻松签名，自动续签，到期提前提醒",
                          "Easy signing, auto-renewal, expiry reminders"))
                .font(.subheadline).foregroundStyle(.secondary)
            LabeledContent(signCopy("安装包", "Package"), value: variantText)
            LabeledContent(signCopy("签名方式", "Signing method"), value: signingMethodText)
            if let team = center.overview.appleIDTeam ?? center.overview.installed?.team {
                LabeledContent(signCopy("团队", "Team"), value: team)
            }
            // Four different expiries, four rows, each from
            // its own source. A missing one says so; the
            // imported certificate or a profile never stands
            // in for the current package, or vice versa.
            if center.overviewStale {
                Label(signCopy("签名概览读取失败，下方为上次读取结果，仅供查看；读取成功前不会用它续签、改提醒或调度。",
                               "Reading the signing overview failed; below is the last reading for display only. It will not drive renewal, reminders or scheduling until a fresh read succeeds."),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("signing-overview-stale")
            }
            if let installed = center.overview.installed {
                LabeledContent(signCopy("当前紫序包版本", "This package version"),
                               value: "\(installed.version) (\(installed.build))")
                LabeledContent(signCopy("当前紫序包到期", "This package expires"),
                               value: installed.expiry.formatted(date: .abbreviated, time: .shortened)
                                   + "（" + signingRemainingText(expiry: installed.expiry) + "）")
            } else {
                LabeledContent(signCopy("当前紫序包到期", "This package expires"),
                               value: signCopy("未读取到（不以导入证书或描述文件到期代替）",
                                               "Could not be read (not replaced by certificate or profile expiry)"))
                if let error = center.overview.installedError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let expiry = center.overview.certificateExpiry {
                LabeledContent(signCopy("导入证书到期", "Imported certificate expires"),
                               value: expiry.formatted(date: .abbreviated, time: .omitted)
                                   + "（" + signingRemainingText(expiry: expiry) + "）")
            } else {
                LabeledContent(signCopy("导入证书到期", "Imported certificate expires"),
                               value: center.overview.certificateUnreadable
                                   ? signCopy("已保存但无法解析，请重新导入", "Saved but cannot be parsed; re-import")
                                   : signCopy("尚未导入", "Not imported yet"))
            }
            if center.overview.profileCount == 0 {
                LabeledContent(signCopy("描述文件到期", "Profile expiry"),
                               value: signCopy("尚未保存描述文件", "No profiles saved"))
            } else if let earliest = center.overview.earliestProfileExpiry {
                LabeledContent(signCopy("描述文件最早到期", "Earliest profile expiry"),
                               value: earliest.formatted(date: .abbreviated, time: .shortened)
                                   + "（" + signingRemainingText(expiry: earliest) + "）"
                                   + (center.overview.profileUnreadableCount > 0
                                       ? signCopy("；另有 \(center.overview.profileUnreadableCount) 个无法解析",
                                                  "; \(center.overview.profileUnreadableCount) more cannot be parsed")
                                       : ""))
            } else {
                LabeledContent(signCopy("描述文件到期", "Profile expiry"),
                               value: signCopy("已保存 \(center.overview.profileCount) 个但均无法解析",
                                               "\(center.overview.profileCount) saved but none can be parsed"))
            }
            if let next = center.overview.signedApps.min(by: { $0.expiry < $1.expiry }) {
                LabeledContent(signCopy("其他应用最近到期", "Next other-app expiry"),
                               value: next.bundleID + " · "
                                   + next.expiry.formatted(date: .abbreviated, time: .shortened)
                                   + "（" + signingRemainingText(expiry: next.expiry) + "）")
            } else {
                LabeledContent(signCopy("其他应用最近到期", "Next other-app expiry"),
                               value: center.overview.registryUnreadable
                                   ? signCopy("续签记录无法读取", "Renewal records could not be read")
                                   : signCopy("暂无其他应用续签记录", "No other-app renewal records"))
            }
            if let at = center.overview.lastRenewalAt {
                LabeledContent(signCopy("上次续签", "Last renewal"),
                               value: at.formatted(date: .abbreviated, time: .shortened)
                                   + " · " + (center.overview.lastRenewalSucceeded == true
                                       ? signCopy("成功（已回读确认）", "Succeeded (verified)")
                                       : signCopy("失败", "Failed")))
            } else {
                LabeledContent(signCopy("上次续签", "Last renewal"),
                               value: signCopy("暂无记录", "No record yet"))
            }
            LabeledContent(signCopy("最近续签检查", "Last renewal check"),
                           value: center.checkOutcome.title
                               + (center.checkAt.map {
                                   " · " + $0.formatted(date: .abbreviated, time: .shortened)
                                 } ?? ""))
                .foregroundStyle(center.checkOutcome.isFailure ? Color.red : Color.primary)
                .accessibilityIdentifier("signing-check-outcome")
            if !center.checkDetail.isEmpty {
                Text(center.checkDetail).font(.footnote)
                    .foregroundStyle(center.checkOutcome.isFailure ? Color.red : Color.secondary)
                    .textSelection(.enabled)
            }
            LabeledContent(signCopy("自动续签", "Auto-renewal"),
                           value: center.automatic
                               ? signCopy("已允许后台调度（到期前 2 天起尝试，系统决定实际运行时间）",
                                          "Background scheduling allowed (attempts from 2 days before expiry; iOS decides when it runs)")
                               : signCopy("已关闭", "Off"))
            if let at = center.lastBackgroundAt {
                LabeledContent(signCopy("上次后台检查", "Last background check"),
                               value: at.formatted(date: .abbreviated, time: .shortened)
                                   + " · " + (center.lastBackgroundOutcome?.title
                                       ?? (center.lastBackgroundSucceeded == true
                                           ? signCopy("已完成", "Completed")
                                           : signCopy("未成功", "Did not succeed")))
                                   + (center.lastBackgroundError.isEmpty
                                       ? "" : " · " + center.lastBackgroundError))
                    .foregroundStyle(center.lastBackgroundSucceeded == false
                                     ? Color.red : Color.primary)
            }
            if center.automatic {
                LabeledContent(signCopy("下次后台唤醒", "Next background wake-up"),
                               value: center.nextBackgroundWake.map {
                                   signCopy("不早于 ", "Not before ")
                                       + $0.formatted(date: .abbreviated, time: .shortened)
                                       + signCopy("（系统决定实际时间）", " (iOS decides the actual time)")
                               } ?? signCopy("暂无已提交的后台任务（无到期对象或调度失败，见上方结果）",
                                             "No background task submitted (nothing due, or scheduling failed; see the result above)"))
            }
            LabeledContent(signCopy("安装通道", "Install channel"),
                           value: center.overview.installChannelPaired
                               ? signCopy("已配对", "Paired")
                                   + (center.overview.installChannelPeerName.map { " · \($0)" } ?? "")
                               : signCopy("未配对（续签安装前需先配对并连接回环）",
                                          "Not paired (pair and connect the loopback before renewal)"))
            Toggle(signCopy("到期提醒与续签通知", "Expiry and renewal alerts"), isOn: Binding(
                get: { center.alerts }, set: { value in Task { await center.setAlerts(value) } }))
            Toggle(signCopy("到期前自动续签", "Renew automatically"), isOn: Binding(
                get: { center.automatic }, set: { value in Task { await center.setAutomatic(value) } }))
            if !center.autoRenewalBlockers.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(center.automatic
                         ? signCopy("自动续签条件已不满足：", "Auto-renewal conditions no longer met:")
                         : signCopy("开启自动续签前还缺：", "Before auto-renewal can turn on:"))
                        .font(.footnote.bold()).foregroundStyle(.orange)
                    ForEach(center.autoRenewalBlockers, id: \.self) { blocker in
                        Text("· " + blocker).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("signing-auto-blockers")
            }
            if !center.autoRenewalWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(center.autoRenewalWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            Picker(signCopy("首次提醒提前", "First reminder"), selection: Binding(
                get: { center.reminderLeadDays },
                set: { value in Task { await center.setReminderLeadDays(value) } })) {
                ForEach([3, 5, 7], id: \.self) { days in
                    Text(signCopy("\(days) 天", "\(days) days")).tag(days)
                }
            }
            .accessibilityIdentifier("signing-reminder-lead")
            Button { confirmRenew = true } label: {
                Label(signCopy("立即续签紫序", "Renew LilaShift now"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(center.overview.certificateExpiry == nil || center.overview.installed == nil)
            .accessibilityIdentifier("signing-renew")
            Button {
                Task { await center.checkEnvironment() }
            } label: {
                Label(signCopy("检查环境", "Check environment"), systemImage: "stethoscope")
            }
            .accessibilityIdentifier("signing-check-environment")
            NavigationLink {
                SigningCapabilityView()
            } label: {
                Label(signCopy("签名体检与证书能力", "Signing health and capabilities"),
                      systemImage: "checkmark.shield")
            }
            .accessibilityIdentifier("signing-capability")
        } header: {
            Text(signCopy("续签中心", "Renewal centre"))
        } footer: {
            Text(signCopy("提醒策略：到期前 \(center.reminderLeadDays) 天首次提醒，前 2 天起在系统允许的后台时段或返回前台时尝试自动续签，提前 3 天、24 小时及 6 小时提醒。续签只有在重新打开后回读到有效期延长才算成功；提交安装不算。管理证书与 Apple ID 在下方分区。",
                          "Reminders: first alert \(center.reminderLeadDays) days before expiry, auto-renewal attempts from 2 days out when iOS grants background time or you reopen the app, alerts at 3 days, 24 hours and 6 hours. Renewal counts as successful only when reopening reads back an extended expiry; submitting the install does not. Manage certificates and Apple ID below."))
        }
    }

    /// Files shared or opened into LilaShift (IPA, certificate,
    /// profile, team key) wait in the routed inbox; claim them into
    /// the same handlers the file picker uses. Profiles are claimed
    /// as one batch, matching the multi-select picker.
    private func claimRoutedImports() {
        var profiles: [URL] = []
        var singles: [(SigningIntake, URL)] = []
        for _ in 0..<24 {
            let pending = SharedRoutedInbox.pending(
                kinds: [.ipa, .certificate, .profile, .teamKey])
            guard let first = pending.first else { break }
            do {
                guard let claimed = try SharedRoutedInbox.claimOldest(kind: first.kind) else { break }
                switch first.kind {
                case .ipa: singles.append((.app, claimed.file))
                case .certificate: singles.append((.identity, claimed.file))
                case .teamKey: singles.append((.team, claimed.file))
                case .profile: profiles.append(claimed.file)
                default: break
                }
            } catch {
                problem = signingDescription(error)
                break
            }
        }
        if !profiles.isEmpty { handlePick(kind: .profiles, urls: profiles) }
        for (kind, url) in singles { handlePick(kind: kind, urls: [url]) }
    }

    /// Per-item outcome of a batch (ZIP or multi-select)
    /// import: accepted items stay accepted, and every skipped
    /// file is named with its specific reason instead of a
    /// generic failure.
    private func batchReport(_ batch: SigningIdentityBatch) -> String {
        var lines: [String] = []
        if batch.identity == nil && batch.certificates.isEmpty {
            lines.append(signingDescription(SigningFailure.invalidIdentity))
        }
        if !batch.certificates.isEmpty {
            lines.append(signCopy("包含 .cer 证书，仅用于查看与匹配，没有私钥，不能签名，也不会被保存为签名资料。",
                                  "The batch contains a .cer certificate for viewing and matching only: no private key, cannot sign, never saved as signing material."))
        }
        for item in batch.rejectedItems {
            guard case .rejected(let reason) = item.outcome else { continue }
            let text: String
            switch reason {
            case .unsafePath: text = signCopy("路径不安全", "unsafe path")
            case .duplicate: text = signCopy("重复文件", "duplicate entry")
            case .duplicateIdentity: text = signCopy("已有一份证书包，多余的证书包未导入", "a certificate archive is already in the batch")
            case .unsupportedType: text = signCopy("文件类型不支持", "unsupported file type")
            case .oversize: text = signCopy("文件过大", "file too large")
            case .unreadable: text = signCopy("文件为空或无法读取", "empty or unreadable file")
            case .corrupt: text = signCopy("文件损坏（校验不一致）", "corrupt file (checksum mismatch)")
            case .tooManyProfiles: text = signCopy("描述文件数量超限", "too many profiles")
            }
            lines.append(signCopy("已跳过 \(item.name)：\(text)。", "Skipped \(item.name): \(text)."))
        }
        return lines.joined(separator: "\n")
    }

    private func handlePick(kind: SigningIntake, urls: [URL]) {
        do {
            guard let first = urls.first else {
                problem = signCopy("没有收到文件，请重新选择。", "No file was received. Choose again.")
                return
            }
            if kind == .identity, urls.count > 1 || first.pathExtension.lowercased() == "zip" {
                let generation = UUID()
                importGeneration = generation
                Task {
                    do {
                        let batch = try await Task.detached(priority: .userInitiated) {
                            try SigningArchive.identityBatchDetailed(urls)
                        }.value
                        guard importGeneration == generation else { return }
                        archive = batch.identity
                        profiles = batch.profiles
                        lastProfileAdded = profiles.count
                        password = ""
                        identityExpiry = nil
                        // A `.cer` riding along in the batch is
                        // shown for viewing and matching only;
                        // it is never stored as signing material.
                        certificateInfo = batch.certificates.lazy
                            .compactMap { try? SigningCertificateInfo(data: $0) }.first
                        problem = batchReport(batch)
                        if batch.identity != nil { validateIdentity() }
                    } catch {
                        if generation == importGeneration { problem = signingDescription(error) }
                    }
                }
                return
            }
            guard urls.allSatisfy({ kind.accepts($0) }) else {
                problem = signCopy("文件类型不符，请按当前导入项重新选择。", "Choose a file matching this import type.")
                return
            }
            switch kind {
            case .identity:
                importGeneration = UUID()
                let data = try SigningArchive.read(first)
                if SigningIntake.isViewOnlyCertificate(first) {
                    // Bare .cer: display only. It has no
                    // private key and must never be saved as
                    // signing material.
                    certificateInfo = try SigningCertificateInfo(data: data)
                    archive = nil
                    identityExpiry = nil
                    problem = signCopy("已读取 .cer 证书（仅查看）：它没有私钥，不能用于签名。请导入 .p12/.pfx 证书包。",
                                       "Read the .cer certificate (view only): it has no private key and cannot sign. Import a .p12/.pfx archive instead.")
                    return
                }
                certificateInfo = nil
                // A choice is only pending input. Full parsing, expiry and
                // profile checks must succeed before any storage change.
                archive = data
                identityExpiry = nil
                // Validate immediately, including empty-password
                // archives; a failure with no password yet only
                // means "enter the password", not a bad file.
                validateIdentity()
            case .profiles:
                guard urls.count <= 24 else { throw SigningLocalError.importLimit }
                // One consistent partial-success rule for the
                // whole picker: a single bad file (empty,
                // oversize, unparseable, expired, or not
                // covering this device) is counted and skipped
                // without discarding the rest of the batch.
                // A batch spanning two teams is the one
                // batch-level rejection, because there is no
                // way to know which team was intended; the
                // previous selection stays untouched. The
                // save path re-checks team and device and
                // saves nothing on failure.
                var accepted: [Data] = []

                var acceptedProfiles: [SigningProfile] = []
                var acceptedScopes: [SigningPolicy.ProfileScope] = []
                var rejected = 0
                var expired = 0
                var wrongDevice = 0
                let udid = trimmed(device)
                let knownUDID = DeveloperTeam.isValidDeviceUDID(udid) ? udid : nil
                for url in urls {
                    guard let data = try? SigningArchive.read(url),
                          let profile = try? SigningProfile(data: data) else {
                        rejected += 1
                        continue
                    }
                    if profile.expiration <= Date() {
                        expired += 1
                        continue
                    }
                    if let knownUDID,
                       !SigningPolicy.coversDevice(profile.scope, deviceUDID: knownUDID) {
                        wrongDevice += 1
                        continue
                    }
                    accepted.append(data)

                    acceptedProfiles.append(profile)
                    acceptedScopes.append(profile.scope)
                }
                let selectedTeams = Set(profiles.compactMap {
                    (try? SigningProfile(data: $0))?.team
                })
                let batchTeams = Set(acceptedScopes.map(\.team))
                if selectedTeams.union(batchTeams).count > 1 {
                    problem = signingDescription(SigningLocalError.profileTeamMismatch)
                    return
                }
                let before = profiles.count
                profiles = SigningWorker.mergedProfiles(existing: profiles, adding: accepted)
                lastProfileAdded = max(0, profiles.count - before)
                // UDID fallback: profiles issued for exactly one
                // device identify it when pairing has not.
                if trimmed(device).isEmpty,
                   let udid = SigningPolicy.singleProvisionedDevice(
                       acceptedProfiles.map(\.devices)),
                   DeveloperTeam.isValidDeviceUDID(udid) {
                    deviceField.edit(udid)
                }
                var notes: [String] = []
                if rejected > 0 {
                    notes.append(signCopy("有 \(rejected) 个文件不是有效的描述文件（为空、超限，或签名/设备授权检查未通过），已忽略。",
                                          "\(rejected) files are not valid profiles and were ignored."))
                }
                if expired > 0 {
                    notes.append(signCopy("有 \(expired) 个描述文件已过期，已忽略。",
                                          "\(expired) profiles have expired and were ignored."))
                }
                if wrongDevice > 0 {
                    notes.append(signCopy("有 \(wrongDevice) 个描述文件未包含本机 UDID，已忽略。",
                                          "\(wrongDevice) profiles do not include this device and were ignored."))
                }
                if knownUDID == nil, acceptedScopes.contains(where: { !$0.provisionsAllDevices }) {
                    notes.append(signCopy("尚未识别本机 UDID，所选描述文件将在保存时校验是否包含本机；未识别前无法保存。",
                                          "Device UDID not known yet; selected profiles are checked against this device at save time."))
                }
                problem = notes.joined(separator: " ")
            case .team:
                let key = try SigningArchive.read(first, limit: 16384)
                guard let pem = String(data: key, encoding: .utf8),
                      DeveloperTeam.isValidTeamKeyPEM(trimmed(pem)) else {
                    problem = signCopy("所选文件不是有效的团队 API 密钥（.p8），请重新选择。",
                                       "The selected file is not a valid team API key (.p8). Choose again.")
                    return
                }
                teamKey = trimmed(pem)
            case .app: Task { await center.importIPA(first) }
            }
        } catch {
            if (error as? CocoaError)?.code != .userCancelled { problem = signingDescription(error) }
        }
    }

    /// Free Apple ID signing through an anisette server. The password
    /// never leaves this device: it only proves knowledge in the SRP
    /// exchange with Apple. The anisette server supplies the virtual
    /// machine identity Apple requires and sees that identity, the
    /// time and the IP address, but not the account or password.
    @ViewBuilder private var appleIDSection: some View {
        Section {
            if let username = center.overview.appleIDUsername {
                LabeledContent(signCopy("已登录 Apple ID", "Signed in"), value: username)
                if let team = center.overview.appleIDTeam {
                    LabeledContent(signCopy("团队", "Team"), value: team)
                    if let free = center.overview.appleIDTeamIsFree {
                        LabeledContent(signCopy("团队类型", "Team type"),
                                       value: free ? signCopy("免费个人团队（无 packet-tunnel 权限）", "Free personal team (no packet-tunnel grant)")
                                                   : signCopy("付费团队", "Paid team"))
                    }
                }
                Text(signCopy("续签或签名其他应用时会自动用这个账号向苹果申请新的描述文件（证书复用本机这张）。需要双重验证时会弹出验证码输入。",
                              "Renewal and signing other apps request fresh profiles with this account, reusing the certificate on this device."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(signCopy("退出并删除本机登录资料", "Sign out and remove saved sign-in"),
                       role: .destructive) { confirmingForgetAppleID = true }
            }
            TextField(signCopy("Apple ID 邮箱", "Apple ID email"), text: $appleUsername)
                .textContentType(.username).keyboardType(.emailAddress)
            SecureField(signCopy("Apple ID 密码", "Apple ID password"), text: $applePassword)
                .textContentType(.password)
            SecureField(signCopy("设备标识 UDID（配对后自动获取）", "Device identifier UDID (auto-filled after pairing)"), text: deviceInput).privacySensitive()
            if trimmed(device).isEmpty { pairingHint } else { deviceIDRow }
            Picker(signCopy("anisette 服务器", "Anisette server"), selection: $anisetteServer) {
                ForEach(AnisetteClient.defaultServers, id: \.self) { server in
                    Text(server.replacingOccurrences(of: "https://", with: "")).tag(server)
                }
                Text(signCopy("自定义…", "Custom…")).tag("")
            }
            if anisetteServer.isEmpty {
                TextField("https://…", text: $customServer)
                    .keyboardType(.URL)
            }
            if !problem.isEmpty {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
            Button {
                let username = trimmed(appleUsername)
                let udid = trimmed(device)
                let server = trimmed(anisetteServer.isEmpty ? customServer : anisetteServer)
                guard username.contains("@") else {
                    problem = signCopy("Apple ID 邮箱格式不正确，请核对后重试。",
                                       "The Apple ID email looks invalid. Check it and retry.")
                    return
                }
                guard DeveloperTeam.isValidDeviceUDID(udid) else {
                    problem = signCopy("本机 UDID 格式不正确：应为 40 位十六进制，或 8 位-16 位十六进制。完成本机配对后会自动填入。",
                                       "The device UDID format is invalid: 40 hex characters, or 8-16 hex. Pairing fills it in automatically.")
                    return
                }
                problem = ""
                Task {
                    if await center.loginAppleID(username: username, password: applePassword,
                                                 deviceUDID: udid, server: server) {
                        applePassword = ""
                    }
                }
            } label: {
                Label(signCopy("登录并申请证书与描述文件", "Sign in and request certificate & profiles"),
                      systemImage: "person.crop.circle.badge.checkmark")
            }
            .disabled(trimmed(appleUsername).isEmpty || applePassword.isEmpty || trimmed(device).isEmpty)
            .accessibilityIdentifier("signing-apple-id-login")
        } header: {
            Text(signCopy("Apple ID 签名（免费账号）", "Apple ID signing (free account)"))
        } footer: {
            Text(signCopy("密码只在本机用于向苹果证明身份（SRP），不会发给 anisette 服务器，也不会写入日志；登录资料只存本机钥匙串。anisette 服务器是外部依赖，会看到虚拟机器身份、时间和 IP，可改用自建服务器。登录只为当前安装包的组件注册 App ID 并申请描述文件（Free 为主程序与分享扩展，Full 再加隧道扩展）；多个团队时优先当前安装团队，也可手动选择。免费账号限制：描述文件 7 天、同时最多 3 个应用、7 天内最多 10 个 App ID、1 张开发证书。免费个人团队没有 Network Extension（packet-tunnel）权限：Free 包可正常签名与续签，Full 包的内置 VPN 需要付费团队权限。",
                          "The password stays on this device and only proves knowledge to Apple via SRP; it is never sent to the anisette server or logged, and sign-in data lives only in the Keychain. The anisette server is an external dependency that sees a virtual machine identity, time and IP; you can use your own. Sign-in registers App IDs and requests profiles only for this package's components (Free: app + share; Full: plus tunnel); with several teams the installed copy's team is preferred and you can choose. Free-account limits: 7-day profiles, 3 apps at once, 10 App IDs per 7 days, one development certificate. Free personal teams have no Network Extension (packet-tunnel) grant: the Free package signs and renews normally, while the Full package's built-in VPN needs a paid team."))
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .confirmationDialog(signCopy("删除本机保存的 Apple ID 登录资料？证书和描述文件仍保留。",
                                     "Remove the saved Apple ID sign-in? Certificate and profiles are kept."),
                            isPresented: $confirmingForgetAppleID, titleVisibility: .visible) {
            Button(signCopy("删除", "Remove"), role: .destructive) {
                Task { await center.forgetAppleID() }
            }
        }
    }

    @ViewBuilder private var material: some View {
        Section {
            if let expiry = center.overview.certificateExpiry {
                LabeledContent(signCopy("已保存导入证书到期", "Saved imported certificate expires"), value: expiry.formatted(date: .abbreviated, time: .omitted))
            } else {
                LabeledContent(signCopy("已保存导入证书到期", "Saved imported certificate expires"),
                               value: center.overview.certificateUnreadable
                                   ? signCopy("已保存但无法解析", "Saved but cannot be parsed")
                                   : signCopy("尚未导入", "Not imported yet"))
            }
            LabeledContent(signCopy("已保存描述文件", "Saved profiles"), value: String(center.overview.profileCount))
            if let earliest = center.overview.earliestProfileExpiry {
                LabeledContent(signCopy("描述文件最早到期", "Earliest profile expiry"),
                               value: earliest.formatted(date: .abbreviated, time: .shortened))
            } else if center.overview.profileCount > 0 {
                LabeledContent(signCopy("描述文件最早到期", "Earliest profile expiry"),
                               value: signCopy("均无法解析", "None can be parsed"))
            }
            if center.overview.hasTeam { Text(signCopy("已配置团队密钥", "Team key configured")) }
            Button { pick(.identity) } label: {
                Label(archive == nil && certificateInfo == nil ? signCopy("导入证书与描述文件（支持 ZIP）或查看 .cer", "Import identity and profiles (including ZIP) or view .cer") : signCopy("已选文件，重新选择", "Replace selection"),
                      systemImage: "checkmark.seal")
            }
            if let certificateInfo {
                LabeledContent(signCopy("证书主题", "Certificate subject"), value: certificateInfo.subject)
                LabeledContent(signCopy("颁发者", "Issuer"), value: certificateInfo.issuer)
                LabeledContent(signCopy("证书到期日", "Certificate expires"),
                               value: certificateInfo.validUntil.formatted(date: .abbreviated, time: .omitted))
                LabeledContent(signCopy("证书指纹", "Certificate fingerprint"),
                               value: String(certificateInfo.fingerprint.prefix(16)) + "…")
                if center.overview.certificates.contains(where: { $0.id == certificateInfo.fingerprint }) {
                    Text(signCopy("与已保存的一张证书一致：对应的 .p12/.pfx 证书包已在本机，那份资料可以签名。",
                                  "Matches a saved certificate: its .p12/.pfx archive is on this device and that material can sign."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text(signCopy("该 .cer 只有公钥证书、没有私钥，只能查看，不能签名，也不会被保存为签名资料。",
                              "This .cer holds only the public certificate, no private key. It can be viewed but cannot sign and is not saved as signing material."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            SecureField(signCopy("证书密码", "Certificate password"), text: $password)
                .onChange(of: password) { _, _ in identityExpiry = nil }
                .onSubmit { validateIdentity() }
            if archive != nil && identityExpiry == nil {
                Text(signCopy("文件尚未验证。请核对证书密码后点“验证并保存签名资料”。", "File not verified yet. Check the certificate password, then tap Validate and save."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let identityExpiry {
                LabeledContent(signCopy("所选证书到期日", "Selected certificate expires"),
                               value: identityExpiry.formatted(date: .abbreviated, time: .omitted))
            }
            Button { pick(.profiles) } label: {
                Label(signCopy("选择描述文件", "Choose profiles") + " (\(profiles.count))", systemImage: "doc.on.doc")
            }
            Toggle(signCopy("通过 Apple 开发者团队申请描述文件", "Request profiles through an Apple Developer team"), isOn: $teamEnabled)
            if teamEnabled {
                Group {
                    TextField("Issuer ID", text: $issuer)
                    TextField("Key ID", text: $keyID)
                    SecureField(signCopy("设备标识 UDID（配对后自动获取）", "Device identifier UDID (auto-filled after pairing)"), text: deviceInput).privacySensitive()
                    if trimmed(device).isEmpty { pairingHint }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(teamKey.isEmpty ? signCopy("导入团队 API 密钥 (.p8)", "Import team API key (.p8)") : signCopy("重新选择团队密钥", "Change team key")) { pick(.team) }
                Text(signCopy("续签需要新文件时，将向 Apple 为已注册的本机申请当前安装包组件的开发描述文件（Free 为主程序与分享扩展，Full 再加隧道扩展）。不会注册新设备或吊销证书。",
                              "When needed, request development profiles from Apple for this registered device and this package's components (Free: app + share; Full: plus tunnel). No devices are added or certificates revoked."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if archive != nil {
                Text(signCopy("描述文件可稍后补导入；用同一张证书保存时，已保存的描述文件会保留合并，不会清空。没有描述文件时只能保存证书，不能续签。",
                              "Profiles can be added later; saving with the same certificate keeps and merges saved profiles. Renewal needs profiles."))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if center.overview.certificateExpiry != nil, !profiles.isEmpty {
                Text(signCopy("未重新选择证书：保存时只把所选描述文件合并到已保存的证书下。",
                              "No certificate re-selected: saving merges the selected profiles into the saved certificate."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !profiles.isEmpty {
                Text(signCopy("已选择 \(profiles.count) 个描述文件（本次新增 \(lastProfileAdded) 个，重复的已合并）。",
                              "\(profiles.count) profiles selected (\(lastProfileAdded) new this time; duplicates merged)."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !problem.isEmpty {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
            Button(signCopy("验证并保存签名资料", "Validate and save")) { save() }
                .disabled(archive == nil
                          && !(center.overview.certificateExpiry != nil && !profiles.isEmpty))
        } header: {
            Text(signCopy("签名资料", "Signing material"))
        } footer: {
            Text(signCopy("保存会关闭自动续签；证书独立保存，重复导入同一证书将合并描述文件。资料加密保存在本机，首次解锁后可供后台任务使用。Apple 账户密码只在上方 Apple ID 签名区输入，不要填到其他地方。",
                          "Saving turns off automatic renewal. Certificates are stored separately. Reimporting merges profiles. Files are encrypted on this device and accessible after first unlock. Enter your Apple Account password only in the Apple ID section above."))
        }
    }

    /// Recognised device identifier with one-tap copy. Shown
    /// truncated; the copy button copies the full value.
    @ViewBuilder private var deviceIDRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(signCopy("设备标识", "Device identifier"))
                Text(maskedDeviceID).font(.footnote.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = trimmed(device)
                copiedDeviceID = true
            } label: {
                Label(copiedDeviceID ? signCopy("已复制", "Copied") : signCopy("复制", "Copy"),
                      systemImage: copiedDeviceID ? "checkmark" : "doc.on.doc")
            }
            .accessibilityIdentifier("signing-copy-udid")
        }
        .onChange(of: device) { _, _ in copiedDeviceID = false }
    }

    private var maskedDeviceID: String {
        let value = trimmed(device)
        guard value.count > 12 else { return value }
        return String(value.prefix(8)) + "…" + String(value.suffix(4))
    }

    /// UDID not recognised yet: explain and link straight to the
    /// pairing page instead of leaving the user to find it.
    @ViewBuilder private var pairingHint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(signCopy("未识别到设备标识（UDID），三种办法：①完成本机配对，返回这里自动填入；②导入只含本机的描述文件，会自动识别填入；③把手机连电脑，在访达/Apple 设备里点序列号切换显示 UDID 后手动填写。申请描述文件必须有 UDID。",
                          "UDID not detected yet. Pair this device to auto-fill it, import a profile issued for only this device to auto-fill it, or connect to a computer and click the serial number in Finder/Apple Devices to reveal the UDID. Profiles require a UDID."))
                .font(.footnote).foregroundStyle(.secondary)
            NavigationLink {
                DVTLocationPage()
            } label: {
                Label(signCopy("去虚拟定位页配对", "Pair on the location page"),
                      systemImage: "link")
            }
            .accessibilityIdentifier("signing-pairing-link")
        }
    }

    private func refillDeviceIfNeeded() {
        let peer = try? DVTPairingStore().loadPeerDevice()
        let paired = trimmed(peer?.udid ?? "")
        // Pairing first, then the UDID saved with the Apple ID
        // sign-in; manual input is never overwritten.
        let candidate = DeveloperTeam.isValidDeviceUDID(paired)
            ? paired : trimmed(center.overview.savedDeviceUDID
                               ?? center.overview.appleIDDeviceUDID ?? "")
        deviceField.refresh(validatedPeer: DeveloperTeam.isValidDeviceUDID(candidate) ? candidate : nil)
    }

    /// Parse the selected certificate as soon as a password is
    /// available, so a wrong password or an expired certificate
    /// is reported here instead of at save/renewal time.
    private func validateIdentity() {
        guard let archive else { return }
        let candidate = password
        let generation = importGeneration
        Task {
            do {
                let expiry = try await Task.detached(priority: .userInitiated) {
                    try SigningIdentity(archive: archive, password: candidate).validUntil
                }.value
                guard generation == importGeneration, candidate == password else { return }
                identityExpiry = expiry
                problem = expiry <= Date() ? signingDescription(SigningFailure.expired) : ""
            } catch {
                guard generation == importGeneration, candidate == password else { return }
                identityExpiry = nil
                problem = password.isEmpty ? "" : signingDescription(error)
            }
        }
    }

    private func save() {
        // Profiles-only top-up: merge into the saved certificate
        // without re-importing the .p12.
        guard let archive else {
            guard !profiles.isEmpty else { return }
            problem = ""
            Task {
                if await center.saveProfiles(profiles, deviceUDID: trimmed(device)) { reset() }
            }
            return
        }
        let team: DeveloperTeam?
        if teamEnabled {
            let fields = (issuer: trimmed(issuer), keyID: trimmed(keyID),
                          deviceUDID: trimmed(device), privateKeyPEM: trimmed(teamKey))
            if let invalid = DeveloperTeam.validationError(
                issuer: fields.issuer, keyID: fields.keyID,
                deviceUDID: fields.deviceUDID, privateKeyPEM: fields.privateKeyPEM) {
                switch invalid {
                case .issuer:
                    problem = signCopy("Issuer ID 格式不正确：应为 UUID 形式，在苹果开发者后台的密钥页查看。",
                                       "Issuer ID is invalid: it should be a UUID from the developer portal keys page.")
                case .keyID:
                    problem = signCopy("Key ID 格式不正确：应为 10 位大写字母或数字。",
                                       "Key ID is invalid: 10 uppercase letters or digits.")
                case .deviceUDID:
                    problem = signCopy("本机 UDID 格式不正确：应为 40 位十六进制，或 8 位-16 位十六进制。完成本机配对后会自动填入。",
                                       "The device UDID format is invalid: 40 hex characters, or 8-16 hex. Pairing fills it in automatically.")
                case .privateKey:
                    problem = signCopy("团队 API 密钥无效：请重新导入 .p8 文件。",
                                       "The team API key is invalid. Re-import the .p8 file.")
                }
                return
            }
            team = try? DeveloperTeam(issuer: fields.issuer, keyID: fields.keyID,
                                      deviceUDID: fields.deviceUDID,
                                      privateKeyPEM: fields.privateKeyPEM)
            guard team != nil else {
                problem = signingDescription(ProvisioningError.configuration)
                return
            }
        } else {
            team = nil
        }
        // Worker validates PKCS#12 off the main actor before any write.
        problem = ""
        Task {
            if await center.save(archive: archive, password: password, profiles: profiles, team: team,
                                 deviceUDID: trimmed(device)) { reset() }
        }
    }

    private func reset() {
        importGeneration = UUID()
        archive = nil
        certificateInfo = nil
        identityExpiry = nil
        password = ""
        profiles = []
        lastProfileAdded = 0
        teamKey = ""
        issuer = ""
        keyID = ""
        teamEnabled = false
        problem = ""
        // The UDID identifies this device, not the saved
        // material: keep it (or refill from pairing) so the
        // next flow does not start from an empty field.
        refillDeviceIfNeeded()
    }
}

/// Independent observations. A token, a pairing record and a profile
/// are never used as evidence about one another.
struct SigningHealthSummary: View {
    @ObservedObject private var center = SigningCenter.shared
    @Environment(\.scenePhase) private var phase
    @State private var notification: Grade = .unknown
    private enum Grade {
        case normal, attention, blocked, unknown
        var presentation: (String, String, Color) {
            switch self {
            case .normal: return (signCopy("正常", "OK"), "checkmark.circle", .green)
            case .attention: return (signCopy("需要注意", "Attention"), "exclamationmark.triangle", .orange)
            case .blocked: return (signCopy("无法使用", "Blocked"), "xmark.circle", .red)
            case .unknown: return (signCopy("尚未验证", "Not verified"), "questionmark.circle", .secondary)
            }
        }
    }

    private func row(_ name: String, _ status: Grade) -> some View {
        let (label, icon, color) = status.presentation
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text(name).fixedSize()
                Spacer(minLength: 12)
                Label(label, systemImage: icon).fixedSize().foregroundStyle(color)
            }
            VStack(alignment: .leading) {
                Text(name)
                Label(label, systemImage: icon).foregroundStyle(color)
            }
        }.accessibilityElement(children: .combine)
    }

    var body: some View {
        let state = center.overview
        VStack(alignment: .leading, spacing: 12) {
            if center.overviewStale {
                Text(center.overviewError).foregroundStyle(.orange)
            } else if center.overviewReadAt == nil {
                ProgressView(signCopy("正在读取签名资料", "Reading signing details"))
            } else {
                let valid = (state.certificateExpiry ?? .distantPast) > Date()
                row(signCopy("默认证书有效期", "Default certificate validity"),
                    valid ? .normal : (state.materialSaved ? .blocked : .unknown))
                row(signCopy("证书与私钥匹配", "Private key match"),
                    state.certificateExpiry != nil ? .normal : .unknown)
                row(signCopy("描述文件与本机授权", "Device provisioning"),
                    state.hasUsableProfile ? .normal : (state.materialSaved ? .attention : .unknown))
                row(signCopy("证书撤销状态", "Revocation status"), .unknown)
                row(signCopy("待签应用标识符", "Pending identifier"),
                    state.pendingIdentifierMatched.map { $0 ? Grade.normal : Grade.attention } ?? .unknown)
                row(signCopy("最近一次签名产物验证", "Last signing verification"),
                    center.signedVerified ? .normal : .unknown)
                row(signCopy("安装通道配对记录", "Install pairing record"),
                    state.installChannelPaired ? .normal : .attention)
                row(signCopy("自动续签条件", "Auto-renewal readiness"),
                    center.autoRenewalBlockers.isEmpty && center.autoRenewalWarnings.isEmpty ? .normal : .attention)
            }
            row(signCopy("系统通知权限", "Notification permission"), notification)
            Text(signCopy("证书日期不代表撤销状态。组件权限在签名时逐项核对，配对记录不代表设备在线。",
                          "Dates do not prove revocation status. Grants are checked per component at signing; pairing does not imply connectivity."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: notification = .normal
            case .denied: notification = .attention
            default: notification = .unknown
            }
        }
    }
}

/// Measured capability report for the saved signing
/// material. Every row is read from the parsed profiles,
/// certificate and installed package shape; a wildcard
/// profile match alone never counts as a grant, and a Free
/// package reports no system VPN by construction.
struct SigningCapabilityView: View {
    @ObservedObject private var center = SigningCenter.shared
    private var overview: SigningOverview { center.overview }

    private func row(_ title: String, _ ok: Bool, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(ok ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        Form {
            Section(signCopy("签名体检", "Signing health")) { SigningHealthSummary() }
            if let capabilities = overview.capabilities, let facts = overview.capabilityFacts {
                Section {
                    row(signCopy("应用签名", "App signing"), capabilities.appSigning,
                        capabilities.appSigning
                            ? signCopy("证书有效，且有匹配本机、未过期的描述文件，可签名其他应用。",
                                       "Certificate is valid with a matching, unexpired profile covering this device.")
                            : signCopy("缺少有效证书，或没有匹配本机且未过期的描述文件。",
                                       "No valid certificate, or no matching unexpired profile covering this device."))
                    row(signCopy("自身续签", "Self-renewal"), capabilities.selfRenewal,
                        capabilities.selfRenewal
                            ? signCopy("描述文件覆盖当前安装包全部组件且能延长有效期（仍需安装通道完成安装并回读确认）。",
                                       "Profiles cover every component of this package and extend expiry (install channel and readback still required).")
                            : signCopy("描述文件未覆盖当前安装包全部组件，或不能延长有效期。Free 需要主程序与分享扩展，Full 还需要隧道扩展。",
                                       "Profiles do not cover every component of this package, or do not extend expiry. Free needs app + share; Full also needs the tunnel."))
                    row(signCopy("系统 VPN", "System VPN"), capabilities.systemVPN,
                        facts.variant == .free
                            ? signCopy("当前是 Free 包，不含隧道扩展，无法建立系统 VPN。节点与订阅仍可管理；需要内置 VPN 请安装 Full 包并用带 packet-tunnel 权限的资料签名。",
                                       "This is the Free package with no tunnel extension, so no system VPN. Nodes and subscriptions still work; for the built-in VPN install the Full package signed with packet-tunnel material.")
                            : capabilities.systemVPN
                                ? signCopy("主程序与隧道扩展的描述文件均授予 packet-tunnel-provider。",
                                           "Both the app and tunnel profiles grant packet-tunnel-provider.")
                                : signCopy("描述文件未授予 packet-tunnel-provider（通配描述文件通常不授予）。导入 P12 不代表有 VPN 权限。",
                                           "Profiles do not grant packet-tunnel-provider (wildcard profiles usually do not). Importing a P12 does not imply VPN capability."))
                    row(signCopy("分享扩展", "Share extension"), capabilities.shareExtension,
                        capabilities.shareExtension
                            ? signCopy("主程序与分享扩展均授予共享 App Group，共享收件箱可用。",
                                       "App and share extension both grant the shared App Group.")
                            : signCopy("共享 App Group 未授予，分享收件箱不可用；可改用文件选择器导入。",
                                       "Shared App Group not granted; the share inbox is unavailable. Use the file picker instead."))
                    row(signCopy("App Groups", "App Groups"), capabilities.appGroups,
                        (capabilities.appGroups
                            ? signCopy("主程序描述文件授予共享 App Group。", "The app profile grants the shared App Group.")
                            : signCopy("主程序描述文件未授予共享 App Group。", "The app profile does not grant the shared App Group."))
                        + (overview.appGroupContainerReachable
                            ? signCopy("当前安装的共享容器可达。", " The installed shared container is reachable.")
                            : signCopy("当前安装的共享容器不可达。", " The installed shared container is not reachable.")))
                    row(signCopy("设备授权", "Device authorization"), capabilities.deviceAuthorized,
                        capabilities.deviceAuthorized
                            ? signCopy("描述文件包含本机 UDID，或为全设备描述文件。",
                                       "Profiles include this device's UDID, or provision all devices.")
                            : signCopy("描述文件未确认包含本机，或本机 UDID 尚未识别。",
                                       "Profiles are not confirmed to include this device, or its UDID is not known yet."))
                } header: {
                    Text(signCopy("实测结果", "Measured results"))
                } footer: {
                    Text(signCopy("检测基于本机保存的证书、描述文件实际授予项与当前安装包形状，不推测未授予的权限。重新导入资料后返回本页会自动刷新概览。",
                                  "Based on the saved certificate, actual profile grants and the installed package shape. Nothing ungranted is inferred."))
                }
            } else {
                Section {
                    Text(signCopy("尚未识别当前安装包形状，或还没有保存签名资料。先在签名页导入证书与描述文件，或登录 Apple ID，再回来检测。",
                                  "Package shape not recognised yet, or no signing material saved. Import a certificate and profiles, or sign in with an Apple ID, then check again."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .lilaPageBackground()
        .tint(LilaColors.brand)
        .navigationTitle(signCopy("证书能力检测", "Capability check"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview() }
    }
}
