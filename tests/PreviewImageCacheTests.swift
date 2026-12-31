// SPDX-License-Identifier: GPL-3.0-only
// PreviewImageCache tests (Stage 9, TASKBOOK §8.2).
//
// These pin the cache contract the views rely on: a stored image is
// returned for its key (so the body never re-decodes), a miss
// returns nil, storing replaces, and removals drop exactly what
// they claim. The decode itself is not tested here —
// `UIImage(data:)` is Apple's API; the cache's job is to hold the
// decoded result once.
import UIKit
import ImageIO
import XCTest
@testable import GestaltX

final class PreviewImageCacheTests: XCTestCase {
    private actor Probe {
        private var open = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var calls = 0
        func fetch() async {
            calls += 1
            if !open { await withCheckedContinuation { waiting.append($0) } }
        }
        func release() {
            open = true
            for waiter in waiting { waiter.resume() }
            waiting.removeAll()
        }
    }

    func testSizeChecksDoNotOverflowOrAcceptEmptyImages() {
        XCTAssertTrue(LilaImageService.validDimensions(width: 10_000, height: 12_000))
        XCTAssertFalse(LilaImageService.validDimensions(width: Int.max, height: 2))
        XCTAssertFalse(LilaImageService.validDimensions(width: 47, height: Int.max))
        XCTAssertFalse(LilaImageService.validDimensions(width: -1, height: 1))
        XCTAssertFalse(LilaImageService.validDimensions(width: 1, height: 0))
        XCTAssertNil(LilaImageService.thumbnailImage(from: Data(), maxSide: 160))
    }

    @MainActor
    func testRemoteGalleryCoalescesLimitsAndCancelsQueuedWork() async throws {
        let probe = Probe()
        // Never leave the test runner suspended when a waiter regresses.
        let watchdog = Task {
            try await Task.sleep(for: .seconds(5))
            await probe.release()
        }
        defer { watchdog.cancel() }
        let raster = try testImage()
        let loader = LilaImageLoader(parallelism: 1) { _, _ in
            await probe.fetch()
            return raster
        }
        let url = try XCTUnwrap(URL(string: "https://example.org/icon.png"))
        let unsafe = try XCTUnwrap(URL(string: "http://example.org/download.png"))
        let rejected = await loader.image(for: unsafe, maxSide: 160)
        XCTAssertNil(rejected)
        let first = Task { await loader.image(for: url, maxSide: 160) }
        let limit = ContinuousClock.now.advanced(by: .seconds(3))
        while await probe.calls == 0, ContinuousClock.now < limit { await Task.yield() }
        let second = Task { await loader.image(for: url, maxSide: 160) }
        let large = Task { await loader.image(for: url, maxSide: 512) }
        let obsolete = Task { await loader.image(for: url, maxSide: 320) }
        for _ in 0..<12 { await Task.yield() }
        obsolete.cancel()
        let abandoned = await obsolete.value
        XCTAssertNil(abandoned)
        let before = await probe.calls
        XCTAssertEqual(before, 1)
        await probe.release()
        let a = await first.value
        let b = await second.value
        let c = await large.value
        XCTAssertTrue(a === raster && b === raster && c === raster)
        XCTAssertNil(loader.cachedImage(for: url, maxSide: 320))
        let hit = await loader.image(for: url, maxSide: 160)
        XCTAssertTrue(hit === raster)
        let total = await probe.calls
        XCTAssertEqual(total, 2)
    }

