// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct LilaPreferenceDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw LilaPreferenceError.unreadable }
        _ = try LilaPreferenceBackup.decode(bytes)
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        exportWrapper()
    }

    func exportWrapper() -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
struct LilaPreferencesBackupView: View {
    private typealias Copy = LilaPreferenceFiles.LocalCopy
    private typealias Deletion = LilaPreferenceFiles.PendingDeletion
    private typealias Field = LilaPreferenceField
    private enum Action {
        case refresh, save, export(Copy?), verifyExport(URL, Data), review(Copy), pick, open(URL)
        case recheck(LilaPreferencePreview), restore, prepareDeletion(Copy), remove(Deletion)
        case reviewPending, dismissPending
    }

    private let store = LilaPreferenceStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copies: [Copy]?
    @State private var pending: LilaPreferenceFiles.PendingRestore?
    @State private var journalCorrupt = false
    @State private var listingFailed = false
    @State private var preview: LilaPreferencePreview?
    @State private var task: Task<Void, Never>?
    @State private var operation = 0
    @State private var retry: Action?
    @State private var notice: String?
    @State private var confirmRestore = false
    @State private var managingCopyID: UUID?
    @State private var deleting: Deletion?
    @State private var picking = false
    @State private var exporting = false
    @State private var document: LilaPreferenceDocument?

