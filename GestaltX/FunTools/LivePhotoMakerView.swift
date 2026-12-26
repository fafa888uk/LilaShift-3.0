// SPDX-License-Identifier: GPL-3.0-only
// Live Photo maker (roadmap batch 2 item 16): turn a short
// video into a real Live Photo. A Live Photo is a pair — a
// JPEG carrying an Apple content identifier in its XMP and a
// MOV carrying the same identifier in its QuickTime
// metadata — saved to the photo library as .photo + .paired
// Video resources. This page builds that pair from a picked
// video (cover frame extracted with AVAssetImageGenerator,
// video re-exported with the identifier metadata attached)
// and verifies the saved asset really reports the Live Photo
// media subtype before claiming success. Once saved, the
// Live Photo can be picked in the wallpaper flow like any
// other library Live Photo. Videos longer than the export
// window are trimmed to the first seconds — the page says so
// up front instead of silently producing something else.
import AVFoundation
import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private func lpText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

enum LivePhotoMakerError: LocalizedError {
    case unreadableVideo
    case coverFrameFailed
    case jpegFailed
    case exportFailed(String)
    case saveFailed(String)
    case notLiveAfterSave

    var errorDescription: String? {
        switch self {
        case .unreadableVideo:
            return lpText("这份文件不是可读取的视频。", "That file is not a readable video.")
        case .coverFrameFailed:
            return lpText("封面帧提取失败，视频可能已损坏。", "Extracting the cover frame failed; the video may be damaged.")
        case .jpegFailed:
            return lpText("封面图生成失败。", "Building the cover image failed.")
        case .exportFailed(let reason):
            return lpText("视频导出失败：\(reason)", "Video export failed: \(reason)")
        case .saveFailed(let reason):
            return lpText("保存到相册失败：\(reason)", "Saving to Photos failed: \(reason)")
        case .notLiveAfterSave:
            return lpText("已保存，但系统没有把它认作实况照片，未完成。", "Saved, but the system does not report it as a Live Photo — not done.")
        }
    }
}

enum LivePhotoMaker {
    /// Live Photos play about 3 seconds; the pair keeps at
    /// most the first 5 seconds of the source video.
    static let maxDuration: TimeInterval = 5

    static func makePair(fromVideoAt url: URL) async throws -> (jpeg: URL, mov: URL, identifier: String) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else {
            throw LivePhotoMakerError.unreadableVideo
        }
        let identifier = UUID().uuidString
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("livephoto-\(identifier)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        // Cover frame: a moment in from the start, never a
        // black first frame when the video fades in.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let coverTime = CMTime(seconds: min(0.5, duration.seconds / 2), preferredTimescale: 600)
        let cgImage = try await generator.image(at: coverTime).image

        let jpegURL = work.appendingPathComponent("cover.jpg")
        guard writeJPEG(cgImage, identifier: identifier, to: jpegURL) else {
            throw LivePhotoMakerError.jpegFailed
        }

        let movURL = work.appendingPathComponent("paired.mov")
        try await exportVideo(asset, identifier: identifier, to: movURL)
        return (jpegURL, movURL, identifier)
    }

