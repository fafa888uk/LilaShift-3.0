// SPDX-License-Identifier: GPL-3.0-only
import ImageIO
import NetworkHubCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision
import VisionKit

struct NetworkHubImportView: View {
    let model: NetworkHubModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    @State private var address = ""
    private var input: String { remote ? address : text }
    @State private var remote = true
    @State private var filePicker = false
    @State private var camera = false
    @State private var photo: PhotosPickerItem?
    @State private var submitted: UUID?
    /// Address-field focus + inline hint for the empty-address
    /// submit: tapping Import with no address focuses the field
    /// and says what is missing there, instead of only floating
    /// an error at the bottom of the page.
    @FocusState private var addressFocused: Bool
    @State private var addressHint = false
    /// A single-line HTTPS value waiting for the user to say whether it
    /// is a subscription address or an HTTPS proxy node.
    @State private var pendingAmbiguous: String?
    @State private var pendingFile: URL?
    @State private var fileInspection: UUID?

    var body: some View {
        NavigationStack {
            Form {
                TextField(hubText("订阅名称（可选）", "Subscription name (optional)"), text: $name).privacySensitive()
                Picker(hubText("导入类型", "Import type"), selection: $remote) {
                    Text("HTTPS / sub://").tag(true)
                    Text(hubText("节点与配置文本", "Nodes and configuration")).tag(false)
                }
                NavigationLink {
                    NetworkHubManualNodeView(model: model)
                } label: {
                    Label(hubText("手动填写节点", "Enter node details"), systemImage: "slider.horizontal.3")
                }.disabled(model.busy)
                if remote {
                    // The subscription address gets its own labelled
                    // section, a visible text field and a paste
                    // button. The previous build used a bare
                    // SecureField whose only label was the "https://"
                    // placeholder and which masked the typed address
                    // as dots — users could not find where to type
                    // the address the Import error then demanded.
                    // A subscription URL must stay verifiable while
                    // typing; privacySensitive still redacts it from
                    // screenshots and screen captures.
                    Section {
                        HStack(spacing: 8) {
                            TextField(hubText("粘贴订阅地址（https:// 或 sub://）", "Paste the subscription address (https:// or sub://)"), text: $address)
                                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .focused($addressFocused)
                                .privacySensitive()
                                .onChange(of: address) { _, value in
                                    if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        addressHint = false
                                    }
                                }
                            Button {
                                if let value = UIPasteboard.general.string,
                                   !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    accept(value)
                                } else {
                                    model.error = hubText("剪贴板中没有可粘贴的文本。请先复制节点或订阅地址。",
                                                          "The clipboard has no text to paste. Copy a node or subscription address first.")
                                }
                            } label: {
                                Image(systemName: "doc.on.clipboard")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(hubText("从剪贴板粘贴", "Paste from clipboard"))
                            .disabled(model.busy)
                        }
                        if addressHint {
                            Text(hubText("先填订阅地址", "Enter the subscription address first."))
                                .font(.footnote).foregroundStyle(.red)
                        }
                    } header: {
                        Text(hubText("订阅地址", "Subscription address"))
                    } footer: {
                        Text(hubText("导入时会连接你提供的订阅服务器。订阅地址和节点凭据仅保存在本机。", "Import contacts the subscription server you provide. LilaShift stores the URL and node credentials on this device."))
                    }
                } else {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .font(.body.monospaced())
                        .accessibilityLabel(hubText("节点或订阅内容", "Node or subscription text"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                }
                Section {
                    Button(hubText("从剪贴板粘贴", "Paste from clipboard"), systemImage: "clipboard") {
                        if let value = UIPasteboard.general.string,
                           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            accept(value)
                        } else {
                            model.error = hubText("剪贴板中没有可粘贴的文本。请先复制节点或订阅地址。",
                                                  "The clipboard has no text to paste. Copy a node or subscription address first.")
                        }
                    }
                    Button(hubText("从文件导入", "Import from Files"), systemImage: "document") { filePicker = true }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(hubText("识别相册二维码", "Read QR code from Photos"), systemImage: "photo")
                    }
                    Button(hubText("扫描二维码", "Scan QR code"), systemImage: "qrcode.viewfinder") {
                        // Never hide the entry point silently: an unavailable
                        // scanner (no camera, denied permission, unsupported
                        // device) must say so instead of looking unimplemented.
                        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                            camera = true
                        } else {
                            model.error = hubText("当前设备无法使用相机扫码：请确认已允许紫序使用相机，或改用相册二维码、剪贴板粘贴。相机仅用于扫描节点及订阅二维码。",
                                                  "Camera scanning is unavailable: allow LilaShift to use the camera, or read a QR code from Photos or paste instead. The camera is only used to scan node and subscription QR codes.")
                        }
                    }
                }.disabled(model.busy || fileInspection != nil)
                if fileInspection != nil {
                    ProgressView(LilaCopy.localized("正在检查节点文件…", "Checking node file…"))
                }
                if !remote {
                    Label(LilaCopy.localized(
                        "支持 SIP008 v1 JSON 中无插件的兼容节点。WireGuard 仅部分支持节点链接，暂不解析原生 .conf。分流规则请在 VPN 页面导入。",
                        "SIP008 v1 JSON supports compatible nodes without plugins. Partial WireGuard support: use links, not native .conf files. Import routing rules on the VPN page."),
                          systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                    Text(hubText("本地文本只在本机解析，不会向任何服务器发送请求。节点凭据仅保存在本机。",
                                 "Local text is parsed only on this device and sends no request to any server. Node credentials stay on this device."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
            .navigationTitle(hubText("导入", "Import"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(hubText("关闭", "Close")) {
                        // Drop any pasted credentials and pending choices
                        // instead of leaving them in retained view state.
                        text = ""
                        address = ""
                        name = ""
                        addressHint = false
                        pendingAmbiguous = nil
                        pendingFile = nil
                        fileInspection = nil
                        photo = nil
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(hubText("导入", "Import")) {
                        // Empty address in remote mode: focus the
                        // address field and show the hint beside it
                        // instead of leaving the button dead or only
                        // reporting the problem at the page bottom.
                        if remote, address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            addressHint = true
                            addressFocused = true
                            return
                        }
                        submitted = model.importText(input, remote: remote, name: name)
                    }.disabled(model.busy || fileInspection != nil || (!remote && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
            .sheet(isPresented: $filePicker) {
                // Share the rule picker's copy-mode path for .conf and
                // subscription files with no registered content type.
                HubRuleFilePicker { urls in
                    if let url = urls.first { inspectFile(url) }
                }
            }
            .onChange(of: model.lastSuccessfulOperationID) { _, id in
                if let submitted, id == submitted { dismiss() }
            }
            .task(id: photo) { if let photo { await readPhoto(photo) } }
            .sheet(isPresented: $camera) {
                NavigationStack {
                    HubQRScanner(onScan: { value in
                        camera = false
                        accept(value)
                    }, onUnavailable: {
                        camera = false
                        model.error = hubText("相机扫码不可用：请确认已允许紫序使用相机，或改用相册二维码、剪贴板粘贴。相机仅用于扫描节点及订阅二维码。",
                                              "Camera scanning is unavailable: allow LilaShift to use the camera, or read a QR code from Photos or paste instead. The camera is only used to scan node and subscription QR codes.")
                    })
                    .safeAreaInset(edge: .bottom) {
                        Text(hubText("将二维码对准取景框，识别后自动填入，不会自动导入。",
                                     "Point the camera at a QR code. It fills the form when recognized and does not import automatically."))
                            .font(.footnote)
                            .padding(12)
                    }
                    .navigationTitle(hubText("扫描二维码", "Scan QR code"))
                    .toolbar { Button(hubText("关闭", "Close")) { camera = false } }
                }
            }
            .confirmationDialog(
                hubText("这是订阅地址还是 HTTPS 节点？", "Subscription address or HTTPS node?"),
                isPresented: Binding(
                    get: { pendingAmbiguous != nil },
                    set: { if !$0 { pendingAmbiguous = nil; pendingFile = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(hubText("作为订阅地址导入", "Import as a subscription address")) { resolveAmbiguous(remote: true) }
                Button(hubText("作为 HTTPS 节点导入", "Import as an HTTPS node")) { resolveAmbiguous(remote: false) }
                Button(hubText("取消", "Cancel"), role: .cancel) {
                    pendingAmbiguous = nil
                    pendingFile = nil
                }
            } message: {
                Text(hubText("单行 HTTPS 既可以是需要联网获取的订阅地址，也可以是本地保存的 HTTPS 代理节点。请选择用途，选错不会自动改判。",
                             "A single HTTPS line can be a subscription address fetched over the network, or an HTTPS proxy node stored locally. Choose which one this is; it will not be reclassified automatically."))
            }
            .onDisappear {
                // A late file/photo result must not act on a page the
                // user already left, and no credential text may linger.
                fileInspection = nil
                pendingAmbiguous = nil
                pendingFile = nil
                camera = false
                photo = nil
            }
            .modifier(HubFeedback(model: model))
        }
    }

    /// Clipboard, QR scan, Photos and Files all land here so every entry
    /// point classifies content the same way. Unambiguous content fills
    /// the matching field; a single-line HTTPS value could be either a
    /// subscription address or an HTTPS proxy node, so the user decides
    /// instead of the form silently overriding their chosen import type.
    private func accept(_ value: String) {
        guard value.utf8.count <= HubSubscriptionParser.byteLimit else {
            model.error = HubError.tooLarge.userFacingMessage
            return
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch HubImportClassifier.classify(value) {
        case .remoteSubscription:
            remote = true
            address = trimmed
            model.error = (try? HubSubscriptionParser.subscriptionURL(trimmed)) == nil
                ? HubError.invalidURL.userFacingMessage : nil
        case .localText:
            // A provider token must never move from a masked field to the
            // plain configuration editor when the import mode changes:
            // the address field keeps its own value untouched.
            text = value
            remote = false
            model.error = nil
        case .ambiguousHTTPS:
            pendingFile = nil
            pendingAmbiguous = trimmed
        }
    }

    private func resolveAmbiguous(remote chosenRemote: Bool) {
        guard let value = pendingAmbiguous else { return }
        let file = pendingFile
        pendingAmbiguous = nil
        pendingFile = nil
        if let file {
            // Import the exact text that was inspected and
            // classified, never a re-read of the file: the security
            // scope may have lapsed while the dialog was up, and a
            // file changed in between must not be imported under
            // the classification the user chose for the old content.
            let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? file.deletingPathExtension().lastPathComponent : name
            submitted = model.importText(value, remote: chosenRemote, name: displayName)
            return
        }
        if chosenRemote {
            remote = true
            address = value
            model.error = (try? HubSubscriptionParser.subscriptionURL(value)) == nil
                ? HubError.invalidURL.userFacingMessage : nil
        } else {
            remote = false
            text = value
            model.error = nil
        }
    }

    /// Files get the same ambiguity check as pasted or scanned text: a
    /// file holding one HTTPS line asks its purpose instead of being
    /// silently stored as a node. Anything else imports as a file.
    private func inspectFile(_ url: URL) {
        let token = UUID()
        fileInspection = token
        Task { @MainActor in
            defer { if fileInspection == token { fileInspection = nil } }
            do {
                let (data, ambiguous) = try await Task.detached(priority: .userInitiated) { () throws -> (Data, String?) in
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let raw = try NetworkHubVault.read(url, limit: HubSubscriptionParser.byteLimit, cancellable: true)
                    let text = try HubRuleConfigImporter.decodeFile(raw)
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
                    let choice = HubImportClassifier.classify(text) == .ambiguousHTTPS ? text : nil
                    return (Data(text.utf8), choice)
                }.value
                guard fileInspection == token, !Task.isCancelled, !model.busy else { return }
                if let ambiguous {
                    pendingFile = url
                    pendingAmbiguous = ambiguous
                } else {
                    submitted = model.importFile(url, inspected: data)
                }
            } catch {
                guard fileInspection == token, !Task.isCancelled else { return }
                model.error = (error as? HubError)?.userFacingMessage ?? LilaCopy.localized(
                    "文件读取失败，请确认文件已下载到本机并重新选择。",
                    "The file could not be read. Download it to this device and select it again.")
            }
        }
    }

    private func readPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self), data.count <= 24 * 1024 * 1024 else {
                throw HubError.tooLarge
            }
            let matches = try await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: 3072
                      ] as CFDictionary) else { throw HubError.invalidFormat }
                let request = VNDetectBarcodesRequest()
                request.symbologies = [.qr]
                try VNImageRequestHandler(cgImage: image).perform([request])
                return Set((request.results ?? []).compactMap(\.payloadStringValue))
            }.value
            try Task.checkCancellation()
            if matches.isEmpty {
                model.error = hubText("照片中未识别到二维码。请换一张更清晰、二维码完整的照片，或改用剪贴板粘贴。",
                                      "No QR code was found in that photo. Choose a clearer photo with the whole code visible, or paste instead.")
            } else if matches.count > 1 {
                model.error = hubText("照片中有多个二维码，无法确定要导入哪一个。请裁剪到只剩一个二维码后重试。",
                                      "That photo contains several QR codes, so it is unclear which one to import. Crop it to a single code and try again.")
            } else if let value = matches.first {
                accept(value)
            }
        } catch is CancellationError {
            return
        } catch {
            model.error = hubText("无法读取照片中的二维码。", "The QR code could not be read from the photo.")
        }
        // Clear the selection so picking the same photo again re-runs
        // recognition instead of being swallowed as "no change".
        if photo?.itemIdentifier == item.itemIdentifier { photo = nil }
    }
}

private struct HubQRScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onUnavailable: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan, onUnavailable: onUnavailable) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false,
                                                   isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        guard !controller.isScanning else { return }
        do { try controller.startScanning() }
        catch { context.coordinator.reportUnavailable() }
    }
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void
        let onUnavailable: () -> Void
        private var delivered = false
        private var reportedUnavailable = false
        init(_ onScan: @escaping (String) -> Void, onUnavailable: @escaping () -> Void) {
            self.onScan = onScan
            self.onUnavailable = onUnavailable
        }

        /// Permission denial or a camera failure must surface once with
        /// an explanation, not leave a dead viewfinder on screen.
        func reportUnavailable() {
            guard !delivered, !reportedUnavailable else { return }
            reportedUnavailable = true
            onUnavailable()
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didBecomeUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            reportUnavailable()
        }

        // Recognize automatically as soon as a code is readable; requiring
        // a tap on the highlighted code made scanning look broken. Deliver
        // exactly once so add/update callbacks cannot import twice.
        private func deliver(_ items: [RecognizedItem]) {
            guard !delivered else { return }
            for item in items {
                if case let .barcode(code) = item, let value = code.payloadStringValue, !value.isEmpty {
                    delivered = true
                    onScan(value)
                    return
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            deliver(addedItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            deliver(updatedItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            deliver([item])
        }
    }
}
