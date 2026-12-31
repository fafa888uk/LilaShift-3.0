// SPDX-License-Identifier: GPL-3.0-only
//
//  InstalledWallpaperGalleryView.swift
//  Gallery of the wallpapers actually installed on the device
//  (line H, S-35): every PosterBoard descriptor gets a card;
//  opening one previews its Lock Screen / Home Screen
//  snapshots and the newest version's Original.heic and
//  portrait-layer_background.HEIC, and each image can be saved
//  to Photos or shared/downloaded as the original file. The
//  gallery is read-only — it never writes to the PosterBoard
//  container; reads run under the existing container lease.
//
import Photos
import SwiftUI
import UIKit

struct InstalledWallpaperGalleryView: View {
    @State private var entries: [InstalledWallpaperEntry]?
    @State private var loadError: String?
    @State private var busy = false

    var body: some View {
        List {
            if let loadError {
                Section {
                    Label(loadError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let entries {
                if entries.isEmpty {
                    Section {
                        Text(LilaCopy.localized(
                            "PosterBoard 里还没有已装的壁纸描述符。",
                            "No installed wallpaper descriptors in PosterBoard yet."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(entries) { entry in
                    NavigationLink {
                        InstalledWallpaperDetailView(entry: entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.folderName)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(LilaCopy.localized(
                                "\(entry.provider) · \(entry.fileCount) 个文件 · \(entry.assets.count) 张可预览图",
                                "\(entry.provider) · \(entry.fileCount) files · \(entry.assets.count) previewable image(s)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } else {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(LilaCopy.localized("正在读取已装壁纸…",
                                                "Reading installed wallpapers…"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button {
                    Task { await load() }
                } label: {
                    Label(LilaCopy.localized("重新读取", "Reload"),
                          systemImage: "arrow.clockwise")
                }
                .disabled(busy)
            } footer: {
                Text(LilaCopy.localized(
                    "这里浏览的是设备上全部已装壁纸（含系统与其它来源），只读不改；点开任意一项可预览快照与原图、存相册或分享原图文件。",
                    "This browses every wallpaper installed on the device (system and other sources), read-only. Open one to preview its snapshots and originals, save to Photos, or share the original file."))
            }
        }
        .navigationTitle(LilaCopy.localized("已装壁纸画廊", "Installed Wallpapers"))
        .task { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try InstalledWallpaperInventory.list() }
        }.value
        switch outcome {
        case .success(let list):
            entries = list
            loadError = nil
        case .failure(let error):
            loadError = error.localizedDescription
        }
    }
}

private struct InstalledWallpaperDetailView: View {
    let entry: InstalledWallpaperEntry
    @State private var images: [String: UIImage] = [:]
    @State private var status: String?

    var body: some View {
        List {
            Section {
                LabeledContent(LilaCopy.localized("提供方", "Provider"),
                               value: entry.provider)
                if let descriptorID = entry.descriptorID {
                    LabeledContent(LilaCopy.localized("描述符", "Descriptor"),
                                   value: descriptorID)
                }
                LabeledContent(LilaCopy.localized("文件数", "Files"),
                               value: "\(entry.fileCount)")
                LabeledContent(LilaCopy.localized("总大小", "Total size"),
                               value: ByteCountFormatter.string(
                                   fromByteCount: entry.byteCount, countStyle: .file))
            }
            if entry.assets.isEmpty {
                Section {
                    Text(LilaCopy.localized(
                        "这项壁纸里没有快照或原图文件可预览。",
                        "This wallpaper has no snapshot or original files to preview."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(entry.assets) { asset in
                Section {
                    if let image = images[asset.relativePath] {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 320)
                            .frame(maxWidth: .infinity)
                    } else {
                        Text(LilaCopy.localized(
                            "该格式（.atx 快照为系统纹理格式）无法直接预览，可分享原文件查看。",
                            "This format (the .atx snapshot is a system texture format) cannot be previewed directly; share the original file to inspect it."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Button {
                            Task { await saveToPhotos(asset) }
                        } label: {
                            Label(LilaCopy.localized("存相册", "Save to Photos"),
                                  systemImage: "photo.on.rectangle.angled")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        if let fileURL = exportedFile(for: asset) {
                            ShareLink(item: fileURL) {
                                Label(LilaCopy.localized("分享原图", "Share Original"),
                                      systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                } header: {
                    Text(LilaCopy.localized(asset.kind.titleZH, asset.kind.titleEN))
                } footer: {
                    Text(asset.relativePath)
                        .font(.caption.monospaced())
                }
            }
            if let status {
                Section {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(entry.folderName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadImages() }
    }

    private func loadImages() async {
        for asset in entry.assets {
            guard let data = try? await Task.detached(priority: .utility, operation: {
                try InstalledWallpaperInventory.assetData(entry: entry, asset: asset)
            }).value, let image = UIImage(data: data) else { continue }
            images[asset.relativePath] = image
        }
    }

    /// Copies the asset to a shareable temp file (the container
    /// path itself is not shareable). Cached per asset name.
    private func exportedFile(for asset: InstalledWallpaperAsset) -> URL? {
        let name = asset.relativePath.replacingOccurrences(of: "/", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("installed-wallpaper-" + name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = try? InstalledWallpaperInventory.assetData(
            entry: entry, asset: asset) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }

    private func saveToPhotos(_ asset: InstalledWallpaperAsset) async {
        guard let data = try? InstalledWallpaperInventory.assetData(
                entry: entry, asset: asset),
              let image = UIImage(data: data) else {
            status = LilaCopy.localized(
                "这张图无法解码为照片，未存入相册；可用「分享原图」保存原文件。",
                "This image cannot be decoded as a photo and was not saved; use Share Original to keep the file.")
            return
        }
        let granted = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard granted == .authorized || granted == .limited else {
            status = LilaCopy.localized(
                "没有相册写入权限，未保存。请在系统设置里允许添加照片。",
                "Photos add permission was not granted; nothing saved. Allow adding photos in Settings.")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            status = LilaCopy.localized("已存入相册。", "Saved to Photos.")
        } catch {
            status = error.localizedDescription
        }
    }
}
