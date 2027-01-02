// SPDX-License-Identifier: GPL-3.0-only
//
//  WalletCardTool.swift
//  Wallet pass artwork replacement, card detail page, and interactive crop.
//

import SwiftUI
import Combine
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Serializes Wallet UI requests across navigation, including the quiet rescan
/// awaited inside apply/restore. Never import any model via the pushed environment.
@MainActor
private final class WalletArtworkGate: ObservableObject {
    static let shared = WalletArtworkGate()
    @Published private(set) var active = false

    func run(_ work: @MainActor () async -> Void) async {
        guard !active else { return }
        active = true
        defer { active = false }
        await work()
    }
}

struct WalletCardTool: View {
    @ObservedObject private var gate = WalletArtworkGate.shared
    /// 报错标题按真实原因分流（60000038）：此前对任何错误都写死
    /// 「未连接」，枚举失败与无卡也被误标成连接问题。
    private var errorHeaderTitle: String {
        switch model.errorKind {
        case .lease: return L("Not connected")
        case .list: return L("Could not list cards:")
        case .io: return L("Read/write failed:")
        case .noCards: return L("No .pkpass found in the Passes directory")
        case .other, nil: return L("Not connected")
        }
    }
    private var uniqueCards: [WalletCard] {
        var seen = Set<String>()
        return model.cards.filter { seen.insert($0.id).inserted }
    }
    @EnvironmentObject private var model: FacetWalletModel