    /// The JPEG half of the pair: the content identifier rides
    /// in an XMP packet under Apple's namespace, which is how
    /// Photos matches this image to its paired video.
    static func writeJPEG(_ image: CGImage, identifier: String, to url: URL) -> Bool {
        let xmp = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="XMP Core 6.0.0">\
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:apple="http://ns.apple.com/2016/xmp/">\
        <apple:ContentIdentifier>\(identifier)</apple:ContentIdentifier>\
        </rdf:Description></rdf:RDF></x:xmpmeta>
        """
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        let properties: [String: Any] = [
            kCGImagePropertyXMPData as String: Data(xmp.utf8),
            kCGImageDestinationLossyCompressionQuality as String: 0.92,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// The MOV half of the pair: re-export (trimmed to the
    /// Live Photo window) with the same identifier in the
    /// QuickTime content-identifier metadata.
    static func exportVideo(_ asset: AVAsset, identifier: String, to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw LivePhotoMakerError.exportFailed(lpText("导出器创建失败。", "Could not create the export session."))
        }
        let item = AVMutableMetadataItem()
        item.keySpace = .quickTimeMetadata
        item.key = "com.apple.quicktime.content.identifier" as NSString
        item.value = identifier as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        session.metadata = [item]
        let duration = try await asset.load(.duration)
        if duration.seconds > maxDuration {
            session.timeRange = CMTimeRange(start: .zero,
                                            duration: CMTime(seconds: maxDuration, preferredTimescale: 600))
        }
        try await session.export(to: url, as: .mov)
    }

    /// Save the pair as one Live Photo asset, then read the
    /// asset back: success is only reported when Photos says
    /// the saved asset carries the Live Photo subtype.
    static func saveToLibrary(jpeg: URL, mov: URL) async throws {
        var placeholder: PHObjectPlaceholder?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: jpeg, options: nil)
                request.addResource(with: .pairedVideo, fileURL: mov, options: nil)
                placeholder = request.placeholderForCreatedAsset
            }
        } catch {
            throw LivePhotoMakerError.saveFailed(error.localizedDescription)
        }
        guard let localIdentifier = placeholder?.localIdentifier,
              let saved = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject,
              saved.mediaSubtypes.contains(.photoLive)
        else { throw LivePhotoMakerError.notLiveAfterSave }
    }
}

struct FunLivePhotoMakerView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var busy = false
    @State private var status: String?
    @State private var succeeded = false

    var body: some View {
        List {
            Section {
                Text(lpText("把一段短视频做成真正的实况照片（Live Photo）：取视频里的一帧作封面图，与裁到 5 秒内的视频配成一对，存入相册。保存后会回读校验系统是否认它是实况照片，认了才报成功。做好的实况照片可在壁纸流程里像其他实况照片一样选用。视频超过 5 秒只取前 5 秒。",
                            "Turns a short video into a real Live Photo: one frame becomes the cover image, paired with the video trimmed to at most 5 seconds, saved to Photos. After saving, the asset is read back and success is only reported when the system confirms the Live Photo subtype. The result can be picked in the wallpaper flow like any other library Live Photo. Videos over 5 seconds are trimmed to the first 5."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section(lpText("选择视频", "Pick a video")) {
                PhotosPicker(selection: $pickerItem, matching: .videos) {
                    Label(lpText("从相册选一段视频", "Pick a video from Photos"),
                          systemImage: "video")
                }
                .disabled(busy)
                if busy { ProgressView() }
            }
            if let status {
                Section {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(succeeded ? .secondary : .red)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(lpText("视频转实况照片", "Video to Live Photo"))
        .task(id: pickerItem) {
            guard let pickerItem else { return }
            await convert(pickerItem)
        }
    }

    private func convert(_ item: PhotosPickerItem) async {
        busy = true
        succeeded = false
        status = nil
        defer { busy = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                status = LivePhotoMakerError.unreadableVideo.localizedDescription
                return
            }
            let source = FileManager.default.temporaryDirectory
                .appendingPathComponent("livephoto-source-\(UUID().uuidString).mov")
            try data.write(to: source, options: .atomic)
            let pair = try await LivePhotoMaker.makePair(fromVideoAt: source)
            try await LivePhotoMaker.saveToLibrary(jpeg: pair.jpeg, mov: pair.mov)
            succeeded = true
            status = lpText("已保存到相册并回读校验为实况照片。在相册打开最新一张，长按画面应能动起来；设壁纸时在壁纸流程里选它即可。",
                            "Saved to Photos and verified by read-back as a Live Photo. Open the newest item in Photos and press-and-hold — it should play. To use it as wallpaper, pick it in the wallpaper flow.")
        } catch let error as LivePhotoMakerError {
            status = error.localizedDescription
        } catch {
            status = lpText("处理失败：\(error.localizedDescription)", "Processing failed: \(error.localizedDescription)")
        }
        pickerItem = nil
    }
}
