// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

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

// Keep CMS validation and multi-file reads out of SwiftUI body updates and picker callbacks.
struct SigningProfileSelection: Sendable {
    var merged: [Data] = []
    var acceptedCount = 0
    var expired = 0
    var wrongDevice = 0
    var rejected = 0
    var requiresDevice = false

    /// Expands one picked file into candidate profile payloads.
    /// A plain profile file yields itself. A .zip yields every
    /// .mobileprovision / .provisionprofile entry and ignores the
    /// rest — certificate handouts ship as archives, with the
    /// .p12 sitting next to the profiles it belongs with. Bounds
    /// match the plain-file path: at most 24 payloads per file,
    /// each at most 4 MiB.
    static func expandedProfileDatas(from url: URL) throws -> [Data] {
        guard url.pathExtension.lowercased() == "zip" else {
            return [try SigningArchive.read(url)]
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let archive = try Archive(url: url, accessMode: .read)
        var datas: [Data] = []
        for entry in archive {
            guard entry.type == .file else { continue }
            let ext = (entry.path as NSString).pathExtension.lowercased()
            guard ext == "mobileprovision" || ext == "provisionprofile" else { continue }
            guard entry.uncompressedSize > 0, entry.uncompressedSize <= 4 << 20 else {
                throw SigningLocalError.importLimit
            }
            var data = Data()
            var overflow = false
            _ = try archive.extract(entry, bufferSize: 1 << 20, skipCRC32: false) { chunk in
                guard !overflow else { return }
                data.append(chunk)
                if data.count > 4 << 20 { overflow = true }
            }
            guard !overflow else { throw SigningLocalError.importLimit }
            datas.append(data)
            guard datas.count <= 24 else { throw SigningLocalError.importLimit }
        }
        return datas
    }

    static func read(urls: [URL], existing: [Data], knownUDID: String?) throws -> Self {
        guard urls.count <= 24 else { throw SigningLocalError.importLimit }
        var result = Self()
        var teams = Set(existing.compactMap { (try? SigningProfile(data: $0))?.team })
        var accepted: [Data] = []
        var bytes = existing.reduce(0) { $0 + $1.count }
        for url in urls {
            try Task.checkCancellation()
            guard let datas = try? expandedProfileDatas(from: url) else {
                result.rejected += 1; continue
            }
            for data in datas {
                guard let profile = try? SigningProfile(data: data) else {
                    result.rejected += 1; continue
                }
                guard profile.expiration > Date() else { result.expired += 1; continue }
                if let knownUDID, !SigningPolicy.coversDevice(profile.scope, deviceUDID: knownUDID) {
                    result.wrongDevice += 1; continue
                }
                teams.insert(profile.team)
                guard teams.count == 1 else { throw SigningLocalError.profileTeamMismatch }
                bytes += data.count
                guard bytes <= 24 << 20 else { throw SigningLocalError.importLimit }
                result.requiresDevice = result.requiresDevice || !profile.provisionsAllDevices
                accepted.append(data)
            }
        }
        result.acceptedCount = accepted.count
        result.merged = SigningWorker.mergedProfiles(existing: existing, adding: accepted)
        guard result.merged.count <= 48 else { throw SigningLocalError.importLimit }
        return result
    }
}

struct SigningView: View {
    @Environment(\.dynamicTypeSize) private var actionSize
    @ObservedObject private var center = SigningCenter.shared
    @State private var picker: SigningIntake = .identity
    @State private var exportFile: LocalSignedIPA?
    @State private var exportSaved = false
    @State private var certExport: BoundCertificateExport?
    @State private var confirmingCertExport = false
    @State private var picking = false
    @State private var archive: Data?
    @State private var certificateInfo: SigningCertificateInfo?
    @State private var materialFocus = 0
    @State private var readingSelection = false
    @State private var previousPackageToReview: PendingImport?
    private var hasDraft: Bool { archive != nil || !profiles.isEmpty || teamEnabled }
    @State private var profiles: [Data] = []
    @State private var password = ""
    @State private var teamEnabled = false
    @State private var issuer = ""
    @State private var keyID = ""
    @State private var deviceField = PairingField()
    @State private var peerRequest = UUID()
    private var device: String { deviceField.value }
    private var deviceInput: Binding<String> {
        Binding(get: { deviceField.value }, set: { deviceField.edit($0) })
    }
    @State private var teamKey = ""
    @State private var problem = ""
    @State private var routedEntries: [SharedRoutedInbox.Entry] = []
    @State private var routedScanID = UUID()
    @State private var processingRouted = false
    @State private var pendingDiscard: SharedRoutedInbox.Entry?
    @State private var confirmingErase = false
    private struct InstallConfirmation {
        let pending: PendingImport
        let renameTarget: String?
        let enhancements: SigningEnhancements
        let pluginIDs: [String]
        let pluginWeakDowngrade: Bool
        let stripComponentIDs: [String]
        let summary: String
    }
    @State private var installConfirmation: InstallConfirmation?
    /// Extensions the user ticked for stripping in the component
    /// checklist. Default empty; nothing is stripped without the
    /// per-item impact confirmation below.
    @State private var stripSelection: Set<String> = []
    private struct StripConfirmation {
        let pending: PendingImport
        let componentIDs: [String]
    }
    @State private var stripConfirmation: StripConfirmation?
    @State private var confirmRenew = false
    @State private var appleUsername = ""
    @State private var applePassword = ""
    @State private var anisetteServer = AnisetteClient.defaultServers[0]
    @State private var customServer = ""
    @State private var twoFactorCode = ""
    @State private var confirmingForgetAppleID = false
    @State private var usePendingAccountTarget = true

    private var eligibleAccountTarget: PendingImport? {
        try? PendingImport.profileRequest(center.overview.pendingImport, preferImport: true,
                                          stale: center.overviewStale, hostID: Bundle.main.bundleIdentifier)
    }
    private var unavailableAccountTarget: Bool {
        center.overviewStale || (usePendingAccountTarget &&
            center.overview.pendingImport?.isLilaShiftUpdate == false && eligibleAccountTarget == nil)
    }
    private var unavailableHostRequest: Bool {
        !unavailableAccountTarget && center.overview.variant == nil &&
            (!usePendingAccountTarget || eligibleAccountTarget == nil)
    }
    @State private var lastProfileAdded = 0
    @State private var confirmRemoveApp: SignedAppRecord?
    @State private var copiedDeviceID = false
    /// Rename-to-bound-identifier opt-in for a manual
    /// import the saved certificate cannot sign as-is.
    /// Default off: the original identifier is kept unless
    /// the user turns rename on; the confirm dialog still
    /// names the original and new identifiers before
    /// anything runs.
    @State private var renameEnabled = false
    @State private var renameTargetSelection = ""
    /// Sign-time enhancements for the pending import
    /// (120 Hz, memory, rename, icon, Info.plist edits).
    /// Reset for each newly imported package.
    @State private var enhanceDraft = SigningEnhanceDraft()
    @State private var showsSigningOptions = false
    /// Only explicitly selected changes apply to this import.
    @State private var selectedPluginIDs: [UUID] = []
    @State private var pluginWeakDowngrade = false
    private var selectedPluginIDStrings: [String] {
        selectedPluginIDs.map(\.uuidString)
    }