    var body: some View {
        List {
            if let error = model.errorText {
                Section {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                    Button(L("Retry")) { Task { await gate.run { await model.rescan() } } }
                } header: {
                    Label(errorHeaderTitle, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            if !model.cards.isEmpty {
                Section {
                    ForEach(uniqueCards) { card in
                        NavigationLink {
                            // The model is passed explicitly, NOT via
                            // @EnvironmentObject: FacetToolHost injects the
                            // environment objects into the tool page itself,
                            // and a pushed navigation destination does not
                            // inherit environment objects applied to a page
                            // inside the stack — CardDetailView's lookup
                            // trapped with EXC_BREAKPOINT
                            // (EnvironmentObject.error(), GestaltX-2026-12-24
                            // -194340.ips). The list page worked because it
                            // IS the injected page; the detail page is not.
                            CardDetailView(cardID: card.id, model: model)
                        } label: {
                            CardRowContent(card: card)
                        }
                    }
                } header: {
                    Text(L("Cards"))
                }
            } else if model.errorText == nil {
                Section {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
            }
        }
        .task {
            if model.cards.isEmpty && model.errorText == nil && !model.busy {
                await gate.run { await model.rescan() }
            }
        }
        .navigationTitle(L("Wallet Card Face"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await gate.run { await model.rescan() } } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.busy || gate.active)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

// MARK: - Card detail (second-level page)

struct CardDetailView: View {
    let cardID: String

    // Explicitly passed by the list page (see the NavigationLink
    // above): an @EnvironmentObject lookup here trapped on device
    // because pushed destinations do not inherit the tool page's
    // injected environment objects.
    @ObservedObject var model: FacetWalletModel
    @ObservedObject private var gate = WalletArtworkGate.shared
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var pickedImage: IdentifiableImage?
    @State private var pendingRestore: BackupEntry?
    @State private var showFullPreview = false
    @State private var loadingArtwork = false
    @State private var previewTask: Task<Void, Never>?
    @AppStorage("LilaShift.wallet.favoriteDesigns") private var favorites = ""
    @State private var onlyFavorites = false
    @State private var comparing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullArtwork: UIImage?
    @State private var showSkinImport = false
    @State private var exportDocument: WalletSkinDocument?
    @State private var showExporter = false

    struct IdentifiableImage: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    private var card: WalletCard? {
        model.cards.first { $0.id == cardID }
    }

    private var cardBackups: [BackupEntry] {
        model.backups.filter { $0.cardID == cardID }
    }

    /// Earliest backup for this card (its original artwork before the first edit).
    private var originalBackup: BackupEntry? {
        cardBackups.last
    }

    var body: some View {
        List {
            if let card {
                Section {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemFill))
                        if let image = comparing
                            ? originalBackup.flatMap({ model.backupThumbnailImage(for: $0) })
                            : model.thumbnailImage(for: card) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "creditcard")
                                .font(.system(size: 40, weight: .light))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .aspectRatio(1536.0 / 969.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .animation(reduceMotion ? nil : LilaMotion.quick, value: comparing)
                    .modifier(LilaArtworkTilt(enabled: true))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    Button {
                        guard !loadingArtwork else { return }
                        loadingArtwork = true
                        previewTask = Task {
                            defer { loadingArtwork = false }
                            let image = await model.loadFullArtwork(for: card)
                            guard !Task.isCancelled, self.card != nil else { return }
                            fullArtwork = image
                            showFullPreview = true
                        }
                    } label: {
                        Label(LilaCopy.localized("全尺寸预览", "Full-Size Preview"),
                              systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .disabled(model.busy || gate.active || loadingArtwork)
                    if loadingArtwork { ProgressView() }
                }

                Section {
                    LibraryPickerButton(kind: .wallet) { entry in
                            if let data = entry.file, let image = UIImage(data: data) {
                                pickedImage = IdentifiableImage(image: image)
                            }
                        }.disabled(model.busy || gate.active)
                    Button {
                        showPicker = true
                    } label: {
                        Label(L("Change Card Face"), systemImage: "photo.on.rectangle")
                    }
                    .disabled(model.busy || gate.active)

                    Button {
                        showSkinImport = true
                    } label: {
                        Label(LilaCopy.localized("导入皮肤包（.json）", "Import Skin Pack (.json)"),
                              systemImage: "square.and.arrow.down")
                    }
                    .disabled(model.busy || gate.active)

                    Button {
                        Task {
                            guard let image = await model.loadFullArtwork(for: card) else {
                                model.alertMessage = LilaCopy.localized("导出失败：当前卡面图读取不到，可能已被系统清理。", "Export failed: the current card artwork could not be read; it may have been purged by the system.")
                                return
                            }
                            guard let png = image.pngData() else {
                                model.alertMessage = LilaCopy.localized("导出失败：卡面图无法编码为 PNG。", "Export failed: the card artwork could not be encoded as PNG.")
                                return
                            }
                            do {
                                exportDocument = WalletSkinDocument(data: try WalletSkinPack(name: card.displayName, pngData: png).encoded())
                                showExporter = true
                            } catch {
                                model.alertMessage = LilaCopy.localized("导出失败：", "Export failed: ") + error.localizedDescription
                            }
                        }
                    } label: {
                        Label(LilaCopy.localized("导出当前卡面为皮肤包", "Export Current Face as Skin Pack"),
                              systemImage: "square.and.arrow.up")
                    }
                    .disabled(model.busy || gate.active)

                    if let original = originalBackup {
                        if original.thumbnailPNG != nil {
                            Toggle(LilaCopy.localized("对比最早备份","Compare earliest backup"), isOn: $comparing)
                        }
                        Button(role: .destructive) {
                            pendingRestore = original
                        } label: {
                            Label(L("Restore Original Card Face"), systemImage: "arrow.uturn.backward")
                        }
                        .disabled(model.busy || gate.active)
                    }
                }

                Section {
                    Toggle(LilaCopy.localized("只看收藏模板","Favorite designs only"), isOn: $onlyFavorites)
                    ForEach(WalletSkinGallery.categories.filter { group in
                        !onlyFavorites || group.designs.contains { LilaUsageStore.decode(favorites).contains($0.id) }
                    }) { category in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(LilaCopy.localized(category.nameZH, category.nameEN))
                                .font(.subheadline.weight(.medium))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 10) {
                                    ForEach(category.designs.filter { !onlyFavorites || LilaUsageStore.decode(favorites).contains($0.id) }) { design in
                                        Button {
                                            pickedImage = IdentifiableImage(
                                                image: WalletSkinGallery.render(design))
                                        } label: {
                                            VStack(spacing: 4) {
                                                CardThumbnail(image: WalletSkinGallery.render(design, size: CGSize(width: 200, height: 126)))
                                                Text(LilaCopy.localized(design.nameZH, design.nameEN))
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .buttonStyle(LilaCardPressStyle())
                                        .contextMenu {
                                            Button {
                                                var ids = LilaUsageStore.decode(favorites)
                                                if ids.contains(design.id) { ids.removeAll { $0 == design.id } }
                                                else { ids.append(design.id) }
                                                favorites = LilaUsageStore.encode(ids)
                                                LilaHaptics.selection()
                                            } label: {
                                                let saved = LilaUsageStore.decode(favorites).contains(design.id)
                                                Label(saved ? LilaCopy.localized("取消收藏","Unfavorite") : LilaCopy.localized("收藏","Favorite"),
                                                      systemImage: saved ? "star.slash" : "star")
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 0))
                    }
                } header: {
                    Text(LilaCopy.localized("内置图库（\(WalletSkinGallery.designCount) 款，设备端生成）",
                                             "Built-In Gallery (\(WalletSkinGallery.designCount) designs, generated on device)"))
                }

                Section(L("Card Info")) {
                    LabeledContent(L("Name"), value: card.displayName)
                    if !card.subtitle.isEmpty {
                        LabeledContent(L("Subtitle"), value: card.subtitle)
                    }
                    if !card.passType.isEmpty {
                        LabeledContent(L("Type"), value: card.passType)
                    }
                    LabeledContent(L("Backups"), value: "\(cardBackups.count)")
                }

                if cardBackups.count > 1 {
                    Section(L("Backup History")) {
                        ForEach(cardBackups) { entry in
                            Button {
                                pendingRestore = entry
                            } label: {
                                HStack {
                                    CardThumbnail(image: model.backupThumbnailImage(for: entry))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.createdAt, style: .date)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                        Text(entry.createdAt, style: .time)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(L("Restore"))
                                        .font(.subheadline)
                                        .foregroundStyle(.blue)
                                }
                            }
                            .disabled(model.busy || gate.active)
                        }
                    }
                }

            } else {
                Section {
                    ContentUnavailableView {
                        Label(LilaCopy.localized("这张卡已不存在", "This card no longer exists"),
                              systemImage: "creditcard.trianglebadge.exclamationmark")
                    } description: {
                        Text(LilaCopy.localized("卡片可能已从钱包中移除，或卡库读取时它已被删除。返回卡片列表重新选择。",
                                                "The card may have been removed from Wallet, or deleted while the library was loading. Go back to the card list and pick another."))
                    }
                }
            }
            if let card {
                if card.organization.contains("Apple") {
                    Section {
                        Label(L("Apple Card and Apple Cash render in real time with Metal and have no static artwork, so a replacement will not show."), systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .disabled(gate.active)
        .navigationTitle(card?.displayName ?? L("Card"))
        .navigationBarTitleDisplayMode(.inline)
        // Stage marker: if opening a card ever dies again, the
        // session log shows whether the detail page was reached
        // at all (compare with the scan lines CardStore writes).
        .task { FacetLog.shared.append("[wallet] detail open") }
        .onDisappear { previewTask?.cancel() }
        .onChange(of: showFullPreview) { _, visible in if !visible { fullArtwork = nil } }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task {
                // Upstream Facet v0.2.3 behaviour, restored verbatim:
                // the picked photo decodes with UIImage(data:) and is
                // normalised afterwards by Skins.normalize in the
                // crop sheet (which caps at 2560 px).
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    pickedImage = IdentifiableImage(image: image)
                } else {
                    model.alertMessage = LilaCopy.localized("选图失败：这张图片读取不到或格式不受支持，请换一张再试。",
                                                            "Photo pick failed: the image could not be read or its format is unsupported. Try another photo.")
                }
                pickerItem = nil
            }
        }
        .sheet(item: $pickedImage) { payload in
            if let card {
                SkinPreviewSheet(card: card, image: payload.image) { png, applyAll in
                    Task {
                        await gate.run {
                        if applyAll {
                            await model.applyToAll(pngData: png)
                        } else {
                            await model.apply(pngData: png, to: card)
                        }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showFullPreview) {
            NavigationStack {
                Group {
                    if let fullArtwork {
                        Image(uiImage: fullArtwork)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    } else {
                        Text(LilaCopy.localized("读不到这张卡的当前卡面原图。",
                                                 "The card's current full-size artwork could not be read."))
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                }
                .navigationTitle(LilaCopy.localized("全尺寸预览", "Full-Size Preview"))
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.large])
        }
        .fileImporter(isPresented: $showSkinImport,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url),
                      let pack = try? WalletSkinPack.decode(data),
                      let png = try? pack.validatedPNG(),
                      let image = UIImage(data: png) else {
                    model.alertMessage = LilaCopy.localized(
                        "皮肤包导入失败：文件不是有效的钱包卡面皮肤包。",
                        "Skin pack import failed: not a valid wallet skin pack file.")
                    return
                }
                pickedImage = IdentifiableImage(image: image)
            }
        }
        .fileExporter(isPresented: $showExporter,
                      document: exportDocument,
                      contentType: .json,
                      defaultFilename: "wallet-skin.json") { _ in
            exportDocument = nil
        }
        .alert(L("Restore this backup?"), isPresented: Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        )) {
            Button(L("Restore"), role: .destructive) {
                if let entry = pendingRestore {
                    pendingRestore = nil
                    Task { await gate.run { await model.restore(entry) } }
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingRestore = nil }
        } message: {
            if let entry = pendingRestore {
                Text(entry.cardName)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .background(
            Color.clear.alert(L("LilaShift"), isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil } }
            )) {
                Button(L("OK")) { model.alertMessage = nil }
            } message: {
                Text(model.alertMessage ?? "")
            }
        )
    }
}

struct CardRowContent: View {
    let card: WalletCard

    @EnvironmentObject private var model: FacetWalletModel

    var body: some View {
        HStack(spacing: 14) {
            CardThumbnail(image: model.thumbnailImage(for: card))
            VStack(alignment: .leading, spacing: 3) {
                Text(card.displayName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                let sub = card.subtitle.isEmpty ? card.passType : card.subtitle
                if !sub.isEmpty {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
    }
}

struct CardThumbnail: View {
    /// Already decoded by the model at scan time and read back
    /// from its PreviewImageCache; this body never decodes.
    let image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "creditcard")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 100, height: 63)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Interactive crop & write

/// Export vehicle for a `.json` wallet skin pack.
struct WalletSkinDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SkinPreviewSheet: View {
    let card: WalletCard
    let image: UIImage
    /// (png, applyToAllCards)
    let onApply: (Data, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var normalized: UIImage?
    @State private var overlayTitle = ""
    @State private var overlaySubtitle = ""
    @State private var applyToAll = false
    @State private var zoom: CGFloat = 1.0
    @State private var lastZoom: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var viewportSize: CGSize = .zero
    @State private var isInteracting = false
    @State private var rendering = false

    private let minZoom: CGFloat = 1.0
    private let maxZoom: CGFloat = 5.0
    private let cardAspect: CGFloat = 1536.0 / 969.0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    GeometryReader { geo in
                        let vp = geo.size
                        ZStack {
                            Color(uiColor: .secondarySystemBackground)
                            if let img = normalized {
                                let base = max(vp.width / img.size.width, vp.height / img.size.height)
                                let w = img.size.width * base * zoom
                                let h = img.size.height * base * zoom
                                Image(uiImage: img)
                                    .resizable()
                                    .frame(width: w, height: h)
                                    .offset(offset)
                            } else {
                                ProgressView()
                            }

                            if isInteracting {
                                CropGridOverlay()
                            }
                        }
                        .frame(width: vp.width, height: vp.height)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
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
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { resizeViewport(to: $0) }
                    }
                    .aspectRatio(cardAspect, contentMode: .fit)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                Section {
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
                                zoom = 1.0
                                lastZoom = 1.0
                                offset = .zero
                                lastOffset = .zero
                            }
                        }
                    }

                    LabeledContent(L("Card"), value: card.displayName)
                    LabeledContent(L("Output"), value: "1536×969 · PNG / PDF")
                }

                Section {
                    TextField(LilaCopy.localized("主文字（如卡名）", "Main text (e.g. card name)"),
                              text: $overlayTitle)
                        .textInputAutocapitalization(.never)
                    TextField(LilaCopy.localized("副文字（可选）", "Subtitle text (optional)"),
                              text: $overlaySubtitle)
                        .textInputAutocapitalization(.never)
                    Toggle(LilaCopy.localized("同时应用到全部卡", "Apply to all cards as well"),
                           isOn: $applyToAll)
                } header: {
                    Text(LilaCopy.localized("文字叠加与批量应用", "Text Overlay & Batch Apply"))
                } footer: {
                    Text(LilaCopy.localized("文字会烧进卡面左下角；批量应用会把同一张卡面逐张写入钱包里的每张卡，每张卡各自留备份。",
                                             "Text is drawn into the lower-left of the card face. Batch apply writes the same face to every card in Wallet, one by one, each with its own backup."))
                }

                if card.organization.contains("Apple") {
                    Section {
                        Label(L("Apple Card and Apple Cash render in real time with Metal and have no static artwork, so a replacement will not show."), systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(L("Crop & Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Write")) {
                        guard let img = normalized, !rendering else { return }
                        rendering = true
                        let z = zoom, off = offset, vp = viewportSize
                        let title = overlayTitle, subtitle = overlaySubtitle
                        let all = applyToAll
                        Task {
                            let png = await Task.detached(priority: .userInitiated) { () -> Data? in
                                guard let cropped = Skins.cropAndRender(img, zoom: z, offset: off, viewportSize: vp, outputSize: Skins.cardSize) else { return nil }
                                if title.trimmingCharacters(in: .whitespaces).isEmpty
                                    && subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                                    return cropped
                                }
                                guard let base = UIImage(data: cropped) else { return cropped }
                                return Skins.withTextOverlay(base, title: title, subtitle: subtitle).pngData()
                            }.value
                            rendering = false
                            if let png {
                                onApply(png, all)
                                dismiss()
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(normalized == nil || rendering)
                }
            }
        }
        .task {
            let prep = await Task.detached(priority: .userInitiated) {
                Skins.normalize(image)
            }.value
            normalized = prep
        }
    }

    private func resizeViewport(to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let previous = viewportSize
        viewportSize = size
        guard previous.width > 0, previous.height > 0 else { return }
        // Preserve the crop center when the fixed-aspect preview changes size.
        let scaled = CGSize(width: offset.width * size.width / previous.width,
                            height: offset.height * size.height / previous.height)
        offset = clampedOffset(scaled, zoom: zoom, viewport: size)
        lastOffset = offset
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

private struct CropGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                for i in 1...2 {
                    let x = w * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    let y = h * CGFloat(i) / 3
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: w, y: y))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Busy overlay

struct BusyOverlay: View {
    let title: String
    let log: [String]
    /// Cancel action for the work behind the overlay (60000017).
    /// Optional so existing call sites keep compiling; when set,
    /// the card shows a Cancel button wired to the owning
    /// model's task handle. The dim layer no longer swallows
    /// touches itself — only the card is interactive — and the
    /// overlay is applied to page content, never over the
    /// navigation bar, so going back always stays possible.
    var onCancel: (() -> Void)? = nil

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(title).font(.subheadline.weight(.medium))
                }
                if let onCancel {
                    Button(L("Cancel"), role: .cancel) { onCancel() }
                        .font(.subheadline)
                }
                if !log.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 150)
                }
            }
            .padding(18)
            .frame(maxWidth: 300, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }
}
