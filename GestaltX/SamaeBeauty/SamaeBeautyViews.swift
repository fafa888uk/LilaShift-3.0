// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeBeautyViews.swift
//  Pages for the Samae beautification increment: whole-desktop
//  presets, online icon-theme sources, and the apply/restore
//  section of the passcode keypad theme. Product ideas follow
//  Samae by Mikasa-san (GPL-3.0,
//  https://github.com/Mikasa-san/Samae); views and stores are
//  LilaShift's own over its existing Facet channels. Lists stay
//  lazy and previews are small fixed-size thumbnails so the
//  beautification pages keep scrolling smoothly. See
//  THIRD_PARTY_NOTICES.md.
//
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private func samaeText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

// MARK: - Passcode keypad apply / restore

/// Real-write section for the passcode theme page. The page
/// above it slices a photo or imports a .passthm pack; this
/// section writes those ten digit images into the lock-screen
/// TelephonyUI cache (originals backed up first) or restores
/// the originals. When the cache or the channel is not ready
/// the concrete reason is shown and Apply stays disabled —
/// no fake switch.
struct SamaePasscodeApplySection: View {
    /// True when the page currently holds a complete 0–9 set.
    let hasDigits: Bool
    /// Produce the ten digit PNGs off the main thread.
    let digitsProvider: @Sendable () async -> [String: Data]?

    @State private var snapshot: SamaePasscodeSnapshot?
    @State private var busy = false
    @State private var status: String?
    @State private var confirmApply = false
    @State private var confirmRestore = false
    @State private var showTokenImport = false
    @State private var showFolderImport = false
    @ObservedObject private var module = FacetModuleModel.shared