    private var renameTarget: String? {
        guard center.overview.pendingImport?.isLilaShiftUpdate != true else { return nil }
        let candidates = center.overview.pendingRenameCandidates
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
            return signCopy("未选择额外的签名增强。",
                            "No additional sign-time enhancements selected.")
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

    private func prepareInstall(_ pending: PendingImport, stripComponentIDs: [String] = []) {
        guard !hasDraft, previousPackageToReview != pending, !readingSelection else { return }
        let target = pending.isLilaShiftUpdate ? nil : confirmedRenameTarget
        let identity: String
        if let target {
            identity = renameExplanation(original: pending.bundleID, target: target)
                + signCopy("如已安装相同目标包名的应用，可能覆盖该应用。",
                           " An app already using the target identifier may be replaced.")
        } else {
            identity = signCopy("按原包名安装，可能覆盖同包名应用。",
                                "Install under the original identifier. An existing copy may be replaced.")
        }
        let update = pending.isLilaShiftUpdate
        let options = update
            ? signCopy("紫序更新，不应用额外增强或插件。", "LilaShift update, no enhancements or plugins.")
            : enhanceSummary
        var details = [identity, options]
        if !update && !selectedPluginIDs.isEmpty {
            details.append(signCopy("已选插件：\(selectedPluginIDs.count) 个。",
                                    "Selected plugins: \(selectedPluginIDs.count)."))
        }
        if !stripComponentIDs.isEmpty {
            details.append(signCopy("将剥离 \(stripComponentIDs.count) 个扩展后只签主程序：",
                                    "Strip \(stripComponentIDs.count) extension(s) and sign the main app only:")
                + "\n" + stripComponentIDs.map { "· \($0)" }.joined(separator: "\n"))
        }
        let summary = details.joined(separator: "\n")
        if update {
            installConfirmation = InstallConfirmation(
                pending: pending, renameTarget: nil, enhancements: .none,
                pluginIDs: [], pluginWeakDowngrade: false, stripComponentIDs: [],
                summary: summary)
        } else {
            installConfirmation = InstallConfirmation(
                pending: pending, renameTarget: target, enhancements: enhanceDraft.enhancements,
                pluginIDs: selectedPluginIDStrings, pluginWeakDowngrade: pluginWeakDowngrade,
                stripComponentIDs: stripComponentIDs,
                summary: summary)
        }
    }

    @ViewBuilder private func installControls(_ pending: PendingImport) -> some View {
        let blocker = draftBlocker(for: pending) ?? (center.overviewStale
            ? signCopy("签名资料尚未重新读取，请先刷新。", "Refresh the signing material first.")
            : center.overview.manualInstallBlocker(for: pending, renameTarget: confirmedRenameTarget,
                                                    requiresIncreasedMemory: enhanceDraft.increasedMemory))
        let needsPairing = center.overview.installPairingRecordPresent != true
        if let blocker {
            Text(blocker).font(.footnote).foregroundStyle(LilaColors.warning)
                .textSelection(.enabled)
                .accessibilityIdentifier("signing-install-warning")
            if previousPackageToReview == pending {
                Button(signCopy("继续使用上次的 IPA", "Use previous IPA")) { previousPackageToReview = nil }
                    .accessibilityIdentifier("signing-keep-previous")
            }
        }
        if center.overview.usesImportedIdentity && !pending.isLilaShiftUpdate {
            fileSigningControls(pending, blocked: blocker != nil)
        }
        if needsPairing && !center.overviewStale {
            NavigationLink {
                PairingManagementView()
            } label: {
                Label(center.overview.installChannelStatus, systemImage: "link")
                    .font(.footnote)
            }
            .accessibilityIdentifier("signing-install-pairing")
        } else if !center.overviewStale && NetworkHubTunnelView.providerIsEmbedded {
            NavigationLink {
                ScrollView { PairingChannelCard().padding(LilaSpacing.medium) }
                    .background(LilaAuroraBackground())
                    .navigationTitle(signCopy("安装通道", "Install channel")).navigationBarTitleDisplayMode(.inline)
            } label: {
                Label(signCopy("检查配对与内置回环", "Check pairing & loopback"), systemImage: "link.circle")
            }
            .accessibilityIdentifier("signing-install-loopback")
            .disabled(center.busy)
        }
        if blocker != nil || needsPairing {
            Button {
                Task { await center.readOverview(); refillDeviceIfNeeded() }
            } label: {
                Label(signCopy("重新检查安装条件", "Recheck install requirements"), systemImage: "arrow.clockwise")
                    .frame(minHeight: LilaSpacing.minTapTarget)
            }
        }
        Button { prepareInstall(pending) } label: {
            Label(signCopy("签名并安装", "Sign and install"), systemImage: "checkmark.shield")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
        }
            .buttonStyle(.borderedProminent)
            .tint(NativeDesign.prominentFill)
            .disabled(center.busy || blocker != nil || needsPairing)
            .accessibilityIdentifier("signing-install")
    }

    @ViewBuilder private func fileSigningControls(_ pending: PendingImport, blocked: Bool) -> some View {
        let hasOptions = confirmedRenameTarget != nil || !enhanceDraft.enhancements.isEmpty || !selectedPluginIDs.isEmpty
        let supported = pending.permitsFileExport(host: Bundle.main.bundleIdentifier)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                exportSaved = false
                Task { exportFile = await center.exportLocalIPA(pending) }
            } label: {
                Label(signCopy("仅签名并存到「文件」", "Sign and save to Files"), systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget)
            }
            .buttonStyle(.bordered)
            .disabled(center.busy || blocked || hasOptions || !supported)
            .accessibilityIdentifier("signing-export-file")
            Text(!supported ? signCopy("请重新导入原 IPA 以核对文件。", "Reimport the original IPA to verify the file.")
                : hasOptions ? signCopy("仅导出使用原包名。请先关闭改包名、增强和插件选项。", "File export uses the original ID. Turn off renaming, enhancements and plugins.")
                : signCopy("使用已保存的证书和描述文件，保留原包名。导出无需连接安装通道，直接安装才需要配对。",
                           "Uses your saved certificate, profiles and original ID. Only direct installation needs a paired connection."))
                .font(.footnote).foregroundStyle(.secondary)
        }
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

