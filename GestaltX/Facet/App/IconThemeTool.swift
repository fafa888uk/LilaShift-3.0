// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeTool.swift
//  Custom app icons via WebClips + automatic in-place swap in IconState.plist.
//

import SwiftUI
import ImageIO
import PhotosUI
import UIKit

struct IconThemeTool: View {
    @EnvironmentObject private var model: IconThemeModel
    @EnvironmentObject private var app: FacetModuleModel
    @State private var iconImages: [UUID: UIImage] = [:]
    @State private var showEditor = false
    @State private var confirmRestoreAll = false

    var body: some View {
        List {
            Section {
                Button {
                    showEditor = true
                } label: {
                    Label(L("Add Custom Icon"), systemImage: "plus.app")
                }
                .disabled(model.busy)
            }

            IconBatchImportSection()

            WebClipPostProcessSection()

            if !model.records.isEmpty {
                Section(LilaCopy.localized("桌面预览", "Home screen preview")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))]) {
                        ForEach(model.records) { item in
                            VStack {
                                let data = iconImages[item.id]
                                IconThumb(image: data)
                                Text(data == nil ? LilaCopy.localized("缺少图标","Missing icon") : item.title)
                                    .font(.caption).lineLimit(2)
                            }
                        }
                    }
                }
                Section(L("Themed Icons")) {
                    ForEach(model.records) { rec in
                        HStack(spacing: 12) {
                            IconThumb(image: iconImages[rec.id])
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.title)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Text(rec.bundleID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if rec.pendingCleanup == true {
                                    Text(LilaCopy.localized(
                                        "待清理：原图标已恢复，长按主屏幕自定义图标可删除残留",
                                        "Pending cleanup: original restored; long-press the Home Screen icon to delete the leftover"))
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 8)
                            Button(rec.pendingCleanup == true
                                   ? LilaCopy.localized("重试清理", "Retry Cleanup")
                                   : L("Restore"), role: .destructive) {
                                Task { await model.restore(rec) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.busy)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            if model.hasLayoutBackup || !model.records.isEmpty {
                Section {
                    Button(role: .destructive) {
                        confirmRestoreAll = true
                    } label: {
                        Label(L("Restore All & Original Layout"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(model.busy)
                }
            }
        }
        .navigationTitle(L("Custom App Icons"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.refreshApps() }
        .task(id: model.records) {
            let rows = model.records
            let images = await Task.detached(priority: .utility) {
                var values: [UUID: UIImage] = [:]
                for record in rows.prefix(256) {
                    if let data = IconThemeStore.shared.thumbnailData(for: record),
                       let src = CGImageSourceCreateWithData(data as CFData, nil),
                       let image = LiveResource.thumbnail(src, edge: 132) {
                        values[record.id] = UIImage(cgImage: image)
                    }
                }
                return values
            }.value
            if !Task.isCancelled { iconImages = images }
        }
        .sheet(isPresented: $showEditor) {
            IconThemeEditorSheet(homeApps: model.homeApps) { bundleID, title, png, hideOriginal in
                Task { await model.apply(bundleID: bundleID, title: title, iconPNG: png, hideOriginal: hideOriginal) }
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil; model.offerRespring = false } }
        )) {
            if model.offerRespring {
                Button(L("Refresh SpringBoard")) {
                    model.alertMessage = nil
                    model.offerRespring = false
                    app.respring()
                }
                Button(L("Later"), role: .cancel) {
                    model.alertMessage = nil
                    model.offerRespring = false
                }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .background(
            Color.clear.alert(L("Restore all custom icons?"), isPresented: $confirmRestoreAll) {
                Button(L("Restore"), role: .destructive) {
                    Task { await model.restoreAll() }
                }
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                Text(L("This removes all custom-icon WebClips and restores the Home Screen layout saved before the first custom icon was applied. Apps installed or rearranged since then will move back to that earlier layout."))
            }
        )
    }
}

private struct IconThumb: View {
    let image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "app").foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Editor & Interactive Square Crop

private struct IconThemeEditorSheet: View {
    let homeApps: [HomeScreenApp]
    let onApply: (String, String, Data, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var bundleID = ""
    @State private var title = ""
    @State private var hideOriginal = true
    @State private var showAppPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var normalized: UIImage?
    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var viewportSize: CGSize = .zero
    @State private var isInteracting = false
    @State private var rendering = false
    @State private var pickError: String?

    private let minZoom: CGFloat = 1.0
    private let maxZoom: CGFloat = 5.0

    private var canApply: Bool {
        !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        normalized != nil && !rendering
    }

    var body: some View {
        NavigationStack {
            List {
                if let pickError {
                    Section {
                        Label(pickError, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
                Section(L("Target App")) {
                    if !homeApps.isEmpty {
                        Button {
                            showAppPicker = true
                        } label: {
                            Label(L("Choose from Home Screen"), systemImage: "square.grid.2x2")
                        }
                    }
                    TextField(L("Bundle ID (e.g. com.tencent.xin)"), text: $bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline.monospaced())
                    TextField(L("Display Name"), text: $title)
                }

                Section {
                    LibraryPickerButton(kind: .icon) { item in
                            guard let data = item.file, let image = UIImage(data: data) else {
                                pickError = LilaCopy.localized("选图失败：资源库素材读取不到或不是有效图片。", "Photo pick failed: the library item could not be read or is not a valid image.")
                                return
                            }
                            pickError = nil
                            normalized = image
                            zoom = 1
                            lastZoom = 1
                            offset = .zero
                            lastOffset = .zero
                        }
                    if let img = normalized {
                        HStack {
                            Spacer()
                            GeometryReader { geo in
                                let vp = geo.size
                                ZStack {
                                    Color(uiColor: .secondarySystemBackground)
                                    let base = max(vp.width / img.size.width, vp.height / img.size.height)
                                    let w = img.size.width * base * zoom
                                    let h = img.size.height * base * zoom
                                    Image(uiImage: img)
                                        .resizable()
                                        .frame(width: w, height: h)
                                        .offset(offset)
                                }
                                .frame(width: vp.width, height: vp.height)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: vp.width * 0.225, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: vp.width * 0.225, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(isInteracting ? 0.35 : 0.12), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            isInteracting = true
                                            let candidate = CGSize(
                                                width: lastOffset.width + value.translation.width,
                                                height: lastOffset.height + value.translation.height
                                            )
                                            offset = clampedOffset(candidate, zoom: zoom, viewport: vp)
                                        }
                                        .onEnded { _ in
                                            lastOffset = offset
                                            isInteracting = false
                                        }
                                )
                                .simultaneousGesture(
                                    MagnificationGesture()
                                        .onChanged { value in
                                            isInteracting = true
                                            let nextZoom = min(maxZoom, max(minZoom, lastZoom * value))
                                            zoom = nextZoom
                                            offset = clampedOffset(offset, zoom: nextZoom, viewport: vp)
                                        }
                                        .onEnded { _ in
                                            lastZoom = zoom
                                            lastOffset = offset
                                            isInteracting = false
                                        }
                                )
                                .onAppear { viewportSize = vp }
                                .onChange(of: vp) { newSize in
                                    viewportSize = newSize
                                    offset = clampedOffset(offset, zoom: zoom, viewport: newSize)
                                    lastOffset = offset
                                }
                            }
                            .frame(width: 180, height: 180)
                            Spacer()
                        }
                        .padding(.vertical, 8)

                        HStack {
                            Text(L("Zoom"))
                            Slider(value: Binding(
                                get: { zoom },
                                set: { next in
                                    zoom = next
                                    lastZoom = next
                                    offset = clampedOffset(offset, zoom: next, viewport: viewportSize)
                                    lastOffset = offset
                                }
                            ), in: minZoom...maxZoom)
                            Text(String(format: "%.1f×", zoom))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .trailing)
                        }

                        if zoom > 1.001 || offset != .zero {
                            Button(L("Reset Crop")) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    zoom = 1.0; lastZoom = 1.0
                                    offset = .zero; lastOffset = .zero
                                }
                            }
                        }
                    }

                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label(normalized == nil ? L("Choose Icon Image") : L("Change Icon Image"),
                              systemImage: "photo.on.rectangle")
                    }
                } header: {
                    Text(L("Icon Image"))
                }

                Section {
                    Toggle(L("Auto-hide original app & replace in place"), isOn: $hideOriginal)
                }
            }
            .navigationTitle(L("New Custom Icon"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Apply")) {
                        guard let img = normalized, !rendering else { return }
                        rendering = true
                        let z = zoom, off = offset, vp = viewportSize
                        let bid = bundleID, name = title, hide = hideOriginal
                        Task {
                            let png = await Task.detached(priority: .userInitiated) {
                                Skins.cropAndRender(img, zoom: z, offset: off,
                                                    viewportSize: vp,
                                                    outputSize: CGSize(width: 256, height: 256))
                            }.value
                            rendering = false
                            if let png {
                                onApply(bid, name, png, hide)
                                dismiss()
                            } else {
                                pickError = LilaCopy.localized("裁剪渲染失败：图片未能生成，请换一张图或缩小缩放后再试。", "Crop render failed: the image could not be produced. Try another photo or a smaller zoom.")
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(!canApply)
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItem, matching: .images)
            .onChange(of: pickerItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        let prep = await Task.detached(priority: .userInitiated) {
                            Skins.normalize(image, maxDimension: 1024)
                        }.value
                        normalized = prep
                        pickError = nil
                        zoom = 1.0; lastZoom = 1.0
                        offset = .zero; lastOffset = .zero
                    } else {
                        pickError = LilaCopy.localized("选图失败：这张图片读取不到或格式不受支持，请换一张再试。", "Photo pick failed: the image could not be read or its format is unsupported. Try another photo.")
                    }
                    pickerItem = nil
                }
            }
            .sheet(isPresented: $showAppPicker) {
                HomeScreenAppPickerSheet(apps: homeApps) { selected in
                    bundleID = selected.bundleID
                    if title.isEmpty {
                        // Use the concise part after "·" if present, otherwise displayName
                        let parts = selected.displayName.components(separatedBy: " · ")
                        title = parts.last ?? selected.displayName
                    }
                }
            }
        }
    }

    private func clampedOffset(_ proposed: CGSize, zoom: CGFloat, viewport: CGSize) -> CGSize {
        guard let img = normalized,
              img.size.width > 0, img.size.height > 0,
              viewport.width > 0, viewport.height > 0 else { return .zero }
        let base = max(viewport.width / img.size.width, viewport.height / img.size.height)
        let displayedW = img.size.width * base * zoom
        let displayedH = img.size.height * base * zoom
        let maxX = max(0, (displayedW - viewport.width) / 2)
        let maxY = max(0, (displayedH - viewport.height) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }
}

private struct HomeScreenAppPickerSheet: View {
    let apps: [HomeScreenApp]
    let onSelect: (HomeScreenApp) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [HomeScreenApp] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.displayName.localizedCaseInsensitiveContains(q) ||
            $0.bundleID.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { app in
                Button {
                    onSelect(app)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.displayName).foregroundStyle(.primary)
                        Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $query, prompt: L("Search apps or Bundle ID"))
            .navigationTitle(L("Home Screen Apps"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Cancel")) { dismiss() }
                }
            }
        }
    }
}
