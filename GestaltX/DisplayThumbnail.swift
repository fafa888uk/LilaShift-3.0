// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// For list previews only. Never replace a stored/imported original with
/// this rendition. Runs on the caller's worker (e.g. CustomizationStore).
enum DisplayThumbnail {
    static func bytes(_ input: Data, maxSide: Int = 512) -> Data? {
        guard maxSide > 0,
              let source = CGImageSourceCreateWithData(input as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        if let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = metadata[kCGImagePropertyPixelWidth] as? Int,
           let height = metadata[kCGImagePropertyPixelHeight] as? Int,
           (1...maxSide).contains(width), (1...maxSide).contains(height),
           CGImageSourceGetCount(source) == 1, input.count <= 512 * 1024 {
            return input
        }
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("DownsampleDisplayThumbnail", id: trace.makeSignpostID())
        defer { trace.endInterval("DownsampleDisplayThumbnail", interval) }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary), max(image.width, image.height) <= maxSide else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