    // Avoid loading the archive's editable metadata before it is requested.
    // The summary remains visible after collapse, as does the final confirmation.
    @ViewBuilder private func signingOptions(_ pending: PendingImport) -> some View {
        let changed = !enhanceDraft.isEmpty || !selectedPluginIDs.isEmpty
        let closed = signCopy("可选设置", "Options")
        let opened = signCopy("收起可选设置", "Hide options")
        Button { showsSigningOptions.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                VStack(alignment: .leading, spacing: 4) {
                    Text(showsSigningOptions ? opened : closed).font(.subheadline.bold())
                    if !showsSigningOptions && !changed {
                        Text(signCopy("名称、图标与高级选项 · 默认不修改", "Name, icon and advanced options · Off by default"))
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: showsSigningOptions ? "chevron.up" : "chevron.down")
                    .font(.footnote).accessibilityHidden(true)
            }
            .frame(minHeight: LilaSpacing.minTapTarget)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("signing-options-toggle")
        if showsSigningOptions {
            SigningEnhanceSection(draft: $enhanceDraft, memoryGrant: center.overviewStale ? nil :
                center.overview.pendingMemoryGrant(for: pending, renameTarget: confirmedRenameTarget))
            PluginSelectionSection(selectedIDs: $selectedPluginIDs, weakDowngrade: $pluginWeakDowngrade)
        } else if changed {
            VStack(alignment: .leading, spacing: 6) {
                if !enhanceDraft.isEmpty { Text(enhanceSummary) }
                if !selectedPluginIDs.isEmpty {
                    Text(signCopy("本次已选插件 \(selectedPluginIDs.count) 个", "\(selectedPluginIDs.count) plugins selected for this install"))
                }
                Button(signCopy("清除可选设置", "Clear optional changes")) {
                    enhanceDraft = SigningEnhanceDraft()
                    selectedPluginIDs = []
                    pluginWeakDowngrade = false
                }
                .buttonStyle(.borderless)
                .frame(minHeight: LilaSpacing.minTapTarget)
            }
            .font(.footnote)
            .accessibilityIdentifier("signing-options-summary")
        }
    }

    @ViewBuilder private var otherAppsSection: some View {
        Section {
            Button { pick(.app) } label: {
                HStack(spacing: 12) {
                    LilaToolGem(symbol: "square.and.arrow.down", tint: .indigo)
                    Text(center.overview.pendingImport == nil
                         ? signCopy("导入 IPA", "Import IPA")
                         : signCopy("更换 IPA", "Replace IPA")).font(.headline)
                    Spacer()
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("signing-ipa")
            if let proposal = center.protectedStripProposal {
                // The import paused on protected extensions:
                // name every one of them, say why stripping is
                // the way through, and let the user decide
                // here. Nothing was imported yet.
                VStack(alignment: .leading, spacing: 8) {
                    Label(signCopy("这个 IPA 的扩展受 FairPlay 保护",
                                   "This IPA has FairPlay-protected extensions"),
                          systemImage: "lock.shield")
                        .font(.subheadline.bold()).foregroundStyle(LilaColors.warning)
                    Text(signCopy("主程序本身未受保护，可以签名；下面这些扩展被 App Store 加密，无法签名，导入前需要先剥离：",
                                  "The main app itself is not protected and can be signed. The extensions below are App Store-encrypted and cannot be signed; they must be stripped before import:"))
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    ForEach(proposal.components, id: \.self) { component in
                        Text(verbatim: component)
                            .font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    Button(signCopy("剥离这些扩展并导入", "Strip these extensions and import")) {
                        Task { await center.confirmProtectedStrip() }
                    }
                    .accessibilityIdentifier("signing-protected-strip-confirm")
                    Button(signCopy("取消导入", "Cancel import"), role: .cancel) {
                        center.dismissProtectedStripProposal()
                    }
                    .accessibilityIdentifier("signing-protected-strip-cancel")
                }
                .buttonStyle(.borderedProminent)
                .tint(NativeDesign.prominentFill)
                .disabled(center.busy)
            }
            if let pending = center.overview.pendingImport {
                Text(pending.displayText).font(.footnote.monospaced()).textSelection(.enabled)
                if let stripped = pending.protectedStrippedPaths, !stripped.isEmpty {
                    Text(signCopy("已剥离受保护扩展（导入时经你确认）：",
                                  "Protected extensions stripped (confirmed by you at import): ")
                         + stripped.joined(separator: "、"))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("signing-protected-stripped-note")
                }
                if !pending.isLilaShiftUpdate, let target = renameTarget {
                    Toggle(hubText("改包名重签（证书绑定包名与 IPA 不一致时）",
                                   "Rename bundle ID when signing (profile bound to a different identifier)"),
                           isOn: $renameEnabled)
                        .accessibilityIdentifier("signing-rename-toggle")
                    if center.overview.pendingRenameCandidates.count > 1 {
                        Picker(hubText("改成包名", "Rename to"),
                               selection: Binding(
                                   get: { target },
                                   set: { renameTargetSelection = $0 })) {
                            ForEach(center.overview.pendingRenameCandidates,
                                    id: \.self) { candidate in
                                Text(verbatim: candidate).tag(candidate)
                            }
                        }
                        .accessibilityIdentifier("signing-rename-target")
                    }
                    if renameEnabled {
                        Text(renameExplanation(original: pending.bundleID, target: target))
                            .font(.footnote).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("signing-rename-note")
                    }
                }
                if !pending.isLilaShiftUpdate, confirmedRenameTarget == nil,
                   let pattern = center.overview.wildcardSigningPattern(for: pending) {
                    Label(signCopy("通配全量签：描述文件 \(pattern) 覆盖原包名，按原包名签名，扩展按通配自动匹配，权限按描述文件全量写入。",
                                   "Wildcard full signing: profile \(pattern) covers the original identifier — signed under the original ID, extensions matched by pattern, rights written in full from the profile."),
                          systemImage: "asterisk.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("signing-wildcard-full")
                }
                if !pending.isLilaShiftUpdate && !center.overviewStale {
                    componentChecklist(pending)
                    signingPlanSummary(pending)
                }
                if pending.isLilaShiftUpdate {
                    Text(signCopy("紫序更新仅安装已校验的原包，不应用额外增强或插件。安装后请重新打开核对版本。",
                                  "LilaShift updates use the verified package without enhancements or plugins. Reopen to check the version."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    signingOptions(pending)
                }
                installControls(pending)
            }
            // Install progress and its outcome live beside
            // the button that started it. The status
            // section at the top of the form is off-screen
            // down here, which made a fast failure (for
            // example a bundle-ID mismatch) look like the
            // confirm tap had done nothing.
            if center.busy || readingSelection {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(center.message.isEmpty || readingSelection
                         ? signCopy("正在处理…", "Working…") : center.message)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("signing-install-progress")
            } else if !center.message.isEmpty {
                Text(signCopy("上次操作：", "Last operation: ") + center.lastResultDisplayText)
                    .font(.footnote)
                    .foregroundStyle(center.messageFailed ? Color.red : Color.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("signing-install-status")
                if let stageText = center.lastResultStageDisplayText {
                    Text(stageText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("signing-install-stage")
                }
            }
            ForEach(center.overview.signedApps) { app in
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.bundleID).font(.footnote.monospaced())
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
                        NavigationLink {
                            SignedAppDetailView(bundleID: app.bundleID)
                        } label: {
                            Text(signCopy("应用设置", "App settings"))
                        }
                        .accessibilityIdentifier("signing-app-detail")
                        Button(signCopy("立即续签", "Renew now")) {
                            Task { await center.renewSignedApp(app) }
                        }
                        .disabled(center.overview.certificateExpiry == nil)
                        .accessibilityIdentifier("signing-renew-app")
                        Menu(signCopy("管理", "Manage")) {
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
                                Task { await center.clearSignedAppCache(app) }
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
        }
    }

    /// What this signing run will actually do, stated before
    /// the user taps anything: rename or not (and to what),
    /// wildcard full signing when it applies, and whether
    /// extensions are kept or stripped. Derived from the same
    /// checks the checklist renders, so the summary cannot
    /// promise what the checklist denies.
    @ViewBuilder private func signingPlanSummary(_ pending: PendingImport) -> some View {
        let checks = center.overview.componentChecks(for: pending, renameTarget: confirmedRenameTarget)
        let strippable = SigningComponentCheck.strippableComponents(
            checks: checks, pending: pending,
            extensionPoints: pending.componentExtensionPoints)
        let blockingExtensions = checks.dropFirst().filter { $0.status.blocks }
        VStack(alignment: .leading, spacing: 4) {
            Text(signCopy("本次签名", "This signing run"))
                .font(.subheadline.bold())
            if let target = confirmedRenameTarget {
                Text(signCopy("包名：改为 \(target)（描述文件绑定包名）",
                              "Bundle ID: renamed to \(target) (the profile's bound identifier)"))
            } else if let pattern = center.overview.wildcardSigningPattern(for: pending) {
                Text(signCopy("包名：保留原包名 \(pending.bundleID)，通配全量签（\(pattern)）",
                              "Bundle ID: original \(pending.bundleID) kept, wildcard full signing (\(pattern))"))
            } else {
                Text(signCopy("包名：保留原包名 \(pending.bundleID)",
                              "Bundle ID: original \(pending.bundleID) kept"))
            }
            if checks.isEmpty {
                Text(signCopy("扩展：尚未完成逐项预检，签名时按原包校验。",
                              "Extensions: per-component preflight not ready; the original package is verified at signing."))
            } else if blockingExtensions.isEmpty {
                Text(signCopy("扩展：全部保留（\(checks.count - 1) 个）。",
                              "Extensions: all kept (\(checks.count - 1))."))
            } else if !strippable.isEmpty && stripSelection == Set(strippable) {
                Text(signCopy("扩展：将剥离 \(strippable.count) 个，只签主程序。",
                              "Extensions: \(strippable.count) will be stripped; main app only."))
            } else if !strippable.isEmpty {
                Text(signCopy("扩展：\(blockingExtensions.count) 个不匹配，可在上方清单里剥离后只签主程序。",
                              "Extensions: \(blockingExtensions.count) unmatched; strip them in the checklist above to sign the main app only."))
            } else {
                Text(signCopy("扩展：\(blockingExtensions.count) 个不匹配，且当前无法剥离（原因见上方清单）。",
                              "Extensions: \(blockingExtensions.count) unmatched and cannot be stripped right now (see the checklist above for why)."))
            }
            if !blockingExtensions.isEmpty,
               let anchorID = center.overview.explicitAnchorIdentifier(for: pending, renameTarget: confirmedRenameTarget) {
                Text(signCopy("原因：描述文件 \(anchorID) 是专属包名描述文件，只覆盖主程序这一个包名；扩展的包名是主包名加后缀，系统安装时逐个组件校验，这份描述文件罩不住扩展，带着扩展签出的包会被系统拒装。出路：剥离这些扩展只签主程序，或换一份通配描述文件再签。",
                              "Why: profile \(anchorID) is an explicit single-ID profile and covers only the main app's identifier. Extension IDs are the main ID plus a suffix and the system verifies every component at install time, so this profile cannot cover them and a package signed with the extensions kept would be refused at install. Ways out: strip the extensions and sign the main app only, or switch to a wildcard profile."))
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("signing-plan-summary")
    }

    @ViewBuilder private func componentChecklist(_ pending: PendingImport) -> some View {
        let checks = center.overview.componentChecks(for: pending, renameTarget: confirmedRenameTarget)
        if !checks.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Label(signCopy("组件与描述文件", "Components & profiles"), systemImage: "square.stack.3d.up")
                    .font(.headline)
                ForEach(checks) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.status.blocks ? "exclamationmark.circle" :
                                (item.status == .matched ? "checkmark.circle" : "questionmark.circle"))
                            .foregroundStyle(item.status == .matched ? LilaColors.success : LilaColors.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((item.id == pending.bundleID ? signCopy("主程序", "App") : signCopy("扩展", "Extension"))
                                 + " · " + item.status.label).font(.footnote.bold())
                            Text(verbatim: item.target).font(.caption.monospaced()).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text(signCopy("仅预检包名、证书、有效期和已知设备范围。权限及安装结果以系统校验为准。",
                              "Checks IDs, certificates, expiry and known device coverage. The system verifies entitlements and installation."))
                    .font(.caption).foregroundStyle(.secondary)
                if checks.contains(where: { $0.status.blocks }) {
                    Button(signCopy("选择描述文件（可多选）", "Choose profiles (multiple allowed)")) { pick(.profiles) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("signing-component-profiles")
                    if !profiles.isEmpty {
                        Text(signCopy("已选择 \(profiles.count) 份，需在证书资料中验证并保存后才会生效。",
                                      "\(profiles.count) selected. Validate and save in Material to apply."))
                            .font(.footnote)
                    }
                }
                stripSection(pending, checks: checks)
            }
            .padding(.vertical, 6)
            .accessibilityIdentifier("signing-components")
        } else if pending.componentIDs == nil {
            VStack(alignment: .leading, spacing: 8) {
                Text(signCopy("旧导入记录没有组件清单：逐项预检与扩展剥离都依赖组件清单，两项当前都不可用，剥离入口不会出现。重新导入原 IPA 会重建组件清单与扩展类型表，剥离入口随即恢复。",
                              "This legacy import has no component inventory: the per-component preflight and extension stripping both depend on it, so neither is available and no strip entry appears. Importing the original IPA again rebuilds the inventory and the extension type table, and the strip entry returns."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(signCopy("重新导入原 IPA", "Import the original IPA again")) { pick(.app) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("signing-reimport-ipa")
            }
        }
    }

    /// Second way out when no matching profile exists for some
    /// extensions: strip the ticked extensions and sign the main
    /// app only. Shown only when the centre's helper opens the
    /// path for these exact checks; every row is unticked by
    /// default and the impact confirmation names each extension
    /// before anything runs. Stripping is all-or-nothing (the
    /// centre only lifts its blocker for the full strippable
    /// set), so Continue stays disabled until every strippable
    /// row is ticked and says so in place. A blocking tunnel extension closes
    /// the path in the helper; its row is called out in red here
    /// so the user sees why instead of a silently missing option.
    @ViewBuilder private func stripSection(_ pending: PendingImport,
                                           checks: [SigningComponentCheck]) -> some View {
        let strippable = SigningComponentCheck.strippableComponents(
            checks: checks, pending: pending,
            extensionPoints: pending.componentExtensionPoints)
        let tunnelBlocked = checks.dropFirst().first {
            $0.status.blocks && SigningComponentCheck.extensionPointIsTunnel(
                pending.componentExtensionPoints?[$0.id])
        }
        if pending.componentExtensionPoints == nil {
            // Legacy import without an extension-point table: the
            // UI cannot tell a tunnel extension from any other
            // kind, so it must say so instead of silently treating
            // "unknown" as "not a tunnel". The worker re-reads the
            // points from the package itself and remains the
            // enforcing layer (stripTunnelForbidden).
            Text(signCopy("组件类型未知：这份旧导入记录没有扩展类型表，无法在界面上判断哪些是网络隧道扩展。剥离将在执行时逐项复核，命中网络隧道扩展会被拒绝。",
                          "Component types unknown: this legacy import has no extension-point table, so the page cannot tell which extensions are network tunnels. Stripping is rechecked item by item at execution time, and a network tunnel extension will be refused."))
                .font(.footnote).foregroundStyle(LilaColors.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("signing-strip-unknown-component-types")
        }
        if let tunnelBlocked {
            VStack(alignment: .leading, spacing: 4) {
                Label(signCopy("网络隧道扩展不可剥离", "The network tunnel extension cannot be stripped"),
                      systemImage: "exclamationmark.octagon")
                    .font(.footnote.bold()).foregroundStyle(LilaColors.error)
                Text(signCopy("扩展 \(tunnelBlocked.target) 是网络隧道（VPN）扩展，剥离后应用将失去 VPN 功能，本版本不允许剥离它。请改用能匹配全部组件的描述文件。",
                                  "Extension \(tunnelBlocked.target) is a network tunnel (VPN) extension; stripping it would remove the app's VPN capability, so this version does not allow stripping it. Use profiles matching every component instead."))
                    .font(.footnote).foregroundStyle(LilaColors.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("signing-strip-tunnel-blocked")
        }
        if strippable.isEmpty,
           let closure = SigningComponentCheck.stripClosure(
               checks: checks, pending: pending,
               extensionPoints: pending.componentExtensionPoints) {
            stripClosureNotice(closure, pending: pending)
        }
        if !strippable.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                Label(signCopy("或：剥离不匹配的扩展，只签主程序", "Or: strip the unmatched extensions and sign the main app only"),
                      systemImage: "scissors")
                    .font(.subheadline.bold())
                Text(signCopy("没有匹配描述文件的扩展可以逐项剥离。被剥离的扩展不会被安装，对应功能（分享、小组件、通知扩展等）不可用。默认不勾选。",
                              "Extensions without a matching profile can be stripped one by one. A stripped extension is not installed and its features (share, widgets, notification extensions…) are unavailable. Nothing is ticked by default."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(strippable, id: \.self) { id in
                    Toggle(isOn: Binding(
                        get: { stripSelection.contains(id) },
                        set: { on in
                            if on { stripSelection.insert(id) } else { stripSelection.remove(id) }
                        })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: id).font(.caption.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
                            Text(SigningComponentCheck.extensionImpact(
                                for: pending.componentExtensionPoints?[id]))
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityIdentifier("signing-strip-toggle-\(id)")
                }
                if !stripSelection.isEmpty && stripSelection != Set(strippable) {
                    Text(signCopy("须勾选全部可剥离的扩展才能继续，未勾选的扩展仍会阻止安装。",
                                  "Tick every strippable extension to continue; any extension left unticked will still block installation."))
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("signing-strip-requires-all")
                }
                Button {
                    stripConfirmation = StripConfirmation(
                        pending: pending,
                        componentIDs: strippable.filter { stripSelection.contains($0) })
                } label: {
                    Label(signCopy("剥离所选扩展后继续", "Strip the selected extensions and continue"),
                          systemImage: "scissors")
                        .frame(minHeight: LilaSpacing.minTapTarget)
                }
                .buttonStyle(.bordered)
                .disabled(center.busy || stripSelection != Set(strippable))
                .accessibilityIdentifier("signing-strip-continue")
            }
            .accessibilityIdentifier("signing-strip-section")
        }
    }

    /// The strip path is closed: say which condition closed
    /// it and what opens it, in place. A silently missing
    /// strip section left users with no way to tell a closed
    /// path from a missing feature (the single-ID profile
    /// case: rename unconfirmed, the main app itself
    /// unsignable under the original identifier, and nothing
    /// on the page naming that as the reason).
    @ViewBuilder private func stripClosureNotice(
        _ closure: SigningComponentCheck.StripClosure,
        pending: PendingImport
    ) -> some View {
        switch closure {
        case .mainNotSignable(let status):
            if (status == .wrongIdentifier || status == .wrongIdentifierAndCertificate),
               confirmedRenameTarget == nil, let target = renameTarget {
                Text(signCopy("为什么不能剥离：主程序按原包名不可签（描述文件绑定的是 \(target)），剥离只能解决扩展的不匹配，主程序不过关时这条路径关闭。打开上方「改包名重签」后，回到这里即可剥离不匹配的扩展；不想改包名，就换用匹配原包名的描述文件。",
                              "Why stripping is unavailable: the main app cannot sign under its original identifier (the profile is bound to \(target)), and stripping only fixes extension mismatches — the path stays closed while the main app itself is unsignable. Turn on Rename bundle ID above and the strip option appears here; or use a profile matching the original identifier."))
                    .font(.footnote).foregroundStyle(LilaColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("signing-strip-closure")
            } else {
                Text(signCopy("为什么不能剥离：主程序本身还不能签（\(status.label)），剥离扩展解决不了主程序的问题。先按上方清单处理主程序，再回到这里剥离不匹配的扩展。",
                              "Why stripping is unavailable: the main app itself cannot sign yet (\(status.label)), and stripping extensions cannot fix the main app. Resolve the main app in the checklist above first, then strip unmatched extensions here."))
                    .font(.footnote).foregroundStyle(LilaColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("signing-strip-closure")
            }
        case .unstrippableBlocker(let id, let status):
            Text(signCopy("为什么不能剥离：扩展 \(id) 的问题是「\(status.label)」，属于签名资料本身的问题，剥离会把它掩盖掉，本版本不提供剥离。请更换匹配的证书与描述文件。",
                          "Why stripping is unavailable: extension \(id) fails with “\(status.label)”, a signing-material problem that stripping would only hide. Replace the certificate and profiles with a matching set."))
                .font(.footnote).foregroundStyle(LilaColors.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("signing-strip-closure")
        case .tunnelBlocker:
            // The dedicated tunnel notice above already names
            // this case; a second explanation would duplicate it.
            EmptyView()
        }
    }

    private enum Destination: Hashable { case material, packages, renewal, account }

    // Keep the detailed explanation beside Install. At the top, show the
    // actionable component and a direct route, not the same long error twice.
    @ViewBuilder private func reviewIssue(_ pending: PendingImport, blocker: String,
                                          proxy: ScrollViewProxy) -> some View {
        let overview = center.overview
        let checks = overview.componentChecks(for: pending, renameTarget: confirmedRenameTarget)
        let issue = checks.first { $0.status.blocks }
        let validCertificate = !overview.certificateUnreadable && (overview.certificateExpiry ?? .distantPast) > Date()
        VStack(alignment: .leading, spacing: 9) {
            if let issue, let step = issue.status.nextStep, validCertificate, overview.profileUnreadableCount == 0 {
                Label((issue.id == pending.bundleID ? signCopy("主程序", "App") : signCopy("扩展", "Extension"))
                      + " · " + issue.status.label, systemImage: "exclamationmark.triangle")
                    .font(.subheadline.bold()).foregroundStyle(LilaColors.warning)
                Text(step).font(.footnote).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: issue.target)
                    .font(.footnote.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if issue.status == .unmapped {
                    Button(signCopy("检查安装包", "Review package")) {
                        proxy.scrollTo(Destination.packages, anchor: .top)
                    }
                    .accessibilityIdentifier("signing-review-package")
                } else if issue.id == pending.bundleID,
                          (issue.status == .wrongIdentifier || issue.status == .wrongIdentifierAndCertificate),
                          confirmedRenameTarget == nil, let target = renameTarget {
                    // The one way out when the only profile is
                    // bound to another identifier: rename the
                    // package to the profile's identifier and
                    // sign. Extensions follow under the main
                    // profile (single-profile mode), so this is
                    // a complete route, not a first step into
                    // another dead end. Choosing a matching
                    // profile stays available as the secondary
                    // action below.
                    Button(signCopy("按描述文件改包名签名（改为 \(target)）",
                                    "Rename to the profile and sign (as \(target))")) {
                        renameEnabled = true
                        prepareInstall(pending)
                    }
                    .accessibilityIdentifier("signing-review-rename")
                    if profiles.isEmpty {
                        Button(signCopy("选择匹配的描述文件", "Choose matching profiles")) { pick(.profiles) }
                            .accessibilityIdentifier("signing-review-profiles")
                    } else {
                        reviewMaterialLink(proxy)
                    }
                } else if issue.id == pending.bundleID,
                          (issue.status == .wrongIdentifier || issue.status == .wrongIdentifierAndCertificate),
                          confirmedRenameTarget == nil, renameTarget == nil {
                    // No rename target exists in the saved
                    // material, so say what a rename would need
                    // instead of leaving "choose a matching
                    // profile" as an unexplained dead end.
                    Text(signCopy("改包名签名需要一张未过期、包含当前证书、绑定其他包名的描述文件；当前资料里没有这样的描述文件，只能更换与原包名匹配的描述文件。",
                                  "Renaming needs an unexpired profile that contains the current certificate and is bound to another identifier; none is saved, so only a profile matching the original identifier can sign this package."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if profiles.isEmpty {
                        Button(signCopy("选择匹配的描述文件", "Choose matching profiles")) { pick(.profiles) }
                            .accessibilityIdentifier("signing-review-profiles")
                    } else {
                        reviewMaterialLink(proxy)
                    }
                } else if profiles.isEmpty && [SigningComponentCheck.Status.missing, .wrongIdentifier, .expired].contains(issue.status) {
                    Button(signCopy("选择匹配的描述文件", "Choose matching profiles")) { pick(.profiles) }
                        .accessibilityIdentifier("signing-review-profiles")
                } else {
                    reviewMaterialLink(proxy)
                }
            } else {
                Label(signCopy("当前 IPA 需处理", "This IPA needs attention"), systemImage: "exclamationmark.triangle")
                    .font(.subheadline.bold()).foregroundStyle(LilaColors.warning)
                Text(blocker).font(.footnote).textSelection(.enabled)
                reviewMaterialLink(proxy)
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(NativeDesign.prominentFill)
        .disabled(center.busy)
    }

    private func reviewMaterialLink(_ proxy: ScrollViewProxy) -> some View {
        Button(profiles.isEmpty ? signCopy("核对证书与描述文件", "Review signing material")
               : signCopy("核对并保存所选资料", "Review and save selection")) {
            proxy.scrollTo(Destination.material, anchor: .top)
        }
        .accessibilityIdentifier("signing-review-material")
    }


    /// A certificate alone cannot establish app or device eligibility.
    /// Present the first actionable blocker instead of a green "ready" badge.
    private func draftBlocker(for pending: PendingImport) -> String? {
        if previousPackageToReview == pending {
            return signCopy("新文件导入失败。这里保留的是上次的 IPA，请确认后再继续。",
                            "Import failed. Confirm the previous IPA before continuing.")
        }
        guard hasDraft else { return nil }
        return signCopy("请先保存或清空待验证的证书及描述文件。", "Save or clear the selected material first.")
    }

    private func primarySigningAction(_ proxy: ScrollViewProxy) -> some View {
        let action = center.overview.intakeAction(hasDraft: hasDraft)
        return Button {
            switch action {
            case .identity: pick(.identity)
            case .profiles: pick(.profiles)
            case .review: proxy.scrollTo(Destination.material, anchor: .top)
            case .package: pick(.app)
            case .sign: proxy.scrollTo(Destination.packages, anchor: .top)
            }
        } label: {
            Label(action.title, systemImage: action.symbol)
                .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(NativeDesign.prominentFill)
        .accessibilityIdentifier("signing-primary-" + action.rawValue)
    }

    private func signingDashboard(_ proxy: ScrollViewProxy) -> some View {
        let overview = center.overview
        let materialIssue = center.signingMaterialBlockers.first
        let ready = !center.overviewStale && materialIssue == nil && !hasDraft
        let hint = center.overviewStale
            ? signCopy("资料读取未完成，请重新检测", "Refresh signing material first")
            : hasDraft
                ? signCopy("有待保存的签名资料。请先核对密码及描述文件，保存后再签名。", "Review the password and profiles, then save before signing.")
                : materialIssue ?? (overview.pendingImport == nil
                    ? signCopy("签名资料已保存。导入 IPA 后，将逐项核对主程序与扩展。", "Material saved. Import an IPA to check the app and extensions.")
                    : overview.installChannelStatus)
        return Group {
            Section {
                LilaSignatureBanner(
                    title: signCopy("紫序 · 当前安装有效期", "LilaShift · Installed app"),
                    value: center.overviewStale ? signCopy("请重新读取", "Refresh required") : overview.expiryHeadline,
                    detail: center.overviewStale ? hint : overview.expiryExplanation,
                    symbol: overview.installed == nil || center.overviewStale ? "doc.text.magnifyingglass" : "calendar")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("signing-installed-banner")
            }
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label(signCopy("用自己的证书签名", "Sign with your certificate"), systemImage: "checkmark.shield")
                        .font(.headline)
                    Text(signCopy("① 证书及密码　② 描述文件　③ 导入 IPA", "1 Certificate   2 Profiles   3 Import IPA"))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    Label(hint, systemImage: ready ? "info.circle" : "exclamationmark.circle")
                        .foregroundStyle(ready ? LilaColors.muted : LilaColors.warning)
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    if !center.overviewStale {
                        primarySigningAction(proxy)
                        Button {
                            proxy.scrollTo(Destination.account, anchor: .top)
                        } label: {
                            Label(signCopy("其他方式 · Apple ID", "Other options · Apple ID"), systemImage: "person.crop.circle")
                                .font(.footnote.weight(.medium))
                        }.buttonStyle(.borderless)
                            .accessibilityIdentifier("signing-open-account")
                    }
                    let layout = actionSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        signingAction(signCopy("证书资料", "Material"), symbol: "doc.badge.gearshape") {
                            proxy.scrollTo(Destination.material, anchor: .top)
                        }
                        signingAction(signCopy("应用签名", "Sign apps"), symbol: "app.badge") {
                            proxy.scrollTo(Destination.packages, anchor: .top)
                        }
                        signingAction(signCopy("续签中心", "Renewal"), symbol: "calendar.badge.clock") {
                            proxy.scrollTo(Destination.renewal, anchor: .top)
                        }
                    }
                }.padding(.vertical, 5)
                if center.overviewStale {
                    Button(signCopy("重新检测", "Check again")) {
                        Task { await center.readOverview(); refillDeviceIfNeeded() }
                    }
                } else if let pending = overview.pendingImport,
                          let blocker = overview.manualInstallBlocker(for: pending, renameTarget: confirmedRenameTarget,
                                                                      requiresIncreasedMemory: enhanceDraft.increasedMemory) {
                    reviewIssue(pending, blocker: blocker, proxy: proxy)
                }
            }
        }
    }

    private func signingAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.body).accessibilityHidden(true)
                Text(title).font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(LilaColors.selectedInk)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(LilaColors.brand.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var signingContent: some View {
        // Presentations attach to this Group, not to the
        // Form: the Form is disabled while busy, and a
        // confirmation dialog presented from a disabled
        // view inherits that state, so its confirm button
        // silently ignored taps whenever busy flipped on
        // (for example a background check) with the dialog
        // open.
        ScrollViewReader { proxy in
        Form {
            routedInboxSection
            signingDashboard(proxy)
            // With no pending package the status is already beside the
            // import button. Keep only one copy of the error in that case.
            let needsTopStatus = center.overview.pendingImport != nil && !hasDraft
            if (needsTopStatus && (center.busy || !center.message.isEmpty)) || !center.deliveryWarning.isEmpty || !problem.isEmpty {
                Section {
                    if needsTopStatus && center.busy { ProgressView() }
                    if needsTopStatus && !center.message.isEmpty {
                        Label(center.busy ? center.message : center.lastResultDisplayText,
                              systemImage: center.messageFailed
                                  ? "exclamationmark.circle" : "info.circle")
                            .foregroundStyle(center.messageFailed ? Color.red : Color.primary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("signing-message")
                        if !center.busy, let stageText = center.lastResultStageDisplayText {
                            Text(stageText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .accessibilityIdentifier("signing-message-stage")
                        }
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
            if !center.overview.materialSaved || hasDraft || certificateInfo != nil {
                material.id(Destination.material)
                otherAppsSection.id(Destination.packages)
            } else {
                otherAppsSection.id(Destination.packages)
                material.id(Destination.material)
            }
            renewalCentre.id(Destination.renewal)
            appleIDSection.id(Destination.account)
            if center.overview.materialSaved || center.overview.profileCount > 0 || center.overview.hasTeam || center.overview.appleIDUsername != nil || center.overview.inactiveAccountSaved {
                Button(signCopy("清除本机签名资料", "Remove signing material"), role: .destructive) { confirmingErase = true }
            }
        }
        .disabled(center.busy || processingRouted || readingSelection)
        .onChange(of: materialFocus) { _, _ in proxy.scrollTo(Destination.material, anchor: .top) }
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .lilaRefreshRateHint()
        .navigationTitle(signCopy("应用签名", "App Signing"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview(); refillDeviceIfNeeded() }
        .onChange(of: center.overview.pendingImport) { _, _ in
            previousPackageToReview = nil
            usePendingAccountTarget = true
            applePassword = ""
            installConfirmation = nil
            stripConfirmation = nil
            stripSelection = []
            showsSigningOptions = false
            selectedPluginIDs = []
            pluginWeakDowngrade = false
            // Each newly imported package starts from the
            // default: keep the original identifier (rename
            // off), first candidate preselected for when the
            // user opts in.
            renameEnabled = false
            renameTargetSelection = ""
            enhanceDraft = SigningEnhanceDraft()
        }
        .onAppear { claimRoutedImports() }
        .onDisappear { peerRequest = UUID() }
        .confirmationDialog(signCopy("丢弃这份共享文件？", "Discard this shared file?"),
                            isPresented: Binding(get: { pendingDiscard != nil },
                                                 set: { if !$0 { pendingDiscard = nil } }),
                            titleVisibility: .visible, presenting: pendingDiscard) { entry in
            Button(signCopy("丢弃", "Discard"), role: .destructive) {
                if !SharedRoutedInbox.discard(entry) {
                    problem = signCopy("共享文件未删除，请稍后重试。", "The shared file was not removed. Try again later.")
                }
                claimRoutedImports()
            }
        } message: { entry in Text(verbatim: entry.name) }
        .onReceive(NotificationCenter.default.publisher(for: SharedRoutedInbox.notification)) { _ in
            claimRoutedImports()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if !center.busy {
                Task { await center.readOverview(); refillDeviceIfNeeded() }
            }
        }
    }

    private var signingPresentations: some View {
        signingContent
        .sheet(item: $exportFile, onDismiss: { center.finishLocalExport(saved: exportSaved) }) { file in
            LocalSignedIPAPicker(item: file) { saved in
                exportSaved = saved
                exportFile = nil
            }.ignoresSafeArea()
        }
        .confirmationDialog(signCopy("导出绑定证书？", "Export the bound certificate?"),
                            isPresented: $confirmingCertExport, titleVisibility: .visible) {
            Button(signCopy("导出", "Export")) {
                Task { certExport = await center.exportBoundCertificate() }
            }
            Button(signCopy("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(signCopy("导出包包含当前绑定证书的 P12 文件和全部已保存的描述文件。拿到导出包和密码的人可以用这张证书签名应用，请只保存到自己的设备或发给信任的人。P12 密码是导入证书时随证书保存在本 App 内的密码，导出包生成后会在导出页显示。",
                          "The export contains the bound certificate's .p12 file and all saved profiles. Anyone holding the package and its password can sign apps with this certificate, so keep it on your own devices or send it only to people you trust. The .p12 password is the one saved in this app when the certificate was imported; it is shown on the export sheet once the package is built."))
        }
        .sheet(item: $certExport) { item in
            NavigationStack {
                Form {
                    Section {
                        LabeledContent(signCopy("文件", "File"), value: item.url.lastPathComponent)
                        LabeledContent(signCopy("描述文件", "Profiles"), value: "\(item.profileCount)")
                        if let team = item.teamID {
                            LabeledContent(signCopy("团队", "Team"), value: team)
                        }
                        LabeledContent(signCopy("P12 密码", ".p12 password"), value: item.password)
                        ShareLink(item: item.url) {
                            Label(signCopy("分享 / 存到「文件」", "Share / save to Files"),
                                  systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("signing-export-certificate-share")
                    } header: {
                        Text(signCopy("绑定证书导出包", "Bound certificate export"))
                    } footer: {
                        Text(signCopy("在其他签名工具里导入这个 ZIP，并输入上面的 P12 密码，即可配合下载的 IPA 签名。",
                                      "Import this ZIP in another signing tool and enter the .p12 password above to sign the IPAs you downloaded."))
                    }
                }
                .navigationTitle(signCopy("导出绑定证书", "Export bound certificate"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Done")) { certExport = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $picking) {
            SigningFilePicker(allowsMultipleSelection: picker == .profiles) { urls in
                let kind = picker
                Task { await handlePick(kind: kind, urls: urls) }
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
        .confirmationDialog(installConfirmation?.pending.displayText ?? "",
                            isPresented: Binding(get: { installConfirmation != nil },
                                                 set: { if !$0 { installConfirmation = nil } }),
                            titleVisibility: .visible, presenting: installConfirmation) { request in
            let label = request.renameTarget.map { target in
                String(format: hubText("改包名为 %@ 并安装", "Rename to %@ and install"), target)
            } ?? signCopy("确认安装或覆盖", "Install or replace")
            Button(label) {
                Task {
                    await center.installPending(
                        request.pending, renameTarget: request.renameTarget,
                        enhancements: request.enhancements, pluginIDs: request.pluginIDs,
                        pluginWeakDowngrade: request.pluginWeakDowngrade,
                        stripComponentIDs: request.stripComponentIDs)
                }
            }
            .accessibilityIdentifier(request.renameTarget == nil
                                      ? "signing-install-original" : "signing-install-renamed")
            Button(signCopy("取消", "Cancel"), role: .cancel) {}
        } message: { request in
            Text(request.summary)
        }
        .confirmationDialog(
            signCopy("剥离所选扩展，只签主程序", "Strip the selected extensions and sign the main app only"),
            isPresented: Binding(get: { stripConfirmation != nil },
                                 set: { if !$0 { stripConfirmation = nil } }),
            titleVisibility: .visible, presenting: stripConfirmation) { request in
            Button(signCopy("剥离并继续", "Strip and continue"), role: .destructive) {
                stripConfirmation = nil
                prepareInstall(request.pending, stripComponentIDs: request.componentIDs)
            }
            Button(signCopy("取消", "Cancel"), role: .cancel) {}
        } message: { request in
            Text(request.componentIDs.map { id in
                "· \(id)\n" + SigningComponentCheck.extensionImpact(
                    for: request.pending.componentExtensionPoints?[id])
            }.joined(separator: "\n")
            + "\n" + signCopy("被剥离的扩展不会安装，相关功能不可用；主程序其余功能不受影响。原安装包不会被修改，下次签名仍可重新选择。",
                              "Stripped extensions are not installed and their features are unavailable; the rest of the app is unaffected. The original package is not modified, and you can choose again next time.")
            + "\n" + signCopy("须勾选全部可剥离的扩展才能继续，未勾选的扩展仍会阻止安装。",
                              "Every strippable extension must be ticked to continue; any extension left unticked will still block installation."))
        }
        .confirmationDialog(signCopy("用当前签名资料覆盖安装本机紫序？", "Reinstall this copy of LilaShift?"),
                            isPresented: $confirmRenew, titleVisibility: .visible) {
            Button(signCopy("续签并安装", "Renew and install")) { Task { await center.install(renewSelf: true) } }
                .disabled(center.selfInstallBlocker != nil)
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
        let widgets = center.overview.displaysWidgets
        switch center.overview.displayVariant {
        case .free:
            return widgets
                ? signCopy("Free · 主程序、分享、小组件（无隧道）", "Free · App, Share, Widgets (no tunnel)")
                : signCopy("旧版 Free · 主程序、分享（无隧道）", "Legacy Free · App, Share (no tunnel)")
        case .full:
            return widgets
                ? signCopy("Full · 主程序、分享、小组件、隧道", "Full · App, Share, Widgets, Tunnel")
                : signCopy("旧版 Full · 主程序、分享、隧道", "Legacy Full · App, Share, Tunnel")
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
                .foregroundStyle(center.checkOutcome == .actionNeeded ? Color.orange
                                 : (center.checkOutcome.isFailure ? Color.red : Color.primary))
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
            if center.overview.usesImportedIdentity {
                // Explicit one-shot export of the bound
                // certificate for use in another signing tool:
                // tap -> confirm (with the risk note and the
                // password source) -> package is built -> the
                // export sheet shows the saved .p12 password and
                // the share action. Nothing is exported silently.
                Button {
                    confirmingCertExport = true
                } label: {
                    Label(signCopy("导出绑定证书", "Export bound certificate"),
                          systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("signing-export-certificate")
            }
            LabeledContent(signCopy("安装通道", "Install channel"),
                           value: center.overview.installChannelStatus)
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
                ForEach([3, 5], id: \.self) { days in
                    Text(signCopy("\(days) 天", "\(days) days")).tag(days)
                }
            }
            .accessibilityIdentifier("signing-reminder-lead")
            if let reason = center.selfInstallBlocker,
               reason != center.overview.installChannelStatus {
                Text(reason).font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("signing-self-install-warning")
            }
            Button { confirmRenew = true } label: {
                Label(signCopy("立即续签紫序", "Renew LilaShift now"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(center.selfInstallBlocker != nil)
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
                Label(signCopy("证书能力检测", "Certificate capability check"),
                      systemImage: "checkmark.shield")
            }
            .accessibilityIdentifier("signing-capability")
            NavigationLink {
                PermissionOverviewView()
            } label: {
                Label(signCopy("权限总览", "Permissions overview"),
                      systemImage: "list.bullet.shield")
            }
            .accessibilityIdentifier("signing-permission-overview")
            // App ID quota lives on the signing centre's home
            // section: the used count is visible here after a
            // live query, and the link opens the full view.
            // Before any successful query it says so instead
            // of showing an assumed number.
            if let records = center.appIDQuota {
                LabeledContent(signCopy("App ID 已用（实时查询）", "App IDs used (live query)"),
                               value: "\(records.count)")
                    .accessibilityIdentifier("signing-appid-quota-summary")
            } else if !center.appIDQuotaError.isEmpty {
                LabeledContent(signCopy("App ID 已用", "App IDs used"),
                               value: signCopy("查询失败，见余量页", "Query failed; see the quota page"))
            }
            NavigationLink {
                AppIDQuotaView()
            } label: {
                Label(signCopy("App ID 余量", "App ID quota"),
                      systemImage: "number.square")
            }
            .accessibilityIdentifier("signing-appid-quota")
            NavigationLink {
                SignedAppActivationView()
            } label: {
                Label(signCopy("应用激活管理", "App activation"),
                      systemImage: "switch.2")
            }
            .accessibilityIdentifier("signing-activation")
            NavigationLink {
                DataContainerManagementView()
            } label: {
                Label(signCopy("数据容器管理", "Data containers"),
                      systemImage: "square.stack.3d.up")
            }
            .accessibilityIdentifier("signing-containers")
            NavigationLink {
                PairingManagementView()
            } label: {
                Label(signCopy("配对文件管理", "Pairing file"),
                      systemImage: "link.badge.plus")
            }
            .accessibilityIdentifier("signing-pairing")
        } header: {
            Text(signCopy("续签中心", "Renewal centre"))
        }
    }

    /// File sharing is not permission to replace a pending IPA or a
    /// certificate. Keep the original entry until the chosen handler succeeds.
    private func claimRoutedImports() {
        let scan = UUID()
        routedScanID = scan
        Task {
            let entries = await Task.detached(priority: .utility) {
                SharedRoutedInbox.pending(kinds: [.ipa, .certificate, .profile, .teamKey])
            }.value
            guard routedScanID == scan else { return }
            routedEntries = entries
        }
    }

    @ViewBuilder private var routedInboxSection: some View {
        if !routedEntries.isEmpty {
            Section {
                ForEach(routedEntries) { entry in
                    HStack {
                        Button { acceptRouted(entry) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: entry.name).lineLimit(2).truncationMode(.middle)
                                Text(routedAction(entry))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        Button(role: .destructive) { pendingDiscard = entry } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(signCopy("丢弃", "Discard") + " " + entry.name)
                    }
                    .buttonStyle(.borderless)
                }
                if processingRouted { ProgressView() }
            } header: {
                Text(signCopy("共享文件待确认", "Review shared files"))
            } footer: {
                Text(signCopy("逐项确认，不会自动安装。未处理文件保留 24 小时。",
                              "Review each item. No automatic install. Pending files expire after 24 hours."))
            }
            .accessibilityIdentifier("signing-routed-inbox")
        }
    }

    private func routedAction(_ entry: SharedRoutedInbox.Entry) -> String {
        switch entry.kind {
        case .ipa:
            return center.overview.pendingImport == nil && !center.overviewStale
                ? signCopy("检查并导入 IPA", "Check and import IPA")
                : signCopy("检查通过后替换待签 IPA", "Replace pending IPA after successful checks")
        case .profile: return signCopy("核对描述文件和设备", "Check profile and device")
        case .teamKey: return signCopy("读取团队密钥", "Read team key")
        case .certificate:
            return entry.name.lowercased().hasSuffix(".cer")
                ? signCopy("查看证书（不含私钥）", "View certificate (no private key)")
                : signCopy("读取证书包", "Load certificate archive")
        default: return signCopy("检查文件", "Check file")
        }
    }

    private func acceptRouted(_ entry: SharedRoutedInbox.Entry) {
        guard !processingRouted, !center.busy else { return }
        processingRouted = true
        Task {
            defer { processingRouted = false; claimRoutedImports() }
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try SharedRoutedInbox.payload(for: entry)
                }.value
                try Task.checkCancellation()
                let accepted: Bool
                switch entry.kind {
                case .ipa:
                    let old = center.overview.pendingImport
                    accepted = await center.importIPA(file)
                    previousPackageToReview = accepted ? nil : old
                case .certificate: accepted = await handlePick(kind: .identity, urls: [file])
                case .teamKey: accepted = await handlePick(kind: .team, urls: [file])
                case .profile: accepted = await handlePick(kind: .profiles, urls: [file])
                default: throw SharedRoutedInbox.InboxError.unsupported
                }
                if accepted && !SharedRoutedInbox.discard(entry) {
                    problem = signCopy("文件已读取，但共享副本未删除。请丢弃副本，无需重复导入。",
                                       "File read, but the shared copy remains. Discard the copy instead of importing it again.")
                }
            } catch {
                if !(error is CancellationError) { problem = signingDescription(error) }
            }
        }
    }

    @discardableResult
    private func handlePick(kind: SigningIntake, urls: [URL]) async -> Bool {
        guard !readingSelection, !center.busy else { return false }
        readingSelection = true
        installConfirmation = nil
        problem = ""
        defer { readingSelection = false }
        do {
            guard let first = urls.first else {
                problem = signCopy("没有收到文件，请重新选择。", "No file was received. Choose again.")
                return false
            }
            guard urls.allSatisfy({ kind.accepts($0) }) else {
                problem = signCopy("文件类型不符，请按当前导入项重新选择。", "Choose a file matching this import type.")
                return false
            }
            switch kind {
            case .identity:
                let data = try await Task.detached(priority: .userInitiated) { try SigningArchive.read(first) }.value
                materialFocus += 1
                if data != archive { password = "" }
                if SigningIntake.isViewOnlyCertificate(first) {
                    // Bare .cer: display only. It has no
                    // private key and must never be saved as
                    // signing material.
                    certificateInfo = try await Task.detached(priority: .userInitiated) { try SigningCertificateInfo(data: data) }.value
                    archive = nil
                    problem = signCopy("已读取 .cer 证书（仅查看）：它没有私钥，不能用于签名。请导入 .p12/.pfx 证书包。",
                                       "Read the .cer certificate (view only): it has no private key and cannot sign. Import a .p12/.pfx archive instead.")
                    return true
                }
                certificateInfo = nil
                // The worker opens PKCS#12 once the user has supplied a password.
                archive = data
            case .profiles:
                guard urls.count <= 24 else { throw SigningLocalError.importLimit }
                let prior = profiles
                let udid = trimmed(device)
                let knownUDID = DeveloperTeam.isValidDeviceUDID(udid) ? udid : nil
                let batch = try await Task.detached(priority: .userInitiated) {
                    try SigningProfileSelection.read(urls: urls, existing: prior, knownUDID: knownUDID)
                }.value
                profiles = batch.merged
                lastProfileAdded = max(0, profiles.count - prior.count)
                let rejected = batch.rejected, expired = batch.expired, wrongDevice = batch.wrongDevice
                materialFocus += 1
                // A profile lists permitted devices; it does not identify this phone.
                // Never let it supply the UDID against which it will be checked.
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
                    notes.append(signCopy("有 \(wrongDevice) 个描述文件不含当前填写的 UDID，已忽略。请在上方核对设备标识；若正确，请为这台设备重新生成描述文件后导入。",
                                          "\(wrongDevice) profiles did not cover the entered UDID and were skipped. Check the device identifier above; if correct, regenerate the profiles for this device."))
                }
                if knownUDID == nil, batch.requiresDevice {
                    notes.append(signCopy("请先配对或在上方填写真实设备 UDID，保存时会再次核对描述文件。",
                                          "Pair or enter this device’s UDID above. Profiles are checked again on save."))
                }
                problem = notes.joined(separator: " ")
                return batch.acceptedCount > 0
            case .team:
                let key = try await Task.detached(priority: .userInitiated) { try SigningArchive.read(first, limit: 16384) }.value
                guard let pem = String(data: key, encoding: .utf8),
                      DeveloperTeam.isValidTeamKeyPEM(trimmed(pem)) else {
                    problem = signCopy("所选文件不是有效的团队 API 密钥（.p8），请重新选择。",
                                       "The selected file is not a valid team API key (.p8). Choose again.")
                    return false
                }
                teamKey = trimmed(pem)
            case .app:
                let old = center.overview.pendingImport
                let accepted = await center.importIPA(first)
                previousPackageToReview = accepted ? nil : old
                return accepted
            }
            return true
        } catch {
            if (error as? CocoaError)?.code != .userCancelled { problem = signingDescription(error) }
            return false
        }
    }

    /// Free Apple ID signing through an anisette server. The password
    /// never leaves this device: it only proves knowledge in the SRP
    /// exchange with Apple. The anisette server supplies the virtual
    /// machine identity Apple requires and sees that identity, the
    /// time and the IP address, but not the account or password.
    @ViewBuilder private var appleIDSection: some View {
        Section {
            if center.overview.inactiveAccountSaved {
                Text(signCopy("正在使用导入的证书。已保存的 Apple ID 不参与本次签名；重新登录会切换签名方式。",
                              "Your imported certificate is active. The saved sign-in is inactive. Signing in again switches methods."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(signCopy("删除已保存的登录资料", "Remove saved sign-in"), role: .destructive) { confirmingForgetAppleID = true }
            }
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
            if center.overview.appleIDUsername == nil {
                Text(signCopy("免费账号限制：描述文件 7 天，每台设备最多安装 3 个应用，最多注册 10 个 App ID（7 天有效）。扩展也占用 App ID，实际以 Apple 返回为准。",
                              "Free accounts: 7-day profiles, up to 3 apps per device and 10 App IDs valid for 7 days. Extensions use IDs too. Apple determines availability."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let target = eligibleAccountTarget {
                Toggle(signCopy("只为所选 IPA 申请描述文件", "Request profiles only for the selected IPA"),
                       isOn: $usePendingAccountTarget)
                    .accessibilityIdentifier("signing-account-target")
                if usePendingAccountTarget {
                    Text(target.displayText).font(.footnote.monospaced()).textSelection(.enabled)
                    Text(signCopy("将向 Apple 申请 \(target.componentIDs?.count ?? 0) 个组件的描述文件，占用账号配额。请确认这些包名属于你的团队。不会续签当前紫序。",
                                  "Requests profiles for \(target.componentIDs?.count ?? 0) components against your account quota. Confirm your team owns these identifiers. This does not renew LilaShift."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if unavailableAccountTarget {
                Text(signCopy("申请对象待重新核对。请刷新签名资料或重新导入 IPA，不会自动改为给紫序申请。",
                              "Refresh signing details or import the IPA again. No automatic switch to LilaShift."))
                    .font(.footnote).foregroundStyle(.orange)
            } else if unavailableHostRequest {
                Text(SigningPackageIssue.installedIdentity.message)
                    .font(.footnote).foregroundStyle(.secondary)
            } else if eligibleAccountTarget == nil || !usePendingAccountTarget {
                Text(signCopy("当前申请对象：已安装的紫序及其扩展。如需签其他应用，请先导入该 IPA，再选择仅为该 IPA 申请。",
                              "Target: the installed LilaShift and its extensions. For another app, import its IPA and select it above."))
                    .font(.footnote).foregroundStyle(.secondary)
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
            Text(signCopy("anisette 服务器由第三方运营，不是苹果也不是紫序的服务器。登录时，本机的设备身份信息（机器标识与 anisette 请求头）会发给所选服务器，用来向苹果证明这是一台真实设备；你的 Apple ID 密码不会经过它——密码只通过 SRP 直接与苹果验证。自定义服务器会收到同样的数据，只填你信任的地址。",
                          "The anisette server is run by a third party — not Apple and not LilaShift. At sign-in, this device's machine-identity data (device identifiers and anisette headers) is sent to the selected server so it can vouch for a real device to Apple. Your Apple ID password never passes through it: the password is verified with Apple directly over SRP. A custom server receives the same data, so only enter an address you trust."))
                .font(.footnote).foregroundStyle(.secondary)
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
                let target: PendingImport?
                do {
                    target = try PendingImport.profileRequest(center.overview.pendingImport,
                        preferImport: usePendingAccountTarget, stale: center.overviewStale,
                        hostID: Bundle.main.bundleIdentifier)
                } catch {
                    problem = signingDescription(error)
                    return
                }
                let password = applePassword
                applePassword = ""
                Task {
                    _ = await center.loginAppleID(username: username, password: password,
                                                  deviceUDID: udid, server: server, signingTarget: target)
                }
            } label: {
                Label(signCopy("登录并申请证书与描述文件", "Sign in and request certificate & profiles"),
                      systemImage: "person.crop.circle.badge.checkmark")
            }
            .disabled(hasDraft || center.busy || unavailableAccountTarget || unavailableHostRequest || trimmed(appleUsername).isEmpty ||
                      applePassword.isEmpty || trimmed(device).isEmpty)
            .accessibilityIdentifier("signing-apple-id-login")
            if center.busy {
                ProgressView(center.message).font(.footnote)
            } else if !center.message.isEmpty && appleUsername.isEmpty == false {
                Text(center.message).font(.footnote)
                    .foregroundStyle(center.messageFailed ? Color.red : Color.secondary)
                    .textSelection(.enabled)
            }
        } header: {
            Text(signCopy("使用个人 Apple ID 签名", "Sign with your Apple ID"))
        } footer: {
            Text(signCopy("请先确认申请对象与团队，按提示完成双重验证。登录资料存入本机钥匙串，外部身份服务可见连接 IP 和时间。未获网络扩展授权时不支持 Full 自续签。签名与安装是独立步骤，需本机配对并回读确认。",
                          "Confirm your target and team before two-factor authentication. Credentials are stored in the device Keychain. The external identity service sees the connection IP and time. Full renewal needs the network extension grant. Installation requires pairing and readback."))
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
                Label(archive == nil && certificateInfo == nil ? signCopy("导入证书 (.p12/.pfx) 或查看 .cer", "Import certificate (.p12/.pfx) or view .cer") : signCopy("已选文件，重新选择", "Replace selection"),
                      systemImage: "checkmark.seal")
            }.accessibilityIdentifier("signing-pick-identity")
            if let certificateInfo {
                LabeledContent(signCopy("证书主题", "Certificate subject"), value: certificateInfo.subject)
                LabeledContent(signCopy("颁发者", "Issuer"), value: certificateInfo.issuer)
                LabeledContent(signCopy("证书到期日", "Certificate expires"),
                               value: certificateInfo.validUntil.formatted(date: .abbreviated, time: .omitted))
                Text(signCopy("该 .cer 只有公钥证书、没有私钥，只能查看，不能签名，也不会被保存为签名资料。",
                              "This .cer holds only the public certificate, no private key. It can be viewed but cannot sign and is not saved as signing material."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if archive != nil {
                LabeledContent(signCopy("证书密码", "Certificate password")) {
                    SecureField(signCopy("无密码可留空", "Optional"), text: $password)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            if archive != nil {
                Text(signCopy("文件尚未验证。请核对证书密码后点“验证并保存签名资料”。", "File not verified yet. Check the certificate password, then tap Validate and save."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button { pick(.profiles) } label: {
                Label(signCopy("选择描述文件（可多选）", "Choose profiles (multiple allowed)") + " · \(profiles.count)", systemImage: "doc.on.doc")
            }.accessibilityIdentifier("signing-pick-profiles")
            if hasDraft || center.overview.certificateExpiry != nil {
                SecureField(signCopy("本机 UDID · 配对后自动填写", "This device’s UDID · filled after pairing"), text: deviceInput)
                    .privacySensitive().textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("signing-device-input")
                if trimmed(device).isEmpty {
                    Text(signCopy("指定设备的描述文件需要本机 UDID。企业全设备描述文件可留空。",
                                  "Device-limited profiles need this device’s UDID. All-device profiles can leave it blank."))
                        .font(.footnote).foregroundStyle(.secondary)
                    pairingHint
                } else {
                    Text(maskedDeviceID).font(.footnote.monospaced()).foregroundStyle(.secondary).privacySensitive()
                }
            }
            if center.overview.profileCount == 0 && profiles.isEmpty &&
                center.overview.appleIDUsername == nil && (archive != nil || center.overview.certificateExpiry != nil) {
                Text(signCopy("当前只有证书。可先保存证书，再补充匹配的描述文件后签名安装。",
                              "Certificate only. You can save it now and add matching profiles before installation."))
                    .font(.footnote).foregroundStyle(.orange)
            }
            if archive != nil {
                Toggle(signCopy("通过 Apple 开发者团队申请描述文件", "Request profiles through an Apple Developer team"), isOn: $teamEnabled)
            }
            if teamEnabled {
                Group {
                    TextField("Issuer ID", text: $issuer)
                    TextField("Key ID", text: $keyID)
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(teamKey.isEmpty ? signCopy("导入团队 API 密钥 (.p8)", "Import team API key (.p8)") : signCopy("重新选择团队密钥", "Change team key")) { pick(.team) }
                Text(signCopy("续签需要新文件时，将向 Apple 为已注册的本机申请当前安装包组件的开发描述文件（主程序、分享扩展及包内实际包含的小组件；Full 另含隧道）。不会注册新设备或吊销证书。",
                              "When needed, request development profiles from Apple for this registered device and this package's components (app, share and widgets if present; Full also includes the tunnel). No devices are added or certificates revoked."))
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
            if hasDraft, center.busy || readingSelection {
                ProgressView(signCopy("正在核对签名资料…", "Checking signing material…"))
            } else if hasDraft && center.messageFailed && !center.message.isEmpty {
                Text(center.message).font(.footnote).foregroundStyle(.red).textSelection(.enabled)
            }
            if center.overview.hasTeam && archive != nil && !teamEnabled {
                Text(signCopy("仅保存本地证书会移除原有团队密钥配置。", "Saving only a local certificate removes the existing team key configuration."))
                    .font(.footnote).foregroundStyle(.orange)
            }
            Button(signCopy("验证并保存签名资料", "Validate and save")) { save() }
                .disabled(archive == nil
                          && !(center.overview.certificateExpiry != nil && !profiles.isEmpty))
                .accessibilityIdentifier("signing-save-material")
            if hasDraft || certificateInfo != nil {
                Button(signCopy("清空本次选择，保留已保存资料", "Clear selection and keep saved material")) { reset() }
                    .accessibilityIdentifier("signing-clear-selection")
            }
        } header: {
            Text(signCopy("签名资料 · 本机验证", "Signing material · on-device validation"))
        } footer: {
            Text(signCopy("资料加密保存在本机。保存会关闭自动续签；换证书后需重新匹配描述文件。证书密码不是 Apple ID 密码。",
                          "Encrypted on this device. Saving disables automatic renewal. A new certificate needs matching profiles. Use the certificate password, not an Apple ID password."))
        }
    }

    /// Recognised device identifier with one-tap copy. Shown
    /// truncated; the copy button copies the full value.
    @ViewBuilder private var deviceIDRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(signCopy("当前填写的设备标识（请核对）", "Entered device identifier (check before saving)"))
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
            Text(signCopy("请先完成本机配对，或连接电脑，在访达或 Apple 设备中核对并填写本机 UDID。描述文件中的设备列表只用于核对。",
                          "Pair this device, or check its UDID in Finder or Apple Devices and enter it here. A profile’s device list is for validation only."))
                .font(.footnote).foregroundStyle(.secondary)
            NavigationLink {
                PairingManagementView()
            } label: {
                Label(signCopy("打开本机配对", "Pair this device"),
                      systemImage: "link")
            }
            .accessibilityIdentifier("signing-pairing-link")
        }
    }

    private func refillDeviceIfNeeded() {
        let token = UUID()
        peerRequest = token
        Task {
            let paired = await Task.detached(priority: .utility) { () -> String? in
                let store = DVTPairingStore()
                guard (try? store.hasPairingFile()) == true else { return nil }
                return (try? store.loadPeerDevice())?.udid
            }.value
            guard peerRequest == token, !Task.isCancelled else { return }
            let candidate = [paired, center.overview.savedDeviceUDID, center.overview.appleIDDeviceUDID]
                .compactMap { $0 }.map { trimmed($0) }
                .first { DeveloperTeam.isValidDeviceUDID($0) }
            deviceField.refresh(validatedPeer: candidate)
        }
    }

    private func save() {
        guard !center.busy, !readingSelection else { return }
        // A mistyped ID must not silently fall back to an old saved ID.
        if !trimmed(device).isEmpty && !DeveloperTeam.isValidDeviceUDID(trimmed(device)) {
            problem = signCopy("设备标识格式不正确，请核对上方 UDID 后重试。",
                               "Invalid device identifier. Check the UDID above and retry.")
            return
        }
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
        // Immediate certificate check before the save round-trip.
        problem = ""
        Task {
            if await center.save(archive: archive, password: password, profiles: profiles, team: team,
                                 deviceUDID: trimmed(device)) { reset() }
        }
    }

    private func reset() {
        archive = nil
        certificateInfo = nil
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
            Image(systemName: ok ? "checkmark.shield" : "exclamationmark.circle")
                .foregroundStyle(ok ? LilaColors.success : LilaColors.warning)
                .frame(width: 32, height: 32)
                .background((ok ? LilaColors.success : LilaColors.warning).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 11))
                .accessibilityLabel(ok ? signCopy("条件满足", "Requirements met") : signCopy("需核对", "Check required"))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        Form {
            if center.overviewStale {
                Text(signCopy("签名资料读取失败，已暂停显示上次能力结论。请重新检测。",
                              "Signing material could not be refreshed. Check again to see current capabilities."))
                Button(signCopy("重新检测", "Check again")) { Task { _ = await center.readOverview() } }
                    .disabled(center.busy)
            } else if let capabilities = overview.capabilities, let facts = overview.capabilityFacts {
                Section {
                    LilaSignatureBanner(
                        title: signCopy("导入的签名资料", "Imported material"),
                        value: capabilities.appSigning ? signCopy("可签署应用", "App signing available") : signCopy("需核对", "Check required"),
                        detail: signCopy("描述文件 \(overview.profileCount) 份 · 不代表当前安装权限",
                                         "\(overview.profileCount) profiles · separate from installed permissions"))
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    row(signCopy("应用签名", "App signing"), capabilities.appSigning,
                        capabilities.appSigning
                            ? signCopy("证书有效，且有匹配本机、未过期的描述文件，可签名其他应用。",
                                       "Certificate is valid with a matching, unexpired profile covering this device.")
                            : signCopy("缺少有效证书，或没有匹配本机且未过期的描述文件。",
                                       "No valid certificate, or no matching unexpired profile covering this device."))
                    row(signCopy("自身续签", "Self-renewal"), capabilities.selfRenewal,
                        overview.variant == nil ? SigningPackageIssue.installedIdentity.message :
                        overview.installed == nil ? overview.expiryExplanation :
                        capabilities.selfRenewal
                            ? signCopy("描述文件覆盖当前安装包全部组件且能延长有效期（仍需安装通道完成安装并回读确认）。",
                                       "Profiles cover every component of this package and extend expiry (install channel and readback still required).")
                            : signCopy("描述文件未覆盖当前安装包全部组件，或不能延长有效期。请核对主程序、分享和包内的小组件；Full 还需核对隧道扩展。",
                                       "Profiles do not cover every component of this package, or do not extend expiry. Check the app, Share and any bundled Widgets. Full also needs the tunnel."))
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
                            ? signCopy("主程序与分享扩展有共同授权的共享组。实际容器访问请查看「签名体检」。",
                                       "Common App Group grant. For installed access, see Signing Health.")
                            : signCopy("未核对到主程序与分享扩展共同授权的共享组。也可从文件选择器导入。",
                                       "No confirmed common App Group in these profiles. Files import is also available."))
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
                Section {
                    NavigationLink {
                        PermissionOverviewView()
                    } label: {
                        Label(signCopy("与当前安装权限合并看：权限总览", "See together with installed permissions: overview"),
                              systemImage: "list.bullet.shield")
                    }
                    .accessibilityIdentifier("signing-capability-to-overview")
                } footer: {
                    Text(signCopy("本页只看已导入资料；权限总览把当前安装包的真实授予与本页结论合并成一份判定，两边读同一套核心，不会各说各话。",
                                  "This page covers imported material only. The overview merges the installed package's effective grants with these results into one verdict — both read the same core, so they cannot disagree."))
                }
            } else {
                Section {
                    Text(signCopy("尚未识别当前安装包形状，或还没有保存签名资料。先在签名页导入证书与描述文件，或登录 Apple ID，再回来检测。",
                                  "Package shape not recognised yet, or no signing material saved. Import a certificate and profiles, or sign in with an Apple ID, then check again."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .navigationTitle(signCopy("证书能力检测", "Capability check"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await center.readOverview() }
    }
}
