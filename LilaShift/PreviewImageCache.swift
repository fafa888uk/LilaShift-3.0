// SPDX-License-Identifier: GPL-3.0-only
// Preview image cache (Stage 9, TASKBOOK §8.2).
//
// A view body must never re-decode the same preview bytes on every
// render: `UIImage(data:)` in a body decodes again each time the
// view re-evaluates. This cache holds the decoded image once per
// key — the decode itself runs in a detached task at the call site
// (see `CustomizationModel.loadPreviews`), and the view reads the
// decoded image back from here instead of decoding in its body.
//
// Main-actor isolated: owners (models) and readers (views) are all
// main-actor, so no locking is needed. The stored images are
// thumbnails; the cache holds at most one image per preview key and
// drops entries when the underlying preview is deleted.
//
// The cache is bounded by count and estimated decoded pixel bytes.
// Storing past either limit evicts the oldest-stored key first;
// a same-cost replacement does not invalidate unrelated keys. A memory
// warning drops everything: the thumbnails are re-decodable from
// the stored bytes on the next load, so dropping them loses no
// data, only a decode.
import UIKit

/// Decoded preview images, keyed once and read back by views.
@MainActor
final class PreviewImageCache {
    /// The most images the cache holds. Storing a new key past
    /// this evicts the oldest-stored key (FIFO).
    let maxCount: Int
    let maxDecodedBytes: Int
    private(set) var decodedBytes = 0

    private struct Entry {
        let image: UIImage
        let bytes: Int
    }

    private var images: [AnyHashable: Entry] = [:]
    /// Insertion order of the keys in `images`, oldest first.
    /// Replacing an existing key leaves its position alone.
    private var order: [AnyHashable] = []
    private var memoryWarningObserver: NSObjectProtocol?

    init(maxCount: Int = 40, maxDecodedBytes: Int = 48 * 1024 * 1024) {
        self.maxCount = max(1, maxCount)
        self.maxDecodedBytes = max(1, maxDecodedBytes)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { await MainActor.run { [weak self] in self?.removeAll() } }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    /// The decoded image for a key, or `nil` when it has not been
    /// decoded (or was removed).
    func image<Key: Hashable>(for key: Key) -> UIImage? {
        images[AnyHashable(key)]?.image
    }

    /// Stores a decoded image for a key, replacing any previous
    /// image for that key. Oversize images are never retained.
    func store<Key: Hashable>(_ image: UIImage, for key: Key) {
        let hashable = AnyHashable(key)
        guard let bytes = Self.estimatedCost(image, limit: maxDecodedBytes) else {
            remove(for: hashable)
            return
        }
        if let old = images.removeValue(forKey: hashable) {
            decodedBytes -= old.bytes
        } else {
            order.append(hashable)
        }
        // Preserve the replacement's original position, but never evict
        // the image currently being installed to make room for itself.
        while order.count > maxCount || decodedBytes > maxDecodedBytes - bytes {
            guard let index = order.firstIndex(where: { $0 != hashable }) else { break }
            let oldest = order.remove(at: index)
            if let dropped = images.removeValue(forKey: oldest) { decodedBytes -= dropped.bytes }
        }
        images[hashable] = Entry(image: image, bytes: bytes)
        decodedBytes += bytes
    }

    /// Drops the image for one key.
    func remove<Key: Hashable>(for key: Key) {
        let hashable = AnyHashable(key)
        if let entry = images.removeValue(forKey: hashable) { decodedBytes -= entry.bytes }
        order.removeAll { $0 == hashable }
    }

    /// Drops all stored images.
    func removeAll() {
        images.removeAll()
        order.removeAll()
        decodedBytes = 0
    }

    /// The number of stored images (tests and diagnostics only).
    var count: Int { images.count }

    private static func estimatedCost(_ image: UIImage, limit: Int) -> Int? {
        var total = 0
        for frame in image.images ?? [image] {
            let bytes: Int?
            if let raster = frame.cgImage {
                let (value, overflow) = raster.bytesPerRow.multipliedReportingOverflow(by: raster.height)
                bytes = overflow ? nil : value
            } else {
                let width = ceil(Double(frame.size.width * frame.scale))
                let height = ceil(Double(frame.size.height * frame.scale))
                bytes = Int(exactly: width * height * 4)
            }
            guard let bytes, bytes > 0, bytes <= limit - total else { return nil }
            total += bytes
        }
        return total > 0 ? total : nil
    }
}
