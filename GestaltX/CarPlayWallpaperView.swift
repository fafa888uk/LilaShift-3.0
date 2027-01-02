// SPDX-License-Identifier: GPL-3.0-only
//
//  CarPlayWallpaperView.swift
//  CarPlay 壁纸页面：枚举缓存、深浅色分别选照片替换、原图一键
//  恢复、清缓存强警告二次确认。逻辑在 CarPlayWallpaper.swift；
//  致谢与许可证见该文件头与 THIRD_PARTY_NOTICES.md。
//

import Combine
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class CarPlayWallpaperModel: ObservableObject {
    @Published var entries: [CarPlayCacheEntry] = []
    @Published var cacheMissing = false
    @Published var containerMissing = false
    @Published var errorText: String?
    @Published var needsToken = false
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var alertMessage: String?
    @Published var loaded = false

    /// Handle for the in-flight page work (60000017): the busy
    /// overlay's cancel button and page exit both go through
    /// `cancelActiveWork()`. Before this existed the model
    /// awaited a detached task with no handle, no deadline and
    /// no cancellation, and one stalled channel call parked the
    /// page on the spinner forever (60000016 device report).
    private var activeTask: Task<Void, Never>?

    func startRefresh() {
        guard !busy else { return }
        activeTask = Task { await refresh() }
    }

    func cancelActiveWork() {
        activeTask?.cancel()
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        busyTitle = LilaCopy.localized("正在读取 CarPlay 壁纸缓存…",
                                      "Reading the CarPlay wallpaper cache…")
        defer { busy = false }
        // Overall deadline (60000017): 30 seconds for a refresh,
        // on top of the per-call channel timeouts.
        let result: Result<CarPlayScanResult, Error> =
            await WorkDeadline.run(
                stage: LilaCopy.localized("读取 CarPlay 壁纸缓存",
                                          "Reading the CarPlay wallpaper cache"),
                seconds: 30) {
                try CarPlayWallpaperStore.scan()
            }
        // Cancelled while waiting: do not publish a stale
        // result or the timeout error over it — but still mark
        // the page loaded, or it would sit on the inert spinner
        // row with no work running.
        guard !Task.isCancelled else { loaded = true; return }
        loaded = true
        switch result {
        case .success(let scan):
            entries = scan.entries
            cacheMissing = scan.cacheMissing
            containerMissing = scan.containerMissing
            errorText = nil
            needsToken = false
        case .failure(let error):
            errorText = error.localizedDescription
            needsToken = (error as? CarPlayWallpaperError).map {
                if case .tokenNeeded = $0 { return true }
                return false
            } ?? false
        }
    }

    private func run(_ title: String, _ work: @escaping @Sendable () throws -> String) async {
        guard !busy else { return }
        busy = true
        busyTitle = title
        // Same deadline discipline as refresh (60000017), with a
        // longer budget for writes. Cancellation reaches the
        // worker because the starters below own the task this
        // runs in and WorkDeadline forwards cancellation.
        let result: Result<String, Error> =
            await WorkDeadline.run(stage: title, seconds: 60, work)
        busy = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let message): alertMessage = message
        case .failure(let error): alertMessage = error.localizedDescription
        }
        await refresh()
    }

    // Starters: the model owns the task handle so the busy
    // overlay's cancel button can reach the work (60000017).
    func startReplace(_ targets: [CarPlayCacheEntry], photoData: Data) {
        activeTask = Task { await replace(targets, photoData: photoData) }
    }

    func startRestore(_ entry: CarPlayCacheEntry) {
        activeTask = Task { await restore(entry) }
    }

    func startRestoreAll() {
        activeTask = Task { await restoreAll() }
    }

    func startClearCache() {
        activeTask = Task { await clearCache() }
    }

    func replace(_ targets: [CarPlayCacheEntry], photoData: Data) async {
        let names = targets.map { "\($0.color) \($0.appearance.title)" }
            .joined(separator: "、")
        await run(LilaCopy.localized("正在写入 \(names)…", "Writing \(names)…")) {
            for target in targets {
                try CarPlayWallpaperStore.replace(entry: target, photoData: photoData)
            }
            return LilaCopy.localized(
                "已替换 \(names)，写后回读校验通过。重新连接车机，在 CarPlay 设置→壁纸选中对应图案即可看到；若车机仍显示旧图，断开重连一次。",
                "Replaced \(names); read-back verification passed. Reconnect to the car and pick the matching pattern in CarPlay Settings → Wallpaper; if the old image still shows, disconnect and reconnect once.")
        }
    }

    func restore(_ entry: CarPlayCacheEntry) async {
        await run(LilaCopy.localized("正在恢复原图…", "Restoring the original…")) {
            try CarPlayWallpaperStore.restore(entry: entry)
            return LilaCopy.localized(
                "已恢复 \(entry.color) \(entry.appearance.title) 原图，回读校验通过。重新连接车机后生效。",
                "Restored the original \(entry.color) \(entry.appearance.title) wallpaper; read-back verification passed. Reconnect to the car to apply.")
        }
    }

    func restoreAll() async {
        let current = entries
        await run(LilaCopy.localized("正在恢复全部原图…", "Restoring all originals…")) {
            let result = CarPlayWallpaperStore.restoreAll(entries: current)
            var message = LilaCopy.localized(
                "已恢复 \(result.restored) 张原图，回读校验通过。重新连接车机后生效。",
                "Restored \(result.restored) original wallpaper(s); read-back verification passed. Reconnect to the car to apply.")
            if !result.failures.isEmpty {
                message += "\n" + LilaCopy.localized(
                    "另有 \(result.failures.count) 张恢复失败：\(result.failures[0])",
                    "\(result.failures.count) failed to restore: \(result.failures[0])")
            }
            return message
        }
    }

    func clearCache() async {
        let current = entries
        await run(LilaCopy.localized("正在清除缓存…", "Clearing the cache…")) {
            let count = try CarPlayWallpaperStore.clearCache(entries: current)
            return LilaCopy.localized(
                "已清除 \(count) 个壁纸缓存文件与全部原图备份。重新连接车机，在 CarPlay 设置→壁纸切换图案可让系统重新生成缓存。",
                "Cleared \(count) wallpaper cache file(s) and all original backups. Reconnect to the car and switch patterns in CarPlay Settings → Wallpaper to regenerate the cache.")
        }
    }
}