    var body: some View {
        List {
            if let notice {
                Section {
                    Text(notice).foregroundStyle(retry == nil ? LilaColors.ink : LilaColors.error)
                        .accessibilityAddTraits(.isStaticText)
                    if let retry {
                        actionRow(retryTitle(retry), "arrow.clockwise") { start(retry) }
                    }
                }
                .listRowBackground(LilaColors.surface)
            }
            if let preview { review(preview) } else { library }
        }
        // Keep one list alive while the contents and title switch together.
        .disabled(task != nil)
        .overlay {
            if task != nil {
                ProgressView().padding().background(.regularMaterial, in: Capsule())
                    .allowsHitTesting(false)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(LilaColors.lightBackground.ignoresSafeArea())
        .foregroundStyle(LilaColors.ink)
        .tint(LilaColors.brand)
        .navigationTitle(preview == nil
                         ? LilaCopy.localized("偏好备份", "Preferences backup")
                         : LilaCopy.localized("恢复预览", "Restore preview"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if copies == nil && preview == nil { start(.refresh) } }
        .onDisappear {
            operation &+= 1
            // A write may have completed on the file actor just as the user
            // left. Reload on return instead of showing an obsolete list.
            if task != nil && preview == nil { copies = nil }
            task?.cancel()
            task = nil
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): start(.open(url))
            case .failure(let error): fail(error, with: .pick)
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                      defaultFilename: "LilaShift-Preferences") { result in
            defer { document = nil }
            switch result {
            case .success(let url):
                guard let bytes = document?.data else { exportUnverified(); return }
                start(.verifyExport(url, bytes))
            case .failure(let error): fail(error, with: .refresh)
            }
        }
        .alert(LilaCopy.localized("要替换预览中列出的偏好吗？", "Replace the listed preferences?"),
               isPresented: $confirmRestore) {
            Button(L("Cancel"), role: .cancel) { confirmRestore = false }
            Button(LilaCopy.localized("备份当前偏好并恢复", "Back up and restore"), role: .destructive) {
                start(.restore)
            }
        } message: {
            Text(LilaCopy.localized("恢复前会自动保存一份本机备份。请只使用可信来源的文件。",
                                    "A local copy will be saved first. Only restore files you trust."))
        }
        .alert(LilaCopy.localized("永久删除这份本机备份？", "Permanently delete this backup?"),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { request in
            // Cancel never changes the row layout underneath the native alert.
            Button(L("Cancel"), role: .cancel) { deleting = nil }
            Button(LilaCopy.localized("删除", "Delete"), role: .destructive) { start(.remove(request)) }
        } message: { request in
            Text(request.copy.date.formatted(date: .abbreviated, time: .standard) + "\n" +
                 LilaCopy.localized("当前偏好和已经导出的文件会保留。", "Current preferences and exported files will be kept."))
        }
    }

    @ViewBuilder private var library: some View {
        Section {
            actionRow(LilaCopy.localized("备份到本机", "Back up locally"), "tray.and.arrow.down") { start(.save) }
            actionRow(LilaCopy.localized("导出当前偏好", "Export preferences"), "square.and.arrow.up") { start(.export(nil)) }
            actionRow(LilaCopy.localized("从文件导入", "Import from Files"), "doc.badge.plus") { start(.pick) }
        } header: {
            Text(LilaCopy.localized("收藏、最近使用、首页常用工具排序、快捷入口与网格、工具排序与隐藏、应用外观、专业模式、流量提醒、自动检查更新和仅用 Wi-Fi 下载",
                                    "Favorites, recents, Home essentials order, shortcuts and grid, tool order and visibility, app appearance, professional mode, quota reminders, automatic update checks and Wi-Fi-only downloads"))
                .textCase(nil)
        } footer: {
            Text(LilaCopy.localized("JSON 文件未加密，包含最近使用记录。不包含语言、更新通道、订阅、节点、账号、凭据、应用锁或设备信息。",
                                    "The JSON file is unencrypted and includes recent activity. Language, update channel, subscriptions, nodes, accounts, credentials, app lock and device information are excluded."))
        }
        .listRowBackground(LilaColors.surface)

        if let pending {
            Section {
                Text(LilaCopy.localized(
                    "上次恢复在完成前被中断（\(pending.created.formatted(date: .abbreviated, time: .standard))）。当前偏好可能只恢复了一部分，恢复前的备份已保留。",
                    "The last restore was interrupted before it finished (\(pending.created.formatted(date: .abbreviated, time: .standard))). Preferences may be only partly restored; the pre-restore backup was kept."))
                    .foregroundStyle(LilaColors.error)
                actionRow(LilaCopy.localized("预览恢复到中断前", "Preview restoring the pre-interruption state"),
                          "arrow.counterclockwise") { start(.reviewPending) }
                actionRow(LilaCopy.localized("保留当前偏好并清除记录", "Keep current preferences and clear the record"),
                          "checkmark") { start(.dismissPending) }
            } header: {
                Text(LilaCopy.localized("未完成的恢复", "Unfinished restore"))
            }
            .listRowBackground(LilaColors.surface)
        } else if journalCorrupt {
            // A damaged journal blocks new restores (it is never
            // overwritten silently), so clearing it must be an
            // explicit, reachable choice — not a dead end.
            Section {
                Text(LilaCopy.localized(
                    "未完成恢复的记录已损坏，无法读取。当前偏好未被改动，恢复前的本机备份仍在列表中。清除记录前请先核对当前设置；清除后才能开始新的恢复。",
                    "The unfinished-restore record is damaged and cannot be read. Current preferences were not changed, and the pre-restore backup is still in the list. Review the current settings before clearing it; new restores stay blocked until then."))
                    .foregroundStyle(LilaColors.error)
                actionRow(LilaCopy.localized("保留当前偏好并清除损坏记录", "Keep current preferences and clear the damaged record"),
                          "checkmark") { start(.dismissPending) }
            } header: {
                Text(LilaCopy.localized("未完成的恢复", "Unfinished restore"))
            }
            .listRowBackground(LilaColors.surface)
        }

        Section {
            if listingFailed {
                Text(LilaCopy.localized("无法读取本机备份列表", "Local backups could not be loaded"))
                    .foregroundStyle(LilaColors.error)
                actionRow(LilaCopy.localized("刷新备份列表", "Reload backups"), "arrow.clockwise") { start(.refresh) }
            } else if copies == nil {
                Text(LilaCopy.localized("正在读取本机备份…", "Loading local backups…")).foregroundStyle(LilaColors.muted)
            } else if copies?.isEmpty == true {
                Text(LilaCopy.localized("暂无本机备份", "No local backups")).foregroundStyle(LilaColors.muted)
            }
            ForEach(copies ?? []) { copy in
                localCopyRow(copy)
            }
        } header: {
            Text(LilaCopy.localized("本机备份", "Local backups"))
        } footer: {
            Text(LilaCopy.localized("点按日期预览差异。卸载或更换安装环境前，请将需要保留的备份导出到“文件”。",
                                    "Tap a date to preview changes. Export copies to Files before deleting the app or changing installations."))
        }
        .listRowBackground(LilaColors.surface)
    }

    private func localCopyRow(_ copy: Copy) -> some View {
        let date = copy.date.formatted(date: .abbreviated, time: .standard)
        let expanded = managingCopyID == copy.id
        let actions = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: LilaSpacing.small))
            : AnyLayout(HStackLayout(spacing: LilaSpacing.medium))
        return VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            HStack(spacing: LilaSpacing.small) {
                Button { start(.review(copy)) } label: {
                    Label(date, systemImage: "clock.arrow.circlepath")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("preferences-backup-preview.\(copy.id)")
                .accessibilityHint(LilaCopy.localized("预览这份备份", "Preview this backup"))
                Button {
                    managingCopyID = expanded ? nil : copy.id
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(LilaCopy.localized("管理备份", "Manage backup"))
                .accessibilityIdentifier("preferences-backup-manage.\(copy.id)")
                .accessibilityValue(date)
                .accessibilityAddTraits(expanded ? .isSelected : [])
            }

            // Present file export and deletion from the row itself. No system
            // menu has to finish dismissing before the next modal can appear.
            if expanded {
                Divider()
                actions {
                    Button { start(.export(copy)) } label: {
                        Label(LilaCopy.localized("导出", "Export"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    Button(role: .destructive) { start(.prepareDeletion(copy)) } label: {
                        Label(LilaCopy.localized("删除", "Delete"), systemImage: "trash")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .tint(LilaColors.error)
                }
            }
        }
        .buttonStyle(.borderless)
    }

    private func actionRow(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    @ViewBuilder private func review(_ plan: LilaPreferencePreview) -> some View {
        let payload = plan.archive.payload
        let target = plan.after
        let changes = plan.changes
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("LilaShift \(payload.appVersion) (\(payload.build)) · JSON v\(payload.version)")
                Text(Date(timeIntervalSince1970: TimeInterval(payload.created)).formatted(date: .abbreviated, time: .standard))
                DisclosureGroup(LilaCopy.localized("摘要校验通过", "Checksum verified")) {
                    Text("SHA-256 · \(plan.archive.sha256)").font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        } footer: {
            Text(LilaCopy.localized("支持紫序偏好 v1–v\(LilaPreferenceBackup.supportedVersions.upperBound)。校验通过不代表文件来源可信。",
                                    "Supports LilaShift Preferences v1–v\(LilaPreferenceBackup.supportedVersions.upperBound). A matching checksum does not authenticate the source."))
        }
        .listRowBackground(LilaColors.surface)
        Section {
            if changes.isEmpty {
                Text(LilaCopy.localized("偏好相同，无需恢复。", "Preferences match. No changes needed."))
            }
            ForEach(changes, id: \.rawValue) { field in
                VStack(alignment: .leading, spacing: 5) {
                    Text(title(field)).font(.headline)
                    Text(LilaCopy.localized("当前 · ", "Current · ") + describe(plan.before[field], field))
                        .foregroundStyle(LilaColors.muted)
                    Text(LilaCopy.localized("恢复后 · ", "After · ") + describe(target[field], field))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("preferences-backup-change.\(field.rawValue)")
            }
            DisclosureGroup(LilaCopy.localized("保持不变", "Unchanged")) {
                ForEach(Field.allCases.filter { !changes.contains($0) }, id: \.rawValue) { field in
                    Text(title(field) + " · " + describe(target[field], field))
                }
            }
        } header: {
            Text(LilaCopy.localized("将替换的偏好", "Preferences to replace") + " · \(changes.count)")
        }
        .listRowBackground(LilaColors.surface)
        Section {
            if !changes.isEmpty {
                actionRow(LilaCopy.localized("恢复这些偏好", "Restore preferences"), "arrow.counterclockwise") {
                    confirmRestore = true
                }
            }
            actionRow(LilaCopy.localized("返回备份列表", "Back to backups"), "chevron.backward") {
                preview = nil
                start(.refresh)
            }
        }
        .listRowBackground(LilaColors.surface)
    }

    private func title(_ field: Field) -> String {
        switch field {
        case .favorites: return LilaCopy.localized("收藏", "Favorites")
        case .recent: return LilaCopy.localized("最近使用", "Recents")
        case .shortcuts: return LilaCopy.localized("快捷操作", "Quick actions")
        case .grid: return LilaCopy.localized("快捷网格", "Shortcut grid")
        case .professional: return LilaCopy.localized("专业模式", "Professional mode")
        case .toolOrder: return LilaCopy.localized("工具排序", "Tool order")
        case .essentialsOrder: return LilaCopy.localized("首页常用工具排序", "Home essentials order")
        case .appearance: return LilaCopy.localized("应用外观", "App appearance")
        case .hiddenTools: return LilaCopy.localized("隐藏工具", "Hidden tools")
        case .quotaReminders: return LilaCopy.localized("订阅流量提醒", "Subscription quota reminders")
        case .automaticUpdates: return LilaCopy.localized("自动检查更新", "Automatically check for updates")
        case .wifiOnly: return LilaCopy.localized("仅用 Wi-Fi 下载", "Download on Wi-Fi only")
        }
    }

    private func describe(_ value: LilaPreferenceValue, _ field: Field) -> String {
        switch value {
        case .unset: return LilaCopy.localized("默认 · ", "Default · ") + describe(field.fallback, field)
        case .toggle(let enabled): return enabled ? LilaCopy.localized("开", "On") : LilaCopy.localized("关", "Off")
        case .appearance(let mode): return mode.appearanceChoice.title
        case .ids(let ids):
            let shown = field == .essentialsOrder
                ? AuroraHomeCore.orderedEssentials(LilaUsageStore.encode(ids)) : ids
            guard !shown.isEmpty else { return LilaCopy.localized("空列表", "Empty list") }
            return LilaFeatureRegistry.features(ids: shown)
                .map(\.displayName)
                .joined(separator: LilaCopy.localized("、", ", "))
        }
    }

    private func retryTitle(_ action: Action) -> String {
        switch action {
        case .pick: return LilaCopy.localized("重新选择文件", "Choose another file")
        case .refresh: return LilaCopy.localized("刷新备份列表", "Reload backups")
        case .review, .recheck: return LilaCopy.localized("重新核对", "Review again")
        case .export: return LilaCopy.localized("重新导出", "Export again")
        default: return LilaCopy.localized("重试", "Try again")
        }
    }

    private func start(_ action: Action) {
        guard task == nil else { return }
        // iOS 26 does not call the export completion on user cancellation.
        // Discard the previous document when leaving that interaction.
        if !exporting { document = nil }
        // Keep the tapped row in place until the preview or alert is ready.
        switch action {
        case .review, .prepareDeletion: break
        default:
            managingCopyID = nil
            notice = nil
            retry = nil
        }
        operation &+= 1
        let ticket = operation
        task = Task { @MainActor in
            defer { if ticket == operation { task = nil } }
            var savedCopy: Copy?
            do {
                try Task.checkCancellation()
                switch action {
                case .save:
                    savedCopy = try await store.files.save(store.snapshot())
                case .export(let copy):
                    let data: Data
                    if let copy { data = try await store.files.data(copy) }
                    else { data = try await store.files.export(store.snapshot()) }
                    try Task.checkCancellation()
                    document = LilaPreferenceDocument(data: data)
                    exporting = true
                    return
                case .verifyExport(let url, let expected):
                    try await store.files.verifyExport(url, expected: expected)
                    try Task.checkCancellation()
                    notice = LilaCopy.localized("偏好已导出并读回校验。", "Preferences exported and verified.")
                    return
                case .pick:
                    picking = true
                    return
                case .open(let url):
                    // Wrong-entry guidance before the 128 KiB
                    // preference limit mislabels other backups.
                    let pickedName = url.lastPathComponent.lowercased()
                    if pickedName.hasSuffix(".lilanetbackup") {
                        notice = GestaltManager.BackupImportFormat.networkBackup.guidance
                        return
                    }
                    if pickedName.hasSuffix(".zip") {
                        notice = GestaltManager.BackupImportFormat.zipArchive.guidance
                        return
                    }
                    if pickedName.hasSuffix(".plist") {
                        notice = LilaCopy.localized("这是配置 plist 备份，请到备份管理页导入；这里只恢复偏好备份（JSON，128 KiB 以内）。", "This is a plist backup. Import it from Backup Management.")
                        return
                    }
                    if let size = LocalPlistWorkspace.selectedFileSize(url),
                       size > LilaPreferenceBackup.maxBytes {
                        notice = GestaltManager.sizeMessage(actual: size, limit: LilaPreferenceBackup.maxBytes,
                                                            kind: LilaCopy.localized("偏好备份", "Preference backup"))
                        return
                    }
                    let bytes = try await store.files.importedData(url)
                    let plan = try await store.preview(bytes)
                    try Task.checkCancellation()
                    preview = plan
                    return
                case .review(let copy):
                    let plan = try await store.preview(copy)
                    try Task.checkCancellation()
                    notice = nil
                    retry = nil
                    managingCopyID = nil
                    preview = plan
                    return
                case .recheck(let previous):
                    preview = try store.recheck(previous)
                    return
                case .restore:
                    guard let preview else { return }
                    let outcome = try await store.restore(preview)
                    try Task.checkCancellation()
                    self.preview = nil
                    switch outcome {
                    case .applied:
                        notice = LilaCopy.localized("已恢复并读回校验。", "Preferences restored and verified.")
                    case .alreadyMatching:
                        notice = LilaCopy.localized("偏好已与备份相同，未写入任何内容。",
                                                     "Preferences already match the backup; nothing was written.")
                    case .alreadyMatchingJournalPending(let issue):
                        notice = journalPendingNotice(issue)
                    }
                    if outcome == .applied, preview.changes.contains(.quotaReminders), preview.after.enabled(.quotaReminders) {
                        notice = (notice ?? "") + LilaCopy.localized("流量提醒将在下次刷新订阅时同步。",
                                                                    " Quota reminders sync on the next subscription refresh.")
                    }
                case .prepareDeletion(let copy):
                    let request = try await store.files.prepareDeletion(copy)
                    try Task.checkCancellation()
                    deleting = request
                    return
                case .remove(let request):
                    try await store.files.remove(request)
                    try Task.checkCancellation()
                    notice = LilaCopy.localized("本机备份已删除。", "Local backup deleted.")
                case .reviewPending:
                    guard let pending else { return }
                    preview = try await store.preview(pending.beforeData)
                    return
                case .dismissPending:
                    try await store.files.dismissPendingRestore()
                    notice = LilaCopy.localized("已保留当前偏好，未完成恢复的记录已清除。",
                                                 "Current preferences kept; the unfinished-restore record was cleared.")
                case .refresh: break
                }
            } catch {
                if Task.isCancelled || ticket != operation || error is CancellationError { return }
                switch action {
                case .restore:
                    let previous = preview
                    preview = nil
                    fail(error, with: previous.map { .recheck($0) })
                case .open, .recheck: fail(error, with: .pick)
                case .verifyExport:
                    exportUnverified(error)
                    return
                case .prepareDeletion, .remove: fail(error, with: .refresh)
                default: fail(error, with: action)
                }
            }
            do {
                let latest = try await store.files.list()
                do {
                    pending = try await store.pendingRestore()
                    journalCorrupt = false
                } catch {
                    // The section above explains and offers clearing;
                    // do not overwrite the action's own notice.
                    pending = nil
                    journalCorrupt = true
                }
                try Task.checkCancellation()
                copies = latest
                listingFailed = false
                if let savedCopy {
                    if latest.contains(savedCopy) {
                        notice = LilaCopy.localized("本机备份已保存并校验。", "Local backup saved and verified.")
                    } else {
                        fail(LilaPreferenceError.sourceChanged, with: .refresh)
                    }
                }
            } catch {
                if Task.isCancelled || ticket != operation || error is CancellationError { return }
                copies = nil
                listingFailed = true
            }
        }
    }

    // Preferences already matched the backup, but the restore
    // journal could not be closed out. Say exactly that — the
    // retained record is what the section at the top of this page
    // presents for review after the refresh that follows.
    private func journalPendingNotice(_ issue: LilaPreferenceJournalIssue) -> String {
        switch issue {
        case .unreadable:
            return LilaCopy.localized("偏好已与备份相同，未写入任何内容。未完成恢复的记录已损坏、无法读取，记录已原样保留，请先处理上方记录。",
                                      "Preferences already match the backup; nothing was written. The unfinished-restore record is damaged and cannot be read; it was kept as-is. Handle the record above first.")
        case .otherRestore:
            return LilaCopy.localized("偏好已与备份相同，未写入任何内容。另有一份未完成的恢复记录属于其他备份，已原样保留，请先处理上方记录。",
                                      "Preferences already match the backup; nothing was written. An unfinished-restore record from another backup was kept as-is. Handle the record above first.")
        case .cleanupFailed:
            return LilaCopy.localized("偏好已与备份相同，未写入任何内容。未完成恢复的记录未能清除，已保留并会在下次打开时提示核对。",
                                      "Preferences already match the backup; nothing was written. The unfinished-restore record could not be cleared; it was kept and will ask for review next time.")
        }
    }

    private func exportUnverified(_ error: Error? = nil) {
        // The provider accepted the write but may not grant read-back
        // access. Never retry an export automatically or retain its URL.
        retry = .pick
        if let failure = error as? LilaPreferenceError,
           [LilaPreferenceError.checksum, .empty, .oversized, .invalid].contains(failure) {
            notice = LilaCopy.localized("导出文件与备份内容不一致，请重新导出。", "The exported file differs from the backup. Export it again.")
        } else {
            notice = LilaCopy.localized("文件已写出，但未完成读回校验。请从“文件”重新导入核对。", "The file was written but could not be verified. Import it from Files to check it.")
        }
    }

    private func fail(_ error: Error, with action: Action?) {
        if (error as? CocoaError)?.code == .userCancelled { return }
        retry = action
        switch error as? LilaPreferenceError {
        case .missing:
            notice = LilaCopy.localized("找不到这份备份，请刷新列表或重新选择文件。", "Backup not found. Reload the list or choose another file.")
            if case .review? = action { retry = .refresh }
        case .empty: notice = LilaCopy.localized("文件为空，请重新选择备份。", "The file is empty. Choose another backup.")
        case .oversized: notice = LilaCopy.localized("偏好文件不能超过 128 KB。", "Preference files must be 128 KB or smaller.")
        case .invalid: notice = LilaCopy.localized("文件格式不正确或包含不支持的偏好。", "Invalid file or unsupported preferences.")
        case .incompatible: notice = LilaCopy.localized("不支持此格式版本。请选择紫序偏好 v1–v\(LilaPreferenceBackup.supportedVersions.upperBound) 文件。", "Unsupported format. Choose a LilaShift Preferences v1–v\(LilaPreferenceBackup.supportedVersions.upperBound) file.")
        case .invalidCurrent(let field):
            notice = title(field) + LilaCopy.localized("含无效数据，请先检查此项设置。", " contains invalid data. Check this setting first.")
        case .checksum: notice = LilaCopy.localized("文件摘要不匹配，未恢复。", "Checksum mismatch. Nothing was restored.")
        case .stale:
            notice = LilaCopy.localized("数据已变化，请重新核对。", "Data changed. Review a fresh preview.")
            if case .review? = action { retry = .refresh }
        case .sourceChanged:
            notice = LilaCopy.localized("本机备份已更改、移动或无法读取。已保留当前偏好，请刷新列表。", "The local backup changed, moved or could not be read. Preferences were kept. Reload the list.")
            retry = .refresh
        case .busy: notice = LilaCopy.localized("正在恢复另一份备份，请稍后重试。", "A restore is in progress. Try again shortly.")
        case .notificationsUnavailable:
            notice = LilaCopy.localized("恢复流量提醒需要通知权限。请先在网络中心开启提醒。", "Enable notifications for quota reminders in Network before restoring.")
        case .updateInProgress:
            notice = LilaCopy.localized("下载结束后才能恢复 Wi-Fi 偏好。", "Finish the current download before restoring Wi-Fi preferences.")
        case .couldNotSave:
            notice = LilaCopy.localized("本机备份保存或校验失败。偏好未更改，请检查可用空间。", "Local backup failed. Preferences are unchanged. Check available space.")
        case .rolledBack:
            notice = LilaCopy.localized("恢复失败，已回滚并校验。", "Restore failed. Previous preferences were restored and verified.")
        case .externalChange:
            notice = LilaCopy.localized("检测到其他修改，已保留这些修改并回滚其余写入。", "Other changes were preserved. Other writes from this restore were rolled back.")
        case .changedAfterRestore:
            notice = LilaCopy.localized("恢复后偏好再次发生变化。已保留最新设置和恢复前的备份，请核对。", "Preferences changed after the restore. Review the latest settings and the retained pre-restore backup.")
            retry = .refresh
        case .recoveryRequired:
            notice = LilaCopy.localized("有未完成的恢复记录未处理，或回滚未能完整校验。已保留恢复前的本机备份，请先处理上方记录或逐项核对。", "An unfinished-restore record still needs handling, or rollback could not be verified. Handle the record above or review the saved pre-restore backup.")
            retry = .refresh
        case .journalCleanup:
            notice = LilaCopy.localized("偏好已恢复并校验，但未完成恢复的记录未能清除。下次打开时会提示核对，确认当前设置后可清除。",
                                        "Preferences were restored and verified, but the unfinished-restore record could not be cleared. Review it next time and clear it once the current settings are confirmed.")
            retry = .refresh
        case .unreadable, nil:
            notice = LilaCopy.localized("无法访问文件，请检查文件权限与可用空间。", "Cannot access the file. Check access and available storage.")
        }
    }
}
