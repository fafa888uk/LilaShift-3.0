// SPDX-License-Identifier: GPL-3.0-only
//
//  PosterBoardView.swift
//  Page for the system wallpaper store (checklist item 167):
//  probe the PosterBoard container, import .tendies packs,
//  generate a video wallpaper, list / remove what was installed
//  and restore the store to its pre-LilaShift state. All work
//  runs off the main thread under a page deadline; failures are
//  reported as-is, never as success.
//

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct PosterBoardView: View {
    @State private var status: PosterBoardStatus?
    @State private var probeError: String?
    @State private var busy = false
    @State private var busyTitle = ""
    @State private var log: [String] = []
    @State private var message: String?
    @State private var showPackImport = false
    @State private var videoItem: PhotosPickerItem?
    @State private var showVideoPicker = false
    @State private var pendingRestoreAll = false

    private var tendiesType: UTType {
        UTType(filenameExtension: "tendies") ?? .data
    }

    var body: some View {
        List {
            Section {
                if let status {
                    LabeledContent(LilaCopy.localized("壁纸容器", "Wallpaper container"),
                                   value: status.containerFound
                                       ? LilaCopy.localized("已找到", "Found")
                                       : LilaCopy.localized("未找到", "Not found"))
                    if let provider = status.collectionsProvider {
                        LabeledContent(LilaCopy.localized("收藏类写入目标（单一）", "Collections target (single)"),
                                       value: provider == PosterBoardStore.collectionsLegacy
                                           ? LilaCopy.localized("系统收藏（旧）", "System Collections (legacy)")
                                           : LilaCopy.localized("系统收藏（新）", "System Collections (modern)"))
                    }
                    ForEach(status.descriptorCounts.sorted(by: { $0.key < $1.key }), id: \.key) { ext, count in
                        LabeledContent(shortProviderName(ext), value: "\(count)")
                    }
                } else if let probeError {
                    Label(probeError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(LilaCopy.localized("正在探测壁纸容器…", "Probing the wallpaper container…"))
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    Task { await probe() }
                } label: {
                    Label(LilaCopy.localized("重新探测", "Probe Again"), systemImage: "magnifyingglass")
                }
                .disabled(busy)
            } header: {
                Text(LilaCopy.localized("状态", "Status"))
            } footer: {
                Text(LilaCopy.localized(
                    "收藏类壁纸只写入当前活跃的单一提供方：同时写新旧两个提供方会让系统壁纸库加载崩溃，紫序内部有守卫拦截双写。",
                    "Collections wallpapers are written to the single active provider only: writing both the legacy and the modern provider makes the system wallpaper store trap on load, and an internal guard blocks any double write."))
            }

            Section {
                Button {
                    showPackImport = true
                } label: {
                    Label(LilaCopy.localized("导入 .tendies 壁纸包", "Import .tendies Pack"),
                          systemImage: "square.and.arrow.down")
                }
                .disabled(busy)
                Button {
                    showVideoPicker = true
                } label: {
                    Label(LilaCopy.localized("用短视频生成视频壁纸（12 秒内）", "Make a Video Wallpaper (up to 12 s)"),
                          systemImage: "film")
                }
                .disabled(busy)
            } header: {
                Text(LilaCopy.localized("添加壁纸", "Add Wallpaper"))
            }

            if let status, !status.installed.isEmpty {
                Section {
                    ForEach(status.installed) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).lineLimit(1)
                                Text(item.date, style: .date)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                Task { await remove(item) }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                        }
                    }
                } header: {
                    Text(LilaCopy.localized("紫序已安装（\(status.installed.count)）",
                                             "Installed by LilaShift (\(status.installed.count))"))
                }
            }

            Section {
                Button(role: .destructive) {
                    pendingRestoreAll = true
                } label: {
                    Label(LilaCopy.localized("恢复默认（移除紫序安装的全部壁纸）",
                                             "Restore Defaults (remove everything LilaShift installed)"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(busy || (status?.installed.isEmpty ?? true))
            } footer: {
                Text(LilaCopy.localized(
                    "只移除紫序安装的描述文件；安装前已存在的系统与自建壁纸不动，恢复后会逐项核对基线清单。",
                    "Only descriptors LilaShift installed are removed; wallpapers that existed before (system or your own) are untouched, and the baseline list is verified afterwards."))
            }
        }
        .navigationTitle(LilaCopy.localized("系统壁纸库", "System Wallpaper Store"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await probe() }
        .fileImporter(isPresented: $showPackImport,
                      allowedContentTypes: [tendiesType, .zip],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task { await importPacks(urls) }
        }
        .photosPicker(isPresented: $showVideoPicker, selection: $videoItem, matching: .videos)
        .onChange(of: videoItem) { item in
            guard let item else { return }
            videoItem = nil
            Task { await importVideo(item) }
        }
        .alert(LilaCopy.localized("恢复默认？", "Restore defaults?"),
               isPresented: $pendingRestoreAll) {
            Button(LilaCopy.localized("恢复", "Restore"), role: .destructive) {
                Task { await restoreAll() }
            }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized("紫序安装的壁纸会被全部移除，系统原有壁纸保留。",
                                     "Every wallpaper LilaShift installed will be removed; system wallpapers stay."))
        }
        .overlay { if busy { BusyOverlay(title: busyTitle, log: log) } }
        .animation(.easeInOut(duration: 0.18), value: busy)
        .alert(LilaCopy.localized("系统壁纸库", "System Wallpaper Store"),
               isPresented: Binding(get: { message != nil },
                                    set: { if !$0 { message = nil } })) {
            Button(LilaCopy.localized("好", "OK")) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func shortProviderName(_ ext: String) -> String {
        switch ext {
        case PosterBoardStore.collectionsLegacy:
            return LilaCopy.localized("收藏（旧）描述文件", "Collections (legacy) descriptors")
        case PosterBoardStore.collectionsModern:
            return LilaCopy.localized("收藏（新）描述文件", "Collections (modern) descriptors")
        case PosterBoardStore.photosProvider:
            return LilaCopy.localized("照片描述文件", "Photos descriptors")
        case PosterBoardStore.mercuryProvider:
            return LilaCopy.localized("天文描述文件", "Astronomy descriptors")
        default:
            return ext
        }
    }

    private func probe() async {
        guard !busy else { return }
        let result = await WorkDeadline.run(stage: "probe", seconds: 30) {
            try PosterBoardStore.status()
        }
        switch result {
        case .success(let value):
            status = value
            probeError = nil
        case .failure(let error):
            status = nil
            probeError = error.localizedDescription
        }
    }

    private func run(_ title: String, seconds: TimeInterval = 60,
                     _ body: @escaping () throws -> String) async {
        guard !busy else { return }
        busy = true
        busyTitle = title
        log = []
        let collector = LineCollector(tag: "poster")
        let result: Result<String, Error> = await WorkDeadline.runResult(stage: title, seconds: seconds) {
            do { return .success(try body()) } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let text):
            message = text
        case .failure(let error):
            message = error.localizedDescription
        }
        await probe()
    }

    private func importPacks(_ urls: [URL]) async {
        await run(LilaCopy.localized("正在导入壁纸包…", "Importing wallpaper packs…"), seconds: 120) {
            var copies: [URL] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let copy = FileManager.default.temporaryDirectory
                    .appendingPathComponent("poster-import-\(UUID().uuidString)")
                    .appendingPathExtension(url.pathExtension.isEmpty ? "tendies" : url.pathExtension)
                try FileManager.default.copyItem(at: url, to: copy)
                copies.append(copy)
            }
            defer { copies.forEach { try? FileManager.default.removeItem(at: $0) } }
            let written = try PosterBoardStore.apply(packs: copies)
            return LilaCopy.localized(
                "已写入 \(written) 个壁纸描述文件。到系统锁屏编辑里即可看到新壁纸；没出现就重启一次再看。",
                "Wrote \(written) wallpaper descriptor(s). Open the system Lock Screen editor to see them; reboot once if they do not appear.")
        }
    }

    private func importVideo(_ item: PhotosPickerItem) async {
        guard !busy else { return }
        busy = true
        busyTitle = LilaCopy.localized("正在生成视频壁纸…", "Building the video wallpaper…")
        log = []
        do {
            guard let movie = try await item.loadTransferable(type: VideoTransfer.self) else {
                throw PosterBoardError.zh("视频读取失败，未生成壁纸。", "The video could not be read; no wallpaper was built.")
            }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            let collector = LineCollector(tag: "poster")
            let id = try await PosterBoardStore.importVideo(
                from: movie.url,
                label: LilaCopy.localized("视频壁纸", "Video wallpaper"),
                log: { collector.add($0) })
            log = collector.snapshot
            message = LilaCopy.localized(
                "视频壁纸已安装（\(id.prefix(8))…）。到系统锁屏编辑里选择它即可；没出现就重启一次再看。",
                "Video wallpaper installed (\(id.prefix(8))…). Pick it in the system Lock Screen editor; reboot once if it does not appear.")
        } catch {
            message = error.localizedDescription
        }
        busy = false
        await probe()
    }

    private func remove(_ item: PosterBoardInstalled) async {
        await run(LilaCopy.localized("正在移除…", "Removing…")) {
            try PosterBoardStore.remove(item)
            return LilaCopy.localized("已移除「\(item.name)」并回读确认。",
                                       "Removed \"\(item.name)\" and verified by read-back.")
        }
    }

    private func restoreAll() async {
        await run(LilaCopy.localized("正在恢复默认…", "Restoring defaults…")) {
            let result = try PosterBoardStore.restoreAll()
            if !result.failedDeletions.isEmpty {
                return LilaCopy.localized(
                    "以下描述文件删除后回读仍在，未能移除：\(result.failedDeletions.joined(separator: "、"))。它们仍留在追踪清单里，可以重试。",
                    "These descriptors are still present after deletion and could not be removed: \(result.failedDeletions.joined(separator: ", ")). They remain in the tracking list; you can retry.")
            }
            if result.missingBaseline.isEmpty {
                return LilaCopy.localized("已移除紫序安装的全部壁纸并逐项回读确认，安装前已存在的描述文件逐项核对无缺失。",
                                           "Removed everything LilaShift installed, each verified by read-back; every pre-existing descriptor was verified present.")
            }
            return LilaCopy.localized(
                "已移除紫序安装的全部壁纸；但基线核对发现 \(result.missingBaseline.count) 个原有描述文件当前不存在（可能已被系统或其他工具清理）：\(result.missingBaseline.joined(separator: "、"))",
                "Removed everything LilaShift installed; the baseline check found \(result.missingBaseline.count) pre-existing descriptor(s) currently missing (possibly cleared by the system or another tool): \(result.missingBaseline.joined(separator: ", "))")
        }
    }
}

/// Security-scoped copy of a picked video into the app temp
/// folder so the store can read it after the picker closes.
private struct VideoTransfer: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { transfer in
            SentTransferredFile(transfer.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("poster-video-\(UUID().uuidString)")
                .appendingPathExtension(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}
