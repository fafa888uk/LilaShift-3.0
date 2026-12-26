// SPDX-License-Identifier: GPL-3.0-only
// Photo privacy cleaner (roadmap batch 2 item 18): inspect a
// photo's embedded metadata before sharing it, and produce a
// copy with the GPS location removed. The original is never
// modified — iOS cannot edit a library photo in place from a
// third-party app, and pretending otherwise would be a lie;
// the cleaned result is a NEW file the user saves or shares.
// Only the location is stripped: capture time and camera
// model stay, and the page says so. Everything runs on-device
// through ImageIO; nothing is uploaded anywhere.
import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private func ppText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

struct PhotoPrivacyReport: Equatable, Sendable {
    var hasLocation = false
    var coordinateText: String?
    var make: String?
    var model: String?
    var dateTimeOriginal: String?
    var pixelWidth: Int?
    var pixelHeight: Int?
    var typeIdentifier: String?
}

enum PhotoPrivacyEngine {
    static func inspect(_ data: Data) -> PhotoPrivacyReport? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return nil }
        var report = PhotoPrivacyReport()
        report.pixelWidth = properties[kCGImagePropertyPixelWidth as String] as? Int
        report.pixelHeight = properties[kCGImagePropertyPixelHeight as String] as? Int
        report.typeIdentifier = CGImageSourceGetType(source) as String?
        if let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            report.make = tiff[kCGImagePropertyTIFFMake as String] as? String
            report.model = tiff[kCGImagePropertyTIFFModel as String] as? String
        }
        if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            report.dateTimeOriginal = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String
        }
        if let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
           let latitude = gps[kCGImagePropertyGPSLatitude as String] as? NSNumber,
           let longitude = gps[kCGImagePropertyGPSLongitude as String] as? NSNumber {
            report.hasLocation = true
            let latRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String ?? "N"
            let lonRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String ?? "E"
            report.coordinateText = String(
                format: "%.5f° %@, %.5f° %@",
                latitude.doubleValue, latRef, longitude.doubleValue, lonRef)
        }
        return report
    }

    /// Re-encode the image without the GPS dictionary. The
    /// decoded CGImage is written back with the remaining
    /// metadata (orientation, capture time, camera model);
    /// the GPS dictionary is the only location carrier in
    /// EXIF, and it is dropped whole. Returns nil when the
    /// input cannot be decoded or re-encoded.
    static func stripLocation(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        var properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        properties.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
        if (type as String) == (UTType.jpeg.identifier) {
            properties[kCGImageDestinationLossyCompressionQuality as String] = 1.0
        }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}