    @MainActor
    func testDecodedByteBudgetEvictsBeforeCountLimit() throws {
        let image = try testImage()
        let raster = try XCTUnwrap(image.cgImage)
        let bytes = raster.bytesPerRow * raster.height
        let cache = PreviewImageCache(maxCount: 10, maxDecodedBytes: bytes * 2)
        cache.store(image, for: "a")
        cache.store(image, for: "b")
        cache.store(image, for: "c")
        XCTAssertNil(cache.image(for: "a"))
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.decodedBytes, bytes * 2)
        cache.remove(for: "b")
        XCTAssertEqual(cache.decodedBytes, bytes)
        let tooSmall = PreviewImageCache(maxDecodedBytes: max(1, bytes - 1))
        tooSmall.store(image, for: "image")
        XCTAssertEqual(tooSmall.count, 0)
    }

    @MainActor
    func testDisplayOnlyPreviewDownsamplesWithoutChangingInput() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 600), format: format)
        let input = renderer.pngData { context in
            context.cgContext.setFillColor(UIColor.blue.cgColor)
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
        }
        let preview = try XCTUnwrap(DisplayThumbnail.bytes(input))
        let image = try XCTUnwrap(UIImage(data: preview)?.cgImage)
        XCTAssertEqual(max(image.width, image.height), 512)
        XCTAssertEqual(UIImage(data: input)?.cgImage?.width, 1200)
    }

    /// A 1×1 transparent PNG, decoded once per test file run.
    private func testImage() throws -> UIImage {
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let data = try XCTUnwrap(Data(base64Encoded: base64), "Test PNG must decode from base64")
        return try XCTUnwrap(UIImage(data: data), "Test PNG must decode to an image")
    }

    @MainActor
    func testStoreAndLookupReturnsSameImage() throws {
        let cache = PreviewImageCache()
        let image = try testImage()
        cache.store(image, for: UUID())
        // A fresh UUID key misses; the stored key hits with the
        // identical image instance (no second decode).
        XCTAssertNil(cache.image(for: UUID()), "An unknown key misses")
        let key = UUID()
        cache.store(image, for: key)
        XCTAssertTrue(cache.image(for: key) === image, "Lookup returns the stored image instance")
    }

    @MainActor
    func testLookupMissReturnsNil() {
        let cache = PreviewImageCache()
        XCTAssertNil(cache.image(for: "never-stored"), "A miss returns nil, never a placeholder")
        XCTAssertEqual(cache.count, 0, "A miss stores nothing")
    }

    @MainActor
    func testStoreReplacesPreviousImage() throws {
        let cache = PreviewImageCache()
        let first = try testImage()
        let second = try testImage()
        let key = "pack"
        cache.store(first, for: key)
        cache.store(second, for: key)
        XCTAssertTrue(cache.image(for: key) === second, "Storing replaces the previous image for the key")
        XCTAssertEqual(cache.count, 1, "Replacing does not add a second entry")
    }

    @MainActor
    func testRemoveDropsOneKey() throws {
        let cache = PreviewImageCache()
        let image = try testImage()
        cache.store(image, for: "a")
        cache.store(image, for: "b")
        cache.remove(for: "a")
        XCTAssertNil(cache.image(for: "a"), "The removed key misses")
        XCTAssertNotNil(cache.image(for: "b"), "Other keys are untouched")
        XCTAssertEqual(cache.count, 1)
    }

    @MainActor
    func testRemoveAllDropsEverything() throws {
        let cache = PreviewImageCache()
        let image = try testImage()
        cache.store(image, for: "a")
        cache.store(image, for: "b")
        cache.removeAll()
        XCTAssertNil(cache.image(for: "a"))
        XCTAssertNil(cache.image(for: "b"))
        XCTAssertEqual(cache.count, 0)
    }

    @MainActor
    func testCountTracksStoredImages() throws {
        let cache = PreviewImageCache()
        let image = try testImage()
        XCTAssertEqual(cache.count, 0)
        cache.store(image, for: UUID())
        cache.store(image, for: UUID())
        XCTAssertEqual(cache.count, 2, "Two distinct keys store two images")
    }

    // MARK: - Capacity (stage 6, TASKBOOK §7.2)

    @MainActor
    func testStorePastCapacityEvictsOldestFirst() throws {
        let cache = PreviewImageCache(maxCount: 3)
        let image = try testImage()
        cache.store(image, for: "a")
        cache.store(image, for: "b")
        cache.store(image, for: "c")
        cache.store(image, for: "d")
        XCTAssertEqual(cache.count, 3, "The cache never holds more than maxCount images")
        XCTAssertNil(cache.image(for: "a"), "The oldest-stored key is evicted first")
        XCTAssertNotNil(cache.image(for: "b"))
        XCTAssertNotNil(cache.image(for: "c"))
        XCTAssertNotNil(cache.image(for: "d"))
    }

    @MainActor
    func testReplaceDoesNotEvict() throws {
        let cache = PreviewImageCache(maxCount: 2)
        let first = try testImage()
        let second = try testImage()
        cache.store(first, for: "a")
        cache.store(first, for: "b")
        cache.store(second, for: "a")
        XCTAssertEqual(cache.count, 2, "Replacing a key evicts nothing")
        XCTAssertTrue(cache.image(for: "a") === second, "The replacement is what is stored")
        XCTAssertNotNil(cache.image(for: "b"))
    }

    @MainActor
    func testRemoveDropsKeyFromEvictionOrder() throws {
        let cache = PreviewImageCache(maxCount: 2)
        let image = try testImage()
        cache.store(image, for: "a")
        cache.store(image, for: "b")
        cache.remove(for: "a")
        cache.store(image, for: "c")
        cache.store(image, for: "d")
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache.image(for: "b"), "The oldest surviving key is evicted, not the removed one")
        XCTAssertNotNil(cache.image(for: "c"))
        XCTAssertNotNil(cache.image(for: "d"))
    }

    @MainActor
    func testCapacityClampsToAtLeastOne() {
        XCTAssertEqual(PreviewImageCache(maxCount: 0).maxCount, 1)
        XCTAssertEqual(PreviewImageCache().maxCount, 40, "The default bound stays small")
    }

    @MainActor
    func testMemoryWarningDropsEverything() async throws {
        let cache = PreviewImageCache()
        let image = try testImage()
        cache.store(image, for: "a")
        cache.store(image, for: "b")
        NotificationCenter.default.post(
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        // The cache clears on the main queue; wait until the drop
        // lands instead of assuming a delivery tick.
        let deadline = Date().addingTimeInterval(2)
        while cache.count != 0, Date() < deadline {
            await Task.yield()
        }
        XCTAssertEqual(cache.count, 0, "A memory warning drops every cached image")
        XCTAssertNil(cache.image(for: "a"))
        XCTAssertNil(cache.image(for: "b"))
    }
}
