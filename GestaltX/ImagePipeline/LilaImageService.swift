// SPDX-License-Identifier: GPL-3.0-only
// Single image pipeline (P0-5, 2026-12-22 optimization audit).
//
// Turning untrusted image bytes into a bounded thumbnail used
// to be re-implemented per feature (DisplayThumbnail, launch
// artwork, icon themes, app-source icons, the wallet's Facet
// skins), each with its own pixel/byte limits, cache behaviour
// and failure shape. This service is the one entry point:
//
//   input   Data or file URL, a target maximum side, and
//           whether PDF input is acceptable;
//   output  bounded thumbnail Data (PNG), a decoded CGImage,
//           or — through `LilaImageLoader` — a decoded UIImage
//           served from the shared PreviewImageCache.
//
// The limits live here and nowhere else: at most 32 MB of
// input, at most 120 M source pixels, thumbnail sides are
// clamped to 4096. The one deliberate exception is the wallet /
// Facet path (Facet/Core/Skins.swift), which is pinned to the
// upstream Facet production pipeline and does NOT migrate.
//
// `DisplayThumbnail.bytes` keeps its public API as a thin
// facade over this service, so existing callers and tests keep
// working with identical output.
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

enum LilaImageService {
    /// Hard input cap for any single image handed to the
    /// pipeline (the launch-artwork cap, generalised).
    static let maximumInputBytes = 32 * 1024 * 1024
    /// Hard source-pixel cap (the launch-artwork cap).
    static let maximumInputPixels = 120_000_000
    /// Largest thumbnail side the pipeline will produce.
    static let maximumThumbnailSide = 4096

    // MARK: Thumbnail data from bytes

    /// Bounded thumbnail PNG for in-memory image bytes, or
    /// `nil` when the bytes are not a usable image within the
    /// limits. Small single-frame images at or under the target
    /// side pass through unchanged (the DisplayThumbnail rule
    /// list previews rely on). PDF input is refused unless
    /// `allowPDF` is set, in which case the first page is
    /// rendered at the target side.
    static func thumbnailData(from data: Data, maxSide: Int, allowPDF: Bool = false) -> Data? {
        guard maxSide > 0, !data.isEmpty, data.count <= maximumInputBytes else { return nil }
        if allowPDF, data.prefix(4) == Data("%PDF".utf8) {
            return pdfThumbnailData(from: data, maxSide: maxSide)
        }
        guard let source = CGImageSourceCreateWithData(
            data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        if let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = metadata[kCGImagePropertyPixelWidth] as? Int,
           let height = metadata[kCGImagePropertyPixelHeight] as? Int {
            guard width > 0, height > 0, width * height <= maximumInputPixels else { return nil }
            if (1...maxSide).contains(width), (1...maxSide).contains(height),
               CGImageSourceGetCount(source) == 1, data.count <= 512 * 1024 {
                return data
            }
        }
        guard let image = thumbnailImage(from: source, maxSide: maxSide) else { return nil }
        return pngData(from: image)
    }

    /// Bounded thumbnail PNG for an image file on disk, or
    /// `nil` when the file is not a decodable image. Decoding
    /// goes through the ImageIO thumbnail path, so a large
    /// source file is never fully decoded into memory first.
    static func thumbnailData(fromFile url: URL, maxSide: Int) -> Data? {
        guard maxSide > 0,
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size > 0, size <= maximumInputBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = thumbnailImage(from: source, maxSide: maxSide)
        else { return nil }
        return pngData(from: image)
    }

    // MARK: Decoded thumbnail image

    /// A decoded thumbnail image (at most `maxSide` on its
    /// longest side) for in-memory bytes, or `nil` when the
    /// bytes are not a usable image within the limits.
    static func thumbnailImage(from data: Data, maxSide: Int) -> CGImage? {
        guard maxSide > 0, !data.isEmpty, data.count <= maximumInputBytes,
              let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return thumbnailImage(from: source, maxSide: maxSide)
    }

    private static func thumbnailImage(from source: CGImageSource, maxSide: Int) -> CGImage? {
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("LilaImageThumbnail", id: trace.makeSignpostID())
        defer { trace.endInterval("LilaImageThumbnail", interval) }
        let side = min(maxSide, maximumThumbnailSide)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary), max(image.width, image.height) <= side else { return nil }
        return image
    }

    // MARK: PDF first page

    /// Renders the first page of a PDF at most `maxSide` points
    /// on its longest side onto white, as PNG. Only used when a
    /// caller explicitly allows PDF input.
    private static func pdfThumbnailData(from data: Data, maxSide: Int) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let bounds = page.getBoxRect(.mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(1, CGFloat(maxSide) / max(bounds.width, bounds.height))
        let width = max(1, Int(bounds.width * scale))
        let height = max(1, Int(bounds.height * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return pngData(from: image)
    }

    // MARK: Encoding

    static func pngData(from image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

/// Decoded-image loading for remote icons (P0-4/P0-5): one
/// shared PreviewImageCache, one in-flight fetch per
/// (URL, target side), thumbnails produced by LilaImageService
/// off the main actor. Views read the decoded image back
/// instead of decoding in their bodies or re-downloading
/// through AsyncImage on every appearance.
@MainActor
final class LilaImageLoader {
    static let shared = LilaImageLoader()

    /// The shared decoded-image cache (bounded by
    /// PreviewImageCache's own count/byte limits).
    let cache = PreviewImageCache(maxCount: 120, maxDecodedBytes: 64 * 1024 * 1024)
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    static func cacheKey(for url: URL, maxSide: Int) -> String {
        "\(url.absoluteString)#\(maxSide)"
    }

    /// The cached decoded image for a URL, or `nil` when it has
    /// not been loaded yet. Cheap: safe to call from a view body.
    func cachedImage(for url: URL, maxSide: Int) -> UIImage? {
        cache.image(for: Self.cacheKey(for: url, maxSide: maxSide))
    }

    /// Loads (or returns the cached) decoded thumbnail for a
    /// remote image. Concurrent loads of the same URL share one
    /// fetch; failures return `nil` and are not cached, so a
    /// later appearance can retry.
    func image(for url: URL, maxSide: Int) async -> UIImage? {
        let key = Self.cacheKey(for: url, maxSide: maxSide)
        if let cached = cache.image(for: key) { return cached }
        if let existing = inFlight[key] { return await existing.value }
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let thumbnail = LilaImageService.thumbnailData(from: data, maxSide: maxSide)
            else { return nil }
            return UIImage(data: thumbnail)
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { cache.store(image, for: key) }
        return image
    }
}

/// A remote icon read through the shared pipeline cache:
/// shows the decoded image when loaded, the same dashed-app
/// placeholder AsyncImage showed otherwise.
struct LilaCachedRemoteImage: View {
    let url: URL
    var maxSide: Int = 160
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "app.dashed").foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            if let cached = LilaImageLoader.shared.cachedImage(for: url, maxSide: maxSide) {
                image = cached
            } else {
                image = await LilaImageLoader.shared.image(for: url, maxSide: maxSide)
            }
        }
    }
}