struct FunPhotoPrivacyView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var originalData: Data?
    @State private var report: PhotoPrivacyReport?
    @State private var cleanedData: Data?
    @State private var cleanedVerified = false
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Text(ppText("发图前先检查：很多照片里嵌着拍摄地点的 GPS 坐标，发出去别人就能定位。本页读取一张照片的内嵌信息，并生成一份去掉定位的副本——原图不会被修改，副本是新文件，由你决定保存到相册还是直接分享。只去掉定位，拍摄时间与设备型号会保留。",
                            "Check before you share: many photos embed GPS coordinates of where they were taken. This page reads a photo's embedded metadata and makes a copy with the location removed — the original is never modified; the copy is a new file you save to Photos or share. Only the location is stripped; capture time and camera model are kept."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section(ppText("选择照片", "Pick a photo")) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(ppText("从相册选一张照片检查", "Pick a photo to inspect"),
                          systemImage: "photo")
                }
                .disabled(busy)
                if busy { ProgressView() }
            }
            if let report {
                Section(ppText("检查结果", "Inspection")) {
                    if report.hasLocation {
                        LabeledContent(ppText("定位信息", "Location"),
                                       value: report.coordinateText ?? ppText("有", "Present"))
                            .foregroundStyle(.red)
                    } else {
                        LabeledContent(ppText("定位信息", "Location"),
                                       value: ppText("没有 GPS 定位", "No GPS location"))
                    }
                    if let model = report.model {
                        LabeledContent(ppText("设备型号", "Camera model"), value: model)
                    }
                    if let date = report.dateTimeOriginal {
                        LabeledContent(ppText("拍摄时间", "Captured"), value: date)
                    }
                    if let width = report.pixelWidth, let height = report.pixelHeight {
                        LabeledContent(ppText("尺寸", "Size"), value: "\(width) × \(height)")
                    }
                }
                if report.hasLocation {
                    Section {
                        Button {
                            makeCleanedCopy()
                        } label: {
                            Label(ppText("生成去掉定位的副本", "Make a copy without location"),
                                  systemImage: "location.slash")
                        }
                        .disabled(busy || cleanedData != nil)
                    }
                }
            }
            if let cleanedData {
                Section(ppText("已清理副本", "Cleaned copy")) {
                    Text(cleanedVerified
                         ? ppText("已回读校验：副本里没有 GPS 定位。", "Verified by read-back: the copy contains no GPS location.")
                         : ppText("副本已生成，但回读校验未通过，请不要分享这份副本。", "The copy was generated but failed read-back verification. Do not share it."))
                        .font(.subheadline)
                        .foregroundStyle(cleanedVerified ? .secondary : .red)
                    if cleanedVerified {
                        Button {
                            saveToPhotos(cleanedData)
                        } label: {
                            Label(ppText("保存副本到相册", "Save the copy to Photos"),
                                  systemImage: "square.and.arrow.down")
                        }
                        .disabled(busy)
                        ShareLink(item: cleanedFileURL(cleanedData),
                                  preview: SharePreview(ppText("无定位照片", "Photo without location"))) {
                            Label(ppText("分享副本文件", "Share the copy"),
                                  systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            if let status {
                Section { Text(status).font(.subheadline) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(ppText("照片隐私清理", "Photo Privacy Cleaner"))
        .task(id: pickerItem) {
            guard let pickerItem else { return }
            await load(pickerItem)
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        cleanedData = nil
        cleanedVerified = false
        status = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                status = ppText("这张照片读不出来，换一张试试。", "That photo could not be read. Try another one.")
                report = nil
                return
            }
            originalData = data
            report = PhotoPrivacyEngine.inspect(data)
            if report == nil {
                status = ppText("这份文件不是可识别的图片格式，无法检查内嵌信息。", "That file is not a recognizable image format, so its metadata cannot be inspected.")
            }
        } catch {
            status = ppText("读取照片失败：\(error.localizedDescription)", "Reading the photo failed: \(error.localizedDescription)")
            report = nil
        }
        if pickerItem?.itemIdentifier == item.itemIdentifier { pickerItem = nil }
    }

    private func makeCleanedCopy() {
        guard let originalData else { return }
        busy = true
        defer { busy = false }
        guard let cleaned = PhotoPrivacyEngine.stripLocation(from: originalData) else {
            status = ppText("副本生成失败：这张照片无法重新编码，未做任何改动。", "Making the copy failed: this photo cannot be re-encoded. Nothing was changed.")
            return
        }
        cleanedData = cleaned
        // Verify with the same inspector the page reports with:
        // the copy only counts as cleaned when the GPS
        // dictionary is actually gone.
        cleanedVerified = PhotoPrivacyEngine.inspect(cleaned)?.hasLocation == false
    }

    private func cleanedFileURL(_ data: Data) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-no-location.jpg")
        try? data.write(to: url, options: .atomic)
        return url
    }

    private func saveToPhotos(_ data: Data) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: data, options: nil)
                }
                status = ppText("副本已保存到相册（最新一张）。原图未动。", "The copy was saved to Photos (the newest item). The original is untouched.")
            } catch {
                status = ppText("保存失败：请确认已允许紫序添加照片到相册。系统原因：\(error.localizedDescription)",
                                "Saving failed: allow LilaShift to add photos to your library. System reason: \(error.localizedDescription)")
            }
        }
    }
}
