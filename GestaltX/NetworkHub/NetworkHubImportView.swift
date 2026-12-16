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
                    SecureField("https://", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .font(.body.monospaced())
                        .accessibilityLabel(hubText("节点或订阅内容", "Node or subscription text"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                }
                Section {
                    Button(hubText("从剪贴板粘贴", "Paste from clipboard"), systemImage: "clipboard") {
                        if let value = UIPasteboard.general.string { accept(value) }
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
                }.disabled(model.busy)
                if remote {
                    Text(hubText("导入时会连接你提供的订阅服务器。订阅地址和节点凭据仅保存在本机。", "Import contacts the subscription server you provide. LilaShift stores the URL and node credentials on this device."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(LilaAuroraBackground())
            .navigationTitle(hubText("导入", "Import"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(hubText("关闭", "Close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(hubText("导入", "Import")) {
                        submitted = model.importText(input, remote: remote, name: name)
                    }.disabled(model.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(isPresented: $filePicker, allowedContentTypes: [.data]) { result in
                switch result {
                case let .success(url):
                    submitted = model.importFile(url)
                case let .failure(error):
                    if (error as? CocoaError)?.code != .userCancelled {
                        model.error = LilaCopy.localized("无法打开所选文件，请重新选择。", "Could not open that file. Choose it again.")
                    }
                }
            }
            .onChange(of: model.lastSuccessfulOperationID) { _, id in
                if let submitted, id == submitted { dismiss() }
            }
            .task(id: photo) { if let photo { await readPhoto(photo) } }
            .sheet(isPresented: $camera) {
                NavigationStack {
                    HubQRScanner { value in
                        camera = false
                        accept(value)
                    }
                    .navigationTitle(hubText("扫描二维码", "Scan QR code"))
                    .toolbar { Button(hubText("关闭", "Close")) { camera = false } }
                }
            }
            .modifier(HubFeedback(model: model))
        }
    }

    private func accept(_ value: String) {
        guard value.utf8.count <= HubSubscriptionParser.byteLimit else {
            model.error = HubError.tooLarge.userFacingMessage
            return
        }
        // A provider token must never move from a masked field to the plain
        // configuration editor when the user changes the import mode.
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = trimmed.prefix(8).lowercased()
        // A single-line subscription URL (scanned, pasted, or read from
        // Photos) is always a remote subscription, whatever mode the form
        // was left in; parsing it as node text would treat the URL itself
        // as an HTTPS proxy node and never fetch the subscription.
        if (prefix == "https://" || prefix.hasPrefix("sub://")) && !trimmed.contains(where: { $0.isNewline }) {
            remote = true
            address = trimmed
            if (try? HubSubscriptionParser.subscriptionURL(trimmed)) == nil {
                model.error = HubError.invalidURL.userFacingMessage
            } else {
                model.error = nil
            }
        } else {
            text = value
            remote = false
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
            guard matches.count == 1, let value = matches.first else {
                model.error = hubText("请选取只含一个可读二维码的照片。", "Choose a photo with one readable QR code.")
                return
            }
            accept(value)
        } catch is CancellationError {} catch {
            model.error = hubText("无法读取照片中的二维码。", "The QR code could not be read from the photo.")
        }
    }
}

private struct HubQRScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false,
                                                   isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        if !controller.isScanning { try? controller.startScanning() }
    }
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void
        private var delivered = false
        init(_ onScan: @escaping (String) -> Void) { self.onScan = onScan }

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
