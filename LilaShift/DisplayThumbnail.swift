// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// For list previews only. Never replace a stored/imported original with
/// this rendition. Runs on the caller's worker (e.g. CustomizationStore).
///
/// Kept as a thin facade over the single image pipeline
/// (P0-5, `LilaImageService`): the bounds, passthrough rule and
/// output are the pipeline's, so this entry point and every
/// other consumer produce identical thumbnails.
enum DisplayThumbnail {
    static func bytes(_ input: Data, maxSide: Int = 512) -> Data? {
        LilaImageService.thumbnailData(from: input, maxSide: maxSide)
    }
}