    var body: some View {
        Section {
            if let snapshot {
                HStack {
                    Text(samaeText("锁屏按键缓存", "Lock-screen key cache"))
                    Spacer()
                    Text(snapshot.canApply
                         ? samaeText("\(snapshot.targetCount) 个按键文件 · \(snapshot.completeSetCount) 套完整",
                                     "\(snapshot.targetCount) key files · \(snapshot.completeSetCount) complete set(s)")
                         : samaeText("未就绪", "Not ready"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityIdentifier("samae-passcode.cache-status")
                ForEach(snapshot.issues, id: \.self) { issue in
                    Text(issue)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(samaeText("正在检测锁屏按键缓存…",
                                   "Checking the lock-screen key cache…"))
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                confirmApply = true
            } label: {
                Label(samaeText("应用到锁屏密码键盘", "Apply to Lock-Screen Passcode Keypad"),
                      systemImage: "lock.rectangle.stack")
            }
            .disabled(busy || !hasDigits || snapshot?.canApply != true)
            .accessibilityIdentifier("samae-passcode.apply")
            if snapshot?.hasBackup == true {
                Button(role: .destructive) {
                    confirmRestore = true
                } label: {
                    Label(samaeText("恢复原图", "Restore Original Key Artwork"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(busy)
                .accessibilityIdentifier("samae-passcode.restore")
            }
            Button {
                Task { await inspect() }
            } label: {
                Label(samaeText("重新检测", "Check Again"),
                      systemImage: "arrow.clockwise")
            }
            .disabled(busy)
            Button {
                showFolderImport = true
            } label: {
                Label(samaeText("从文件夹导入明暗双层主题", "Import Light/Dark Theme from a Folder"),
                      systemImage: "folder.badge.plus")
            }
            .disabled(busy || snapshot?.canApply != true)
            .accessibilityIdentifier("samae-passcode.folder-import")
            Button {
                showTokenImport = true
            } label: {
                Label(samaeText("粘贴 blobswap 令牌", "Paste blobswap Token"),
                      systemImage: "key")
            }
            if busy {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(samaeText("正在写入并回读校验…",
                                   "Writing and verifying by read-back…"))
                        .foregroundStyle(.secondary)
                }
            }
            if let status {
                Text(status).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("samae-passcode.status")
            }
        } header: {
            Text(samaeText("应用到锁屏", "Apply to Lock Screen"))
        } footer: {
            Text(samaeText(
                "把上面选好的十个数字图写进锁屏密码键盘缓存（TelephonyUI），首次写入前自动备份原图，可随时恢复。只换按键图片，不改密码与验证。需要通配/包名匹配证书，或先贴 blobswap 令牌。应用后锁屏看效果；没变就重启一次。缓存不存在时先锁屏输一次密码生成。",
                "Writes the ten digit images above into the lock-screen passcode keypad cache (TelephonyUI); originals are backed up before the first write and can be restored anytime. Only key artwork changes — never the passcode or authentication. Needs a wildcard/matching certificate or a pasted blobswap token. Lock the phone to see it; reboot once if unchanged. If no cache exists yet, enter the passcode once first."))
        }
        .task { await inspect() }
        .fileImporter(isPresented: $showFolderImport,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else {
                if case .failure(let error) = result {
                    status = error.localizedDescription
                }
                return
            }
            Task { await importFolder(url) }
        }
        .sheet(isPresented: $showTokenImport) {
            FacetTokenImportView()
                .environmentObject(module)
                .onDisappear { Task { await inspect() } }
        }
        .alert(samaeText("应用到锁屏密码键盘？", "Apply to the lock-screen passcode keypad?"),
               isPresented: $confirmApply) {
            Button(samaeText("应用", "Apply")) { apply() }
            Button(samaeText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(samaeText("原图会先备份，之后可一键恢复。只替换按键图片。",
                           "Originals are backed up first and can be restored in one tap. Only key artwork is replaced."))
        }
        .alert(samaeText("恢复密码键盘原图？", "Restore original passcode key artwork?"),
               isPresented: $confirmRestore) {
            Button(samaeText("恢复", "Restore"), role: .destructive) { restore() }
            Button(samaeText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(samaeText("把备份的原始按键图写回锁屏缓存。",
                           "Writes the backed-up original key images back to the lock-screen cache."))
        }
    }

    private func inspect() async {
        let result = await Task.detached(priority: .userInitiated) {
            Result { try SamaePasscodeThemeStore.shared.inspect() }
        }.value
        switch result {
        case .success(let value):
            snapshot = value
        case .failure(let error):
            snapshot = SamaePasscodeSnapshot(issues: [
                samaeText("通道不可用：\(error.localizedDescription)。通配/包名匹配证书可直接用；随机包名证书先贴 blobswap 令牌。",
                          "Channel unavailable: \(error.localizedDescription). Use a wildcard/matching certificate, or paste a blobswap token first."),
            ])
        }
    }

    /// Folder import with automatic light/dark sorting
    /// (line H, S-04/S-05): the folder's PNGs are classified by
    /// file name into the two appearance layers and applied in
    /// one pass, each cache group receiving its own layer.
    private func importFolder(_ url: URL) async {
        guard !busy else { return }
        busy = true
        status = nil
        let result = await Task.detached(priority: .userInitiated) {
            Result { () throws -> SamaePasscodeReport in
                let layers = try SamaePasscodeThemeStore.dualLayerDigits(fromFolder: url)
                return try SamaePasscodeThemeStore.shared.applyDualLayer(layers)
            }
        }.value
        busy = false
        switch result {
        case .success(let report):
            status = samaeText(
                "双层主题已写入并回读校验 \(report.writtenCount) 个按键文件。锁屏看效果；没变就重启一次。原图已备份，可恢复。",
                "Dual-layer theme wrote and verified \(report.writtenCount) key files. Lock the phone to see it; reboot once if unchanged. Originals are backed up.")
        case .failure(let error):
            status = samaeText("导入失败，未当作成功：\(error.localizedDescription)",
                               "Import failed and is not reported as success: \(error.localizedDescription)")
        }
        await inspect()
    }

    private func apply() {
        guard !busy else { return }
        busy = true
        status = nil
        let provider = digitsProvider
        Task {
            guard let digits = await provider(), digits.count == 10 else {
                busy = false
                status = samaeText("还没有完整的 0–9 十张图，未写入。先选照片或导入 .passthm 主题。",
                                   "No complete 0–9 set yet; nothing written. Pick a photo or import a .passthm theme first.")
                return
            }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SamaePasscodeThemeStore.shared.apply(digits: digits) }
            }.value
            busy = false
            switch result {
            case .success(let report):
                status = samaeText(
                    "已写入并回读校验 \(report.writtenCount) 个按键文件。锁屏看效果；没变就重启一次。原图已备份，可恢复。",
                    "Wrote and verified \(report.writtenCount) key files. Lock the phone to see it; reboot once if unchanged. Originals are backed up.")
            case .failure(let error):
                status = samaeText("应用失败，未当作成功：\(error.localizedDescription)",
                                   "Apply failed and is not reported as success: \(error.localizedDescription)")
            }
            await inspect()
        }
    }

    private func restore() {
        guard !busy else { return }
        busy = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SamaePasscodeThemeStore.shared.restore() }
            }.value
            busy = false
            switch result {
            case .success(let report):
                status = report.skippedPaths.isEmpty
                    ? samaeText("已恢复 \(report.writtenCount) 个按键原图并回读校验。锁屏看效果；没变就重启一次。",
                                "Restored and verified \(report.writtenCount) original key files. Lock the phone; reboot once if unchanged.")
                    : samaeText("已恢复 \(report.writtenCount) 个，另有 \(report.skippedPaths.count) 个缓存文件已被系统清理、未重建（锁屏会自行生成原图）。",
                                "Restored \(report.writtenCount); \(report.skippedPaths.count) cache files were already cleared by iOS and were not recreated (the lock screen regenerates stock art).")
            case .failure(let error):
                status = samaeText("恢复失败：\(error.localizedDescription)",
                                   "Restore failed: \(error.localizedDescription)")
            }
            await inspect()
        }
    }
}

// MARK: - Whole-desktop presets

/// Save / switch / delete whole-desktop presets (layout +
/// custom-icon theme) and restore the original desktop.
/// Presented inside FacetToolHost, so the hotd0g availability
/// gate and token import come from there.
struct SamaeHomePresetView: View {
    @EnvironmentObject private var module: FacetModuleModel
    @State private var presets: [SamaeHomePreset] = []
    @State private var newName = ""
    @State private var busy = false
    @State private var status: String?
    @State private var pendingSwitch: SamaeHomePreset?
    @State private var pendingDelete: SamaeHomePreset?
    @State private var confirmRestoreOriginal = false
    @State private var offerRespring = false

    var body: some View {
        List {
            Section {
                TextField(samaeText("预设名（如：浅紫日常）", "Preset name (e.g. Lavender Daily)"),
                          text: $newName)
                    .accessibilityIdentifier("samae-preset.name")
                Button {
                    save()
                } label: {
                    Label(samaeText("保存当前桌面为预设", "Save Current Desktop as Preset"),
                          systemImage: "square.and.arrow.down")
                }
                .disabled(busy || newName.trimmingCharacters(
                    in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("samae-preset.save")
            } header: {
                Text(samaeText("新建预设", "New Preset"))
            } footer: {
                Text(samaeText(
                    "整套保存：桌面布局 + 当前自定义图标主题（含图标文件本身）。不含小组件、空位、大图标模式，也不含锁屏/拨号主题。切换前会自动保存当前桌面，切换失败会恢复切换前状态。",
                    "Saves the whole set: home-screen layout + the applied custom-icon theme (including the icon files themselves). Widgets, empty slots, large-icon mode, and passcode/dialer themes are not included. Switching auto-saves the current desktop first and rolls back on failure."))
            }

            Section {
                if presets.isEmpty {
                    Text(samaeText("还没有桌面预设。先把桌面摆成喜欢的样子，再保存。",
                                   "No desktop presets yet. Arrange your home screen, then save it."))
                        .foregroundStyle(.secondary)
                }
                ForEach(presets) { preset in
                    HStack(spacing: 12) {
                        Image(systemName: preset.automatic
                              ? "clock.arrow.circlepath" : "square.grid.3x3.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name).lineLimit(1)
                            Text(samaeText(
                                "\(preset.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(preset.iconCount) 个主题图标",
                                "\(preset.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(preset.iconCount) themed icons"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(samaeText("切换", "Switch")) {
                            pendingSwitch = preset
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(busy)
                        .accessibilityIdentifier("samae-preset.switch.\(preset.id.uuidString)")
                    }
                    .padding(.vertical, 3)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            pendingDelete = preset
                        } label: {
                            Label(samaeText("删除", "Delete"), systemImage: "trash")
                        }
                        .disabled(busy)
                    }
                }
            } header: {
                Text(samaeText("已保存预设", "Saved Presets"))
            }

            Section {
                Button(role: .destructive) {
                    confirmRestoreOriginal = true
                } label: {
                    Label(samaeText("恢复原状（首次换图标前布局）",
                                    "Restore Original (Pre-Theme Layout)"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(busy)
                .accessibilityIdentifier("samae-preset.restore-original")
            } footer: {
                Text(samaeText(
                    "移除全部自定义图标并回到首次换图标前保存的布局。恢复前会自动保存当前桌面为预设。没有原布局备份时这里会明确报错，不会假装恢复。",
                    "Removes all custom icons and returns to the layout saved before the first icon change. The current desktop is auto-saved as a preset first. Without an original-layout backup this reports the reason instead of pretending."))
            }

            if busy {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(samaeText("处理中，正在写入并回读校验…",
                                       "Working — writing and verifying by read-back…"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let status {
                Section {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("samae-preset.status")
                }
            }
        }
        .navigationTitle(samaeText("桌面整套预设", "Home Screen Presets"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .alert(samaeText("切换到这个桌面预设？", "Switch to this desktop preset?"),
               isPresented: Binding(get: { pendingSwitch != nil },
                                    set: { if !$0 { pendingSwitch = nil } })) {
            Button(samaeText("切换", "Switch")) {
                if let preset = pendingSwitch { switchTo(preset) }
                pendingSwitch = nil
            }
            Button(samaeText("取消", "Cancel"), role: .cancel) {
                pendingSwitch = nil
            }
        } message: {
            Text(samaeText(
                "将写入「\(pendingSwitch?.name ?? "")」的布局与图标主题。当前桌面会先自动保存为预设，之后可切回。",
                "Writes the layout and icon theme of \"\(pendingSwitch?.name ?? "")\". The current desktop is auto-saved as a preset first, so you can switch back."))
        }
        .alert(samaeText("删除这个预设？", "Delete this preset?"),
               isPresented: Binding(get: { pendingDelete != nil },
                                    set: { if !$0 { pendingDelete = nil } })) {
            Button(samaeText("删除", "Delete"), role: .destructive) {
                if let preset = pendingDelete { delete(preset) }
                pendingDelete = nil
            }
            Button(samaeText("取消", "Cancel"), role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            Text(samaeText("只删预设本身，当前桌面不受影响。删除不可撤销。",
                           "Only the preset is deleted; the current desktop is untouched. This cannot be undone."))
        }
        .alert(samaeText("恢复原状？", "Restore the original desktop?"),
               isPresented: $confirmRestoreOriginal) {
            Button(samaeText("恢复原状", "Restore Original"),
                   role: .destructive) { restoreOriginal() }
            Button(samaeText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(samaeText(
                "移除全部自定义图标，回到首次换图标前的布局。当前桌面会先自动保存为预设。",
                "Removes all custom icons and returns to the pre-theme layout. The current desktop is auto-saved as a preset first."))
        }
        .alert(samaeText("桌面已更新", "Desktop Updated"),
               isPresented: $offerRespring) {
            Button(samaeText("刷新主屏幕", "Refresh SpringBoard")) {
                offerRespring = false
                module.respring()
            }
            Button(samaeText("稍后", "Later"), role: .cancel) {
                offerRespring = false
            }
        } message: {
            Text(status ?? "")
        }
    }

    private func refresh() async {
        let result = await Task.detached(priority: .userInitiated) {
            Result { try SamaeHomePresetStore.shared.listPresets() }
        }.value
        switch result {
        case .success(let list):
            presets = list
        case .failure(let error):
            status = samaeText("预设列表读取失败：\(error.localizedDescription)",
                               "Could not list presets: \(error.localizedDescription)")
        }
    }

    private func run(
        _ work: @escaping @Sendable () throws -> String,
        offerRespringAfter: Bool = false
    ) {
        guard !busy else { return }
        busy = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try work() }
            }.value
            busy = false
            switch result {
            case .success(let message):
                status = message
                if offerRespringAfter { offerRespring = true }
            case .failure(let error):
                status = error.localizedDescription
            }
            await refresh()
        }
    }

    private func save() {
        let name = newName
        run {
            let preset = try SamaeHomePresetStore.shared.savePreset(name: name)
            return samaeText(
                "已保存桌面预设「\(preset.name)」：布局 + \(preset.iconCount) 个主题图标，文件已回读校验。",
                "Saved desktop preset \"\(preset.name)\": layout + \(preset.iconCount) themed icons, verified by read-back.")
        }
        newName = ""
    }

    private func switchTo(_ preset: SamaeHomePreset) {
        run({
            let report = try SamaeHomePresetStore.shared.switchToPreset(preset)
            return samaeText(
                "已切换到「\(report.presetName)」：布局与 \(report.restoredIconCount) 个主题图标已写入并回读校验。切换前桌面已存为「\(report.automaticBackupName)」。刷新主屏幕生效。",
                "Switched to \"\(report.presetName)\": layout and \(report.restoredIconCount) themed icons written and verified. The previous desktop was saved as \"\(report.automaticBackupName)\". Refresh SpringBoard to apply.")
        }, offerRespringAfter: true)
    }

    private func delete(_ preset: SamaeHomePreset) {
        run {
            try SamaeHomePresetStore.shared.deletePreset(preset)
            return samaeText("已删除预设「\(preset.name)」，当前桌面未动。",
                             "Deleted preset \"\(preset.name)\"; current desktop untouched.")
        }
    }

    private func restoreOriginal() {
        run({
            let report = try SamaeHomePresetStore.shared.restoreOriginalDesktop()
            return samaeText(
                "已恢复原状：自定义图标已移除，回到首次换图标前布局。恢复前桌面已存为「\(report.automaticBackupName)」。刷新主屏幕生效。",
                "Original desktop restored: custom icons removed, pre-theme layout back. The previous desktop was saved as \"\(report.automaticBackupName)\". Refresh SpringBoard to apply.")
        }, offerRespringAfter: true)
    }
}

// MARK: - Online icon-theme sources

/// Browse a Cowabunga-format icon-theme source, download a
/// theme, and apply it through the Facet icon writer. Browsing
/// needs no channel; applying reports the channel state
/// concretely (token import included) instead of failing mute.
struct SamaeIconThemeRepoView: View {
    @AppStorage(SamaeIconThemeRepo.customURLDefaultsKey)
    private var customURL = ""
    @AppStorage(SamaeIconThemeRepo.skipClockDefaultsKey)
    private var skipClock = true
    @AppStorage(SamaeIconThemeRepo.skipCalendarDefaultsKey)
    private var skipCalendar = true
    @State private var sourceURL: String
    @State private var entries: [SamaeIconThemeEntry] = []
    @State private var baseURL: URL?
    @State private var saved: [URL] = []
    @State private var loading = false
    @State private var busy = false
    @State private var status: String?
    @State private var pendingApply: PendingTheme?
    @State private var showTokenImport = false
    @State private var showFolderImport = false
    @State private var offerRespring = false
    @ObservedObject private var module = FacetModuleModel.shared

    private struct PendingTheme: Identifiable {
        var id = UUID()
        var name: String
        var icons: [SamaeImportedIcon]
    }

    init() {
        let saved = UserDefaults.standard
            .string(forKey: SamaeIconThemeRepo.customURLDefaultsKey) ?? ""
        _sourceURL = State(initialValue: saved.isEmpty
                           ? SamaeIconThemeRepo.defaultRepoURL : saved)
    }

    var body: some View {
        List {
            Section {
                TextField(samaeText("主题源 JSON 地址（https）",
                                    "Theme source JSON URL (https)"),
                          text: $sourceURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(2)
                    .accessibilityIdentifier("samae-icon-repo.source")
                HStack(spacing: 10) {
                    Button {
                        Task { await load() }
                    } label: {
                        if loading {
                            ProgressView().controlSize(.small)
                        } else {
                            Label(samaeText("加载主题源", "Load Source"),
                                  systemImage: "arrow.down.circle")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || busy
                              || sourceURL.trimmingCharacters(
                                  in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("samae-icon-repo.load")
                    Button(samaeText("恢复默认源", "Reset to Default")) {
                        sourceURL = SamaeIconThemeRepo.defaultRepoURL
                        customURL = ""
                        Task { await load() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(loading || busy)
                }
            } header: {
                Text(samaeText("在线图标主题源", "Online Icon Theme Source"))
            } footer: {
                Text(samaeText(
                    "主题源格式为 JSON 列表 + 以 Bundle ID 命名的图标 zip，可换成自己的 https 地址。只应用本机桌面上已有的应用；时钟与日历默认跳过（活图标）。主题版权归作者，列表里标注来源作者。",
                    "Source format: a JSON list plus bundle-ID-named icon zips; replace it with your own https URL. Only apps already on this home screen are themed; Clock and Calendar are skipped (live icons). Artwork copyright stays with its creators; authors are credited in the list."))
            }

            Section {
                Toggle(samaeText("跳过时钟（保留实时秒针）", "Skip Clock (keep the live second hand)"),
                       isOn: $skipClock)
                    .accessibilityIdentifier("samae-icon-repo.skip-clock")
                Toggle(samaeText("跳过日历（保留实时日期）", "Skip Calendar (keep the live date)"),
                       isOn: $skipCalendar)
                    .accessibilityIdentifier("samae-icon-repo.skip-calendar")
            } header: {
                Text(samaeText("实时图标", "Live Icons"))
            } footer: {
                Text(samaeText(
                    "时钟与日历是实时图标，套主题会被定格。两个开关可分别控制：关掉某个开关后，该图标会跟随主题一起替换。",
                    "Clock and Calendar are live icons and a theme would freeze them. Each has its own switch: turn one off and that icon is themed along with the rest."))
            }

            Section {
                Button {
                    showFolderImport = true
                } label: {
                    Label(samaeText("从文件夹批量导入图标（按 Bundle ID 命名 PNG）",
                                    "Import Icons from a Folder (PNGs named by Bundle ID)"),
                          systemImage: "folder.badge.plus")
                }
                .disabled(busy || loading)
            } header: {
                Text(samaeText("本地文件夹导入", "Folder Import"))
            } footer: {
                Text(samaeText(
                    "选一个装满 PNG 的文件夹，文件名须为「Bundle ID.png」（如 com.apple.mobilesafari.png），可放在子文件夹里。导入后与在线主题走同一套应用流程：未安装的应用跳过，时钟与日历默认跳过。",
                    "Pick a folder of PNGs named \"Bundle ID.png\" (for example com.apple.mobilesafari.png); subfolders are scanned too. Imported icons use the same apply flow as online themes: apps that are not installed are skipped, and Clock and Calendar are skipped by default."))
            }

            if !saved.isEmpty {
                Section {
                    ForEach(saved, id: \.self) { url in
                        Button {
                            prepareSaved(url)
                        } label: {
                            Label(url.deletingPathExtension().lastPathComponent,
                                  systemImage: "arrow.down.doc")
                        }
                        .disabled(busy || loading)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            try? FileManager.default.removeItem(at: saved[index])
                        }
                        saved = SamaeIconThemeRepo.savedThemes()
                    }
                } header: {
                    Text(samaeText("已保存主题", "Saved Themes"))
                }
            }

            Section {
                if loading && entries.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(samaeText("正在加载主题列表…", "Loading themes…"))
                            .foregroundStyle(.secondary)
                    }
                } else if entries.isEmpty {
                    Text(samaeText("点「加载主题源」查看在线主题。加载前不会联网。",
                                   "Tap Load Source to see online themes. Nothing is fetched before that."))
                        .foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    Button {
                        prepare(entry)
                    } label: {
                        HStack(spacing: 12) {
                            preview(entry)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let description = entry.description,
                                   !description.isEmpty {
                                    Text(description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                if let credit = entry.authorCredit {
                                    Text(samaeText("作者 \(credit)", "by \(credit)"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.down.circle")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || loading)
                    .accessibilityIdentifier("samae-icon-repo.entry.\(entry.name)")
                }
            } header: {
                Text(samaeText("在线主题", "Online Themes"))
            }

            Section {
                Button {
                    showTokenImport = true
                } label: {
                    Label(samaeText("粘贴 blobswap 令牌（随机包名证书应用主题时需要）",
                                    "Paste blobswap Token (needed to apply with a random-bundle certificate)"),
                          systemImage: "key")
                }
                if busy {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(samaeText("处理中…", "Working…"))
                            .foregroundStyle(.secondary)
                    }
                }
                if let status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("samae-icon-repo.status")
                }
            }
        }
        .navigationTitle(samaeText("在线图标主题", "Online Icon Themes"))
        .navigationBarTitleDisplayMode(.inline)
        .task { saved = SamaeIconThemeRepo.savedThemes() }
        .fileImporter(isPresented: $showFolderImport,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let folder = urls.first else { return }
            prepareFolder(folder)
        }
        .sheet(isPresented: $showTokenImport) {
            FacetTokenImportView().environmentObject(module)
        }
        .fullScreenCover(isPresented: $module.isRespringing) {
            NeoSpringView()
        }
        .alert(samaeText("应用这个图标主题？", "Apply this icon theme?"),
               isPresented: Binding(get: { pendingApply != nil },
                                    set: { if !$0 { pendingApply = nil } })) {
            Button(samaeText("应用", "Apply")) {
                if let pending = pendingApply { apply(pending) }
                pendingApply = nil
            }
            Button(samaeText("取消", "Cancel"), role: .cancel) {
                pendingApply = nil
            }
        } message: {
            Text(samaeText(
                "「\(pendingApply?.name ?? "")」含 \(pendingApply?.icons.count ?? 0) 个图标。只写入本机桌面上已有的应用，原布局先备份，可在自定义图标页一键恢复原状；也可以先把当前桌面存成整套预设再换。",
                "\"\(pendingApply?.name ?? "")\" holds \(pendingApply?.icons.count ?? 0) icons. Only apps on this home screen are written; the original layout is backed up first and restore-all lives on the custom-icon page. You can also save the current desktop as a preset first."))
        }
        .alert(samaeText("图标主题已应用", "Icon Theme Applied"),
               isPresented: $offerRespring) {
            Button(samaeText("刷新主屏幕", "Refresh SpringBoard")) {
                offerRespring = false
                module.respring()
            }
            Button(samaeText("稍后", "Later"), role: .cancel) {
                offerRespring = false
            }
        } message: {
            Text(status ?? "")
        }
    }

    @ViewBuilder
    private func preview(_ entry: SamaeIconThemeEntry) -> some View {
        let url = entry.preview.flatMap { previewPath in
            baseURL.flatMap {
                SamaeIconThemeRepo.absoluteURL(previewPath, base: $0)
            }
        }
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "paintpalette")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Image(systemName: "paintpalette")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func load() async {
        loading = true
        status = nil
        let raw = sourceURL
        do {
            let (list, base) = try await SamaeIconThemeRepo.fetchRepo(from: raw)
            entries = list
            baseURL = base
            customURL = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                == SamaeIconThemeRepo.defaultRepoURL ? "" : raw
            status = samaeText("已加载 \(list.count) 个在线主题。点一个下载并应用。",
                               "Loaded \(list.count) online themes. Tap one to download and apply.")
        } catch {
            status = samaeText("主题源加载失败：\(error.localizedDescription)",
                               "Loading the theme source failed: \(error.localizedDescription)")
        }
        loading = false
    }

    private func prepare(_ entry: SamaeIconThemeEntry) {
        guard let baseURL,
              let url = SamaeIconThemeRepo.absoluteURL(entry.url, base: baseURL)
        else {
            status = samaeText("这个主题的下载地址不是有效的 https，未下载。",
                               "This theme's download URL is not valid https; not downloaded.")
            return
        }
        guard !busy else { return }
        busy = true
        status = samaeText("正在下载「\(entry.name)」…",
                           "Downloading \"\(entry.name)\"…")
        Task {
            do {
                let downloaded = try await SamaeIconThemeRepo.downloadTheme(from: url)
                let savedURL = try SamaeIconThemeRepo.saveTheme(
                    downloaded, name: entry.name)
                try? FileManager.default.removeItem(at: downloaded)
                saved = SamaeIconThemeRepo.savedThemes()
                let icons = try await Task.detached(priority: .userInitiated) {
                    try SamaeIconThemeRepo.icons(fromZipAt: savedURL)
                }.value
                busy = false
                pendingApply = PendingTheme(name: entry.name, icons: icons)
            } catch {
                busy = false
                status = samaeText("主题准备失败，未应用：\(error.localizedDescription)",
                                   "Theme preparation failed; nothing applied: \(error.localizedDescription)")
            }
        }
    }

    private func prepareFolder(_ folder: URL) {
        guard !busy else { return }
        busy = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { () -> [SamaeImportedIcon] in
                    let scoped = folder.startAccessingSecurityScopedResource()
                    defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                    return try SamaeIconThemeRepo.icons(fromFolder: folder)
                }
            }.value
            busy = false
            switch result {
            case .success(let icons):
                pendingApply = PendingTheme(
                    name: folder.lastPathComponent, icons: icons)
            case .failure(let error):
                status = samaeText("文件夹导入失败，未应用：\(error.localizedDescription)",
                                   "Folder import failed; nothing applied: \(error.localizedDescription)")
            }
        }
    }

    private func prepareSaved(_ url: URL) {
        guard !busy else { return }
        busy = true
        status = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SamaeIconThemeRepo.icons(fromZipAt: url) }
            }.value
            busy = false
            switch result {
            case .success(let icons):
                pendingApply = PendingTheme(
                    name: url.deletingPathExtension().lastPathComponent,
                    icons: icons)
            case .failure(let error):
                status = samaeText("已保存主题读取失败：\(error.localizedDescription)",
                                   "Could not read the saved theme: \(error.localizedDescription)")
            }
        }
    }

    private func apply(_ pending: PendingTheme) {
        guard !busy else { return }
        busy = true
        status = samaeText("正在应用「\(pending.name)」并逐个回读校验…",
                           "Applying \"\(pending.name)\" with per-icon read-back…")
        let icons = pending.icons
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try SamaeIconThemeRepo.applyTheme(icons: icons) { line in
                        FacetLog.shared.append("[icon-repo] \(line)")
                    }
                }
            }.value
            busy = false
            switch result {
            case .success(let report):
                var message = samaeText(
                    "已应用 \(report.appliedCount) 个图标；未安装跳过 \(report.skippedNotInstalled) 个，时钟/日历跳过 \(report.skippedExcluded) 个。刷新主屏幕生效，原布局已备份可恢复。",
                    "Applied \(report.appliedCount) icons; skipped \(report.skippedNotInstalled) not installed and \(report.skippedExcluded) clock/calendar. Refresh SpringBoard to apply; the original layout is backed up.")
                if let failed = report.failedBundleID {
                    message += samaeText(
                        " 在 \(failed) 处写入失败已停下，前面已应用的保留，可恢复原状。先确认通道（通配/匹配证书或已贴令牌）再重试。",
                        " Stopped at a write failure on \(failed); earlier icons stay applied and restore-all still works. Check the channel (wildcard/matching certificate or pasted token) and retry.")
                }
                status = message
                if report.appliedCount > 0 { offerRespring = true }
            case .failure(let error):
                status = samaeText("应用失败，未当作成功：\(error.localizedDescription)",
                                   "Apply failed and is not reported as success: \(error.localizedDescription)")
            }
        }
    }
}
