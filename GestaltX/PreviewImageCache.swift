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
// Capacity (LilaShift 5.1.2 stage 6, TASKBOOK §7.2): the cache is
// bounded — at most `maxCount` images (40 by default, far above the
// number of thumbnails visible at once). Storing a new key past
// the limit evicts the oldest-stored key first (FIFO); replacing
// the image for an existing key never evicts anything. A memory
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

    private var images: [AnyHashable: UIImage] = [:]
    /// Insertion order of the keys in `images`, oldest first.
    /// Replacing an existing key leaves its position alone.
    private var order: [AnyHashable] = []
    private var memoryWarningObserver: NSObjectProtocol?

    init(maxCount: Int = 40) {
        self.maxCount = max(1, maxCount)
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
        images[AnyHashable(key)]
    }

    /// Stores a decoded image for a key, replacing any previous
    /// image for that key. Storing a new key past `maxCount`
    /// evicts the oldest-stored key first.
    func store<Key: Hashable>(_ image: UIImage, for key: Key) {
        let hashable = AnyHashable(key)
        if images[hashable] == nil {
            order.append(hashable)
            while order.count > maxCount, let oldest = order.first {
                order.removeFirst()
                images.removeValue(forKey: oldest)
            }
        }
        images[hashable] = image
    }

    /// Drops the image for one key.
    func remove<Key: Hashable>(for key: Key) {
        let hashable = AnyHashable(key)
        images.removeValue(forKey: hashable)
        order.removeAll { $0 == hashable }
    }

    /// Drops all stored images.
    func removeAll() {
        images.removeAll()
        order.removeAll()
    }

    /// The number of stored images (tests and diagnostics only).
    var count: Int { images.count }
}