struct CarPlayWallpaperView: View {
    @EnvironmentObject private var module: FacetModuleModel
    @StateObject private var model = CarPlayWallpaperModel()
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false
    /// 本次选照片要写入的目标（单张，或同色深浅两张）。
    @State private var pendingTargets: [CarPlayCacheEntry] = []
    @State private var pendingRestore: CarPlayCacheEntry?
    @State private var confirmRestoreAll = false
    @State private var confirmClearStep1 = false
    @State private var confirmClearStep2 = false
    @State private var showTokenImport = false

    private var colors: [String] {
        var seen: [String] = []
        for entry in model.entries where !seen.contains(entry.color) {
            seen.append(entry.color)
        }
        return seen
    }

    var body: some View {
        List {
            if let errorText = model.errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    if model.needsToken {
                        Button(LilaCopy.localized("粘贴导入 令牌",
                                                  "Paste a token")) {
                            showTokenImport = true
                        }
                        .accessibilityIdentifier("carplay-import-token")
                    }
                    Button(LilaCopy.localized("重新读取", "Read again")) {
                        model.startRefresh()
                    }
                }
            } else if model.loaded, model.entries.isEmpty {
                guideSection
            } else if !model.entries.isEmpty {
                introSection
                ForEach(colors, id: \.self) { color in
                    colorSection(color)
                }
                maintenanceSection
            } else {
                Section {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
            }
            creditSection
        }
        .navigationTitle(LilaCopy.localized("CarPlay 壁纸", "CarPlay Wallpaper"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.startRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.busy)
                .accessibilityIdentifier("carplay-refresh")
            }
        }
        .task {
            if !model.loaded { model.startRefresh() }
        }
        .onDisappear { model.cancelActiveWork() }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            let targets = pendingTargets
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   !targets.isEmpty {
                    model.startReplace(targets, photoData: data)
                }
                pickerItem = nil
                pendingTargets = []
            }
        }
        .sheet(isPresented: $showTokenImport) {
            FacetTokenImportView()
                .environmentObject(module)
        }
        .alert(LilaCopy.localized("恢复原图？", "Restore the original?"),
               isPresented: Binding(
                   get: { pendingRestore != nil },
                   set: { if !$0 { pendingRestore = nil } })) {
            Button(LilaCopy.localized("恢复", "Restore"), role: .destructive) {
                if let entry = pendingRestore {
                    pendingRestore = nil
                    model.startRestore(entry)
                }
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {
                pendingRestore = nil
            }
        } message: {
            if let entry = pendingRestore {
                Text("\(entry.color) \(entry.appearance.title) · \(entry.fileName)")
            }
        }
        .confirmationDialog(
            LilaCopy.localized("恢复全部原图？", "Restore all originals?"),
            isPresented: $confirmRestoreAll, titleVisibility: .visible) {
            Button(LilaCopy.localized("全部恢复", "Restore all"), role: .destructive) {
                model.startRestoreAll()
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized(
                "所有已替换的深浅色壁纸都会写回首次读取时备份的原图。",
                "Every replaced Light and Dark wallpaper is written back from its first-read backup."))
        }
        // 清缓存破坏性操作：强警告 + 两步确认，缺一不可。
        .confirmationDialog(
            LilaCopy.localized("清除 CarPlay 壁纸缓存？", "Clear the CarPlay wallpaper cache?"),
            isPresented: $confirmClearStep1, titleVisibility: .visible) {
            Button(LilaCopy.localized("我知道后果，继续", "I understand, continue"),
                   role: .destructive) {
                confirmClearStep2 = true
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized(
                "警告：将永久删除全部壁纸缓存文件和原图备份，不可撤销。删除后必须重新连接车机，在 CarPlay 设置→壁纸逐个切换图案，系统才会重新生成缓存；已替换的照片壁纸会一并消失。",
                "Warning: this permanently deletes every wallpaper cache file and all original backups. It cannot be undone. Afterwards you must reconnect to the car and switch through patterns in CarPlay Settings → Wallpaper to regenerate the cache; replaced photo wallpapers disappear too."))
        }
        .alert(LilaCopy.localized("最后确认：真的清除？", "Final confirmation: really clear?"),
               isPresented: $confirmClearStep2) {
            Button(LilaCopy.localized("永久清除", "Delete permanently"), role: .destructive) {
                model.startClearCache()
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized(
                "缓存与原图备份将一起删除，没有恢复入口。",
                "Cache files and original backups are deleted together, with no way back."))
        }
        .alert(LilaCopy.localized("CarPlay 壁纸", "CarPlay Wallpaper"),
               isPresented: Binding(
                   get: { model.alertMessage != nil },
                   set: { if !$0 { model.alertMessage = nil } })) {
            Button(LilaCopy.localized("刷新主屏幕", "Refresh SpringBoard")) {
                model.alertMessage = nil
                module.respring()
            }
            Button(LilaCopy.localized("知道了", "OK"), role: .cancel) {
                model.alertMessage = nil
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .overlay {
            if model.busy { BusyOverlay(title: model.busyTitle, log: [], onCancel: { model.cancelActiveWork() }) }
        }
    }

    // MARK: - Sections

    private var guideSection: some View {
        Section {
            Label(LilaCopy.localized("还没找到 CarPlay 壁纸缓存", "No CarPlay wallpaper cache found yet"),
                  systemImage: "car.fill")
                .font(.headline)
            Text(LilaCopy.localized(
                "先把 iPhone 连接到车机，在车机 CarPlay 的「设置 → 壁纸」里逐个切换带图案的壁纸，让系统把缓存生成到手机上；然后回到这里点右上角刷新。没连过车机、或没切换过图案时，这里是空的，这是正常现象。",
                "Connect your iPhone to the car first, then switch through the patterned wallpapers in CarPlay Settings → Wallpaper so the system generates the cache on the phone. Come back here and tap refresh. An empty list before ever connecting, or before switching patterns, is expected."))
                .font(.callout)
                .foregroundStyle(.secondary)
            Button(LilaCopy.localized("我已切换过，重新读取", "I switched patterns; read again")) {
                model.startRefresh()
            }
            .accessibilityIdentifier("carplay-guide-refresh")
        }
    }

    private var introSection: some View {
        Section {
            Text(LilaCopy.localized(
                "共 \(model.entries.count) 个缓存。深色与浅色分别替换：点每张下面的「换照片」单独换，或用「同色深浅一起换」一次写入两张。原图在首次读取时已备份，可随时一键恢复。照片会按缓存原始尺寸居中裁剪。",
                "\(model.entries.count) cache file(s). Light and Dark are replaced separately: use Change Photo under each one, or apply one photo to both. Originals were backed up on first read and can be restored anytime. Photos are center-cropped to the cache's native size."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func colorSection(_ color: String) -> some View {
        let pair = model.entries.filter { $0.color == color }
        return Section {
            ForEach(pair) { entry in
                entryRow(entry)
            }
            if pair.count == 2, pair.allSatisfy(\.isSupported) {
                Button {
                    pendingTargets = pair
                    showPicker = true
                } label: {
                    Label(LilaCopy.localized("同色深浅一起换", "Apply one photo to both"),
                          systemImage: "photo.on.rectangle")
                }
                .disabled(model.busy)
                .accessibilityIdentifier("carplay-replace-pair.\(color)")
            }
        } header: {
            Text(color)
        }
    }

    private func entryRow(_ entry: CarPlayCacheEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                thumbnail(entry)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.appearance.title)
                            .font(.headline)
                        if entry.isReplaced {
                            Text(LilaCopy.localized("已替换", "Replaced"))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                    }
                    Text(entry.fileName)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let width = entry.width, let height = entry.height {
                        Text("\(width)×\(height) · "
                            + ByteCountFormatter.string(
                                fromByteCount: Int64(entry.byteCount), countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label(LilaCopy.localized("格式不可识别，不可覆写",
                                                  "Unrecognized format; cannot overwrite"),
                              systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                Button {
                    pendingTargets = [entry]
                    showPicker = true
                } label: {
                    Label(LilaCopy.localized("换照片", "Change Photo"), systemImage: "photo")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || !entry.isSupported)
                .accessibilityIdentifier("carplay-replace.\(entry.fileName)")
                if entry.hasBackup && entry.isReplaced {
                    Button {
                        pendingRestore = entry
                    } label: {
                        Label(LilaCopy.localized("恢复原图", "Restore Original"),
                              systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.busy)
                    .accessibilityIdentifier("carplay-restore.\(entry.fileName)")
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func thumbnail(_ entry: CarPlayCacheEntry) -> some View {
        if let data = entry.thumbnailPNG, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 96, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
                .frame(width: 96, height: 64)
                .overlay {
                    Image(systemName: "car.fill")
                        .foregroundStyle(.secondary)
                }
        }
    }

    private var maintenanceSection: some View {
        Section {
            if model.entries.contains(where: { $0.hasBackup && $0.isReplaced }) {
                Button {
                    confirmRestoreAll = true
                } label: {
                    Label(LilaCopy.localized("全部恢复原图", "Restore All Originals"),
                          systemImage: "arrow.counterclockwise.circle")
                }
                .disabled(model.busy)
                .accessibilityIdentifier("carplay-restore-all")
            }
            Button(role: .destructive) {
                confirmClearStep1 = true
            } label: {
                Label(LilaCopy.localized("清除壁纸缓存与备份", "Clear Cache and Backups"),
                      systemImage: "trash")
            }
            .disabled(model.busy)
            .accessibilityIdentifier("carplay-clear-cache")
        } header: {
            Text(LilaCopy.localized("维护", "Maintenance"))
        } footer: {
            Text(LilaCopy.localized(
                "系统可能会自动清理未使用的壁纸缓存；缓存被清掉后，重新连接车机切换图案即可重新生成，已替换的需要重新换一次。",
                "The system may clean up unused wallpaper caches. If that happens, reconnect and switch patterns to regenerate them, then re-apply your photos."))
        }
    }

    private var creditSection: some View {
        Section {
            Text(LilaCopy.localized(
                "本模块为独立实现，不含第三方代码与图片。替换只写 CarPlay 壁纸缓存白名单内的文件，写前备份、写后回读校验。",
                "This module is an independent implementation with no third-party code or images. Writes stay inside the CarPlay wallpaper cache whitelist, with backup before and read-back verification after."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
