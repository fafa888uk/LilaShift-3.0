// SPDX-License-Identifier: GPL-3.0-only
// Stage 8: personal wallpaper library — crop math, format
// conversion, store round-trips, Photos-export boundary, and the
// in-app home background setting. The Photos export is tested
// through a recording fake: no test ever claims a real Photos
// write.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GestaltX

final class WallpaperLibraryTests: XCTestCase {
    private let fm = FileManager.default

    // MARK: - Image fixtures

    private func makePNG(width: Int, height: Int, red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, context.makeImage()!, nil)
        XCTAssert(CGImageDestinationFinalize(writer))
        return data as Data
    }

    private func makeJPEG(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, context.makeImage()!, nil)
        XCTAssert(CGImageDestinationFinalize(writer))
        return data as Data
    }

    private func decodedSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private func tempStorage() throws -> URL {
        let storage = fm.temporaryDirectory.appendingPathComponent("GX-WallpaperLibrary-\(UUID().uuidString)")
        try fm.createDirectory(at: storage, withIntermediateDirectories: false)
        return storage
    }

    // MARK: - Crop math

    func testAspectFillCropWideSourceForTallTarget() {
        let crop = WallpaperCropSuggestions.aspectFillCrop(for: CGSize(width: 2000, height: 1000), targetAspectRatio: 9.0 / 19.5)
        XCTAssertEqual(crop.height, 1000, accuracy: 0.001)
        XCTAssertEqual(crop.width, 1000 * 9.0 / 19.5, accuracy: 0.001)
        XCTAssertEqual(crop.origin.x, (2000 - crop.width) / 2, accuracy: 0.001)
        XCTAssertEqual(crop.origin.y, 0, accuracy: 0.001)
    }

    func testAspectFillCropTallSourceForWideTarget() {
        let crop = WallpaperCropSuggestions.aspectFillCrop(for: CGSize(width: 1000, height: 2000), targetAspectRatio: 19.5 / 9.0)
        XCTAssertEqual(crop.width, 1000, accuracy: 0.001)
        XCTAssertEqual(crop.height, 1000 * 9.0 / 19.5, accuracy: 0.001)
        XCTAssertEqual(crop.origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(crop.origin.y, (2000 - crop.height) / 2, accuracy: 0.001)
    }

    func testAspectFillCropSquareIsCentered() {
        let crop = WallpaperCropSuggestions.aspectFillCrop(for: CGSize(width: 1000, height: 2000), targetAspectRatio: 1)
        XCTAssertEqual(crop, CGRect(x: 0, y: 500, width: 1000, height: 1000))
    }

    func testAspectFillCropDegenerateInputReturnsZero() {
        XCTAssertEqual(WallpaperCropSuggestions.aspectFillCrop(for: .zero, targetAspectRatio: 9.0 / 19.5), .zero)
        XCTAssertEqual(WallpaperCropSuggestions.aspectFillCrop(for: CGSize(width: 100, height: 100), targetAspectRatio: 0), .zero)
        XCTAssertEqual(WallpaperCropSuggestions.aspectFillCrop(for: CGSize(width: -10, height: 100), targetAspectRatio: 1), .zero)
    }

    func testScreenPixelsUseTheAttachedDisplayAndPreserveOrientation() {
        let landscape = CGSize(width: 2556, height: 1179)
        let portrait = CGSize(width: 1179, height: 2556)
        XCTAssertEqual(WallpaperCropSuggestions.portraitPixels(landscape), portrait)
        XCTAssertEqual(WallpaperCropSuggestions.portraitPixels(portrait), portrait)
        XCTAssertNil(WallpaperCropSuggestions.portraitPixels(.zero))
        XCTAssertNil(WallpaperCropSuggestions.portraitPixels(CGSize(width: CGFloat.nan, height: 1179)))
    }

    func testSuggestionsForDeviceHaveThreeOrientations() {
        let suggestions = WallpaperCropSuggestions.suggestions(
            for: CGSize(width: 1206, height: 2622),
            targetPixelSize: CGSize(width: 1320, height: 2868), deviceName: "iPhone 17 Pro Max")
        XCTAssertEqual(suggestions.count, 3)
        XCTAssertEqual(suggestions.map(\.orientation),
                       [.portrait, .landscape, .square])
        for suggestion in suggestions {
            XCTAssertTrue(suggestion.crop.width >= 1 && suggestion.crop.height >= 1)
            XCTAssertTrue(suggestion.crop.minX >= 0 && suggestion.crop.minY >= 0)
            XCTAssertTrue(suggestion.crop.maxX <= 1206.001 && suggestion.crop.maxY <= 2622.001)
            let cropAspect = suggestion.crop.width / suggestion.crop.height
            let targetAspect = CGFloat(suggestion.targetWidth) / CGFloat(suggestion.targetHeight)
            XCTAssertEqual(cropAspect, targetAspect, accuracy: 0.01)
        }
        // The source is smaller than the Pro Max screen: the
        // portrait suggestion honestly reports the upscale.
        XCTAssertTrue(suggestions[0].needsUpscale)
        XCTAssertEqual(suggestions[0].targetWidth, 1320)
        XCTAssertEqual(suggestions[0].targetHeight, 2868)
    }

    func testSuggestionsLargeSourceNeedsNoUpscale() {
        let suggestions = WallpaperCropSuggestions.suggestions(
            for: CGSize(width: 4000, height: 3000),
            targetPixelSize: CGSize(width: 1206, height: 2622), deviceName: "iPhone 17")
        XCTAssertFalse(suggestions[0].needsUpscale)
    }

    func testSuggestionsDegenerateInputReturnsEmpty() {
        XCTAssertTrue(WallpaperCropSuggestions.suggestions(
            for: .zero, targetPixelSize: CGSize(width: 1206, height: 2622), deviceName: "iPhone 17").isEmpty)
        XCTAssertTrue(WallpaperCropSuggestions.suggestions(
            for: CGSize(width: 100, height: 100), targetPixelSize: .zero, deviceName: "iPhone 17").isEmpty)
    }

    func testKnownDevicesHaveSaneSizes() {
        XCTAssertFalse(WallpaperDevice.knownDevices.isEmpty)
        for device in WallpaperDevice.knownDevices {
            XCTAssertGreaterThan(device.width, 0)
            XCTAssertGreaterThan(device.height, device.width, "\(device.name) must be portrait")
            let aspect = CGFloat(device.height) / CGFloat(device.width)
            XCTAssertGreaterThan(aspect, 1.5)
            XCTAssertLessThan(aspect, 2.5)
        }
        // Researched values (Apple tech specs, 2026-11): the Air is
        // 1260 × 2736, not the 1206 × 2622 of the 17 / 17 Pro.
        XCTAssertTrue(WallpaperDevice.knownDevices.contains(
            WallpaperDevice(name: "iPhone Air", width: 1260, height: 2736)))
        XCTAssertTrue(WallpaperDevice.knownDevices.contains(
            WallpaperDevice(name: "iPhone 17 Pro Max", width: 1320, height: 2868)))
        XCTAssertTrue(WallpaperDevice.knownDevices.contains(
            WallpaperDevice(name: "iPhone 17", width: 1206, height: 2622)))
    }

    // MARK: - Format conversion

    func testConvertPngToJpeg() {
        let png = makePNG(width: 64, height: 48)
        guard let jpeg = WallpaperImageConversion.convert(png, to: .jpeg) else {
            return XCTFail("PNG to JPEG conversion returned nil")
        }
        XCTAssertTrue(jpeg.starts(with: [0xFF, 0xD8, 0xFF] as [UInt8]))
        XCTAssertEqual(decodedSize(of: jpeg)?.width, 64)
        XCTAssertEqual(decodedSize(of: jpeg)?.height, 48)
    }

    func testConvertJpegToPng() {
        let jpeg = makeJPEG(width: 48, height: 64)
        guard let png = WallpaperImageConversion.convert(jpeg, to: .png) else {
            return XCTFail("JPEG to PNG conversion returned nil")
        }
        XCTAssertTrue(png.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] as [UInt8]))
        XCTAssertEqual(decodedSize(of: png)?.width, 48)
        XCTAssertEqual(decodedSize(of: png)?.height, 64)
    }

    func testConvertDownsamplesToMaxPixelSize() {
        let png = makePNG(width: 400, height: 300)
        guard let small = WallpaperImageConversion.convert(png, to: .png, maxPixelSize: 100) else {
            return XCTFail("Downsampled conversion returned nil")
        }
        let size = decodedSize(of: small)
        XCTAssertEqual(size?.width, 100)
        XCTAssertEqual(size?.height, 75)
    }

    func testConvertHeicOutputIsNotOffered() {
        let png = makePNG(width: 32, height: 32)
        XCTAssertNil(WallpaperImageConversion.convert(png, to: .heic))
        XCTAssertNil(WallpaperImageConversion.convert(png, to: .unsupported))
    }

    func testConvertInvalidDataReturnsNil() {
        XCTAssertNil(WallpaperImageConversion.convert(Data("not an image".utf8), to: .png))
        XCTAssertNil(WallpaperImageConversion.convert(Data(), to: .jpeg))
    }

    func testRenderCropProducesTargetSize() {
        let png = makePNG(width: 400, height: 800)
        let crop = WallpaperCropSuggestions.aspectFillCrop(
            for: CGSize(width: 400, height: 800), targetAspectRatio: 1206.0 / 2622.0)
        guard let rendered = WallpaperImageConversion.renderCrop(
            png, crop: crop, targetSize: CGSize(width: 1206, height: 2622), format: .png) else {
            return XCTFail("Crop render returned nil")
        }
        XCTAssertEqual(decodedSize(of: rendered)?.width, 1206)
        XCTAssertEqual(decodedSize(of: rendered)?.height, 2622)
    }

    func testRenderCropSquareTarget() {
        let png = makePNG(width: 800, height: 400)
        let crop = WallpaperCropSuggestions.aspectFillCrop(for: CGSize(width: 800, height: 400), targetAspectRatio: 1)
        guard let rendered = WallpaperImageConversion.renderCrop(
            png, crop: crop, targetSize: CGSize(width: 500, height: 500), format: .jpeg) else {
            return XCTFail("Square crop render returned nil")
        }
        XCTAssertEqual(decodedSize(of: rendered)?.width, 500)
        XCTAssertEqual(decodedSize(of: rendered)?.height, 500)
        XCTAssertTrue(rendered.starts(with: [0xFF, 0xD8, 0xFF] as [UInt8]))
    }

    func testRenderCropRejectsBadInput() {
        let png = makePNG(width: 64, height: 64)
        XCTAssertNil(WallpaperImageConversion.renderCrop(
            png, crop: .zero, targetSize: CGSize(width: 100, height: 100), format: .png))
        XCTAssertNil(WallpaperImageConversion.renderCrop(
            png, crop: CGRect(x: 0, y: 0, width: 64, height: 64),
            targetSize: CGSize(width: 100, height: 100), format: .heic))
        XCTAssertNil(WallpaperImageConversion.renderCrop(
            Data("junk".utf8), crop: CGRect(x: 0, y: 0, width: 10, height: 10),
            targetSize: CGSize(width: 100, height: 100), format: .png))
    }

    // MARK: - Store

    func testImportAndListRoundTrip() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let png = makePNG(width: 64, height: 48)
        let entry = try await store.importImage(png, name: "Sunset", category: .nature)
        XCTAssertEqual(entry.name, "Sunset")
        XCTAssertEqual(entry.category, .nature)
        XCTAssertFalse(entry.isFavorite)
        XCTAssertEqual(entry.format, .png)
        XCTAssertEqual(entry.width, 64)
        XCTAssertEqual(entry.height, 48)
        XCTAssertEqual(entry.byteCount, png.count)
        XCTAssertEqual(entry.sha256, CustomizationFiles.digest(png))
        let listed = try await store.list()
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed[0], entry)
        let imageData = try await store.imageData(entry.id)
        XCTAssertEqual(imageData, png)
        let thumbnail = try await store.thumbnailData(entry.id)
        XCTAssertNotNil(thumbnail)
        XCTAssertTrue(thumbnail?.starts(with: [0x89, 0x50, 0x4E, 0x47] as [UInt8]) == true)
    }

    func testImportRejectsNonImage() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        do {
            _ = try await store.importImage(Data("not an image".utf8), name: "Bad", category: .other)
            XCTFail("Importing non-image data must throw")
        } catch let failure as CustomizationFailure {
            XCTAssertEqual(failure.key, "This image could not be used. Choose another image.")
        }
        let listedAfterBadImport = try await store.list()
        XCTAssertTrue(listedAfterBadImport.isEmpty)
    }

    func testImportEmptyNameDefaultsToWallpaper() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let entry = try await store.importImage(makePNG(width: 16, height: 16), name: "   ", category: .other)
        XCTAssertEqual(entry.name, L("Wallpaper"))
    }

    func testImportImageFileReadsStagedFile() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let file = fm.temporaryDirectory.appendingPathComponent("GX-Test-\(UUID().uuidString).png")
        defer { try? fm.removeItem(at: file) }
        try makePNG(width: 32, height: 32).write(to: file)
        let entry = try await store.importImageFile(file, name: nil, category: .minimal)
        XCTAssertEqual(entry.name, file.deletingPathExtension().lastPathComponent)
        XCTAssertEqual(entry.category, .minimal)
    }

    func testFavoriteSortsFirst() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let first = try await store.importImage(makePNG(width: 16, height: 16), name: "First", category: .other)
        let second = try await store.importImage(makePNG(width: 16, height: 16, red: 0, green: 1), name: "Second", category: .other)
        _ = try await store.setFavorite(second.id, isFavorite: true)
        let listed = try await store.list()
        XCTAssertEqual(listed.map(\.id), [second.id, first.id])
        _ = try await store.setCategory(first.id, category: .gradient)
        let listedAfterCategoryChange = try await store.list()
        XCTAssertEqual(listedAfterCategoryChange.first(where: { $0.id == first.id })?.category, .gradient)
    }

    func testRenameValidation() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let entry = try await store.importImage(makePNG(width: 16, height: 16), name: "Old", category: .other)
        let renamed = try await store.rename(entry.id, name: "  New Name  ")
        XCTAssertEqual(renamed.name, "New Name")
        do {
            _ = try await store.rename(entry.id, name: "   ")
            XCTFail("Renaming to a blank name must throw")
        } catch let failure as CustomizationFailure {
            XCTAssertEqual(failure.key, "Give the wallpaper a name of 1–64 characters.")
        }
        do {
            _ = try await store.rename(entry.id, name: String(repeating: "A", count: 65))
            XCTFail("Renaming to a 65-character name must throw")
        } catch {}
    }

    func testDeleteRemovesOnlyItsFolder() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let kept = try await store.importImage(makePNG(width: 16, height: 16), name: "Kept", category: .other)
        let removed = try await store.importImage(makePNG(width: 16, height: 16, red: 0, green: 1), name: "Removed", category: .other)
        try await store.delete(removed.id)
        let listedAfterDelete = try await store.list()
        XCTAssertEqual(listedAfterDelete.map(\.id), [kept.id])
        // Deleting again is a no-op, not an error.
        try await store.delete(removed.id)
        let listedAfterSecondDelete = try await store.list()
        XCTAssertEqual(listedAfterSecondDelete.count, 1)
    }

    func testImageDataRefusesTamperedBytes() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let entry = try await store.importImage(makePNG(width: 16, height: 16), name: "Tamper", category: .other)
        let folder = storage.appendingPathComponent(entry.id.uuidString, isDirectory: true)
        try Data(repeating: 0, count: 64).write(to: folder.appendingPathComponent("Original.png"))
        do {
            _ = try await store.imageData(entry.id)
            XCTFail("Tampered bytes must be refused")
        } catch let failure as CustomizationFailure {
            XCTAssertEqual(failure.key, "This wallpaper is damaged. Delete it and import it again.")
        }
    }

    func testUnknownCategoryFallsBackToOther() throws {
        let dict: [String: Any] = [
            "id": UUID().uuidString, "name": "Mystery", "category": "bogus-category",
            "isFavorite": false, "format": "png", "width": 10, "height": 10,
            "byteCount": 100, "sha256": "abc", "createdAt": Date(),
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        let entry = try PropertyListDecoder().decode(WallpaperLibraryEntry.self, from: data)
        XCTAssertEqual(entry.category, .other)
    }

    func testListSkipsCorruptFolders() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let good = try await store.importImage(makePNG(width: 16, height: 16), name: "Good", category: .other)
        let broken = storage.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: broken, withIntermediateDirectories: false)
        try Data("junk".utf8).write(to: broken.appendingPathComponent("Entry.plist"))
        let listedWithBrokenEntry = try await store.list()
        XCTAssertEqual(listedWithBrokenEntry.map(\.id), [good.id])
    }

    // MARK: - Creation studio

    func testCreationSearchCombinesTermsCategoryFavoritesAndStableSort() throws {
        let firstID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let nextID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let oldest = WallpaperLibraryEntry(
            id: firstID, name: "Frame 2", category: .nature, isFavorite: true, format: .png,
            width: 80, height: 60, byteCount: 1250, sha256: "a", createdAt: Date(timeIntervalSince1970: 100))
        var twin = oldest
        twin.id = nextID
        var latest = oldest
        latest.id = UUID()
        latest.name = "Frame 10"
        latest.category = .city
        latest.isFavorite = false
        latest.format = .jpeg
        latest.byteCount = 1500
        latest.createdAt = Date(timeIntervalSince1970: 200)
        let entries = [latest, twin, oldest]
        var query = WallpaperLibraryQuery()
        XCTAssertEqual(query.results(in: entries).map(\.id), [firstID, nextID, latest.id])
        query.sort = .newest
        XCTAssertEqual(query.results(in: entries).first?.id, latest.id)
        query.sort = .name
        XCTAssertEqual(query.results(in: entries).map(\.id), [firstID, nextID, latest.id])
        query.sort = .largest
        XCTAssertEqual(query.results(in: entries).first?.id, latest.id)
        query.search = "  fRame    png 80x60 "
        query.category = .nature
        query.favoritesOnly = true
        XCTAssertEqual(query.results(in: entries).map(\.id), [firstID, nextID])
        query.category = .city
        XCTAssertTrue(query.results(in: entries).isEmpty)
        query.clearFilters()
        XCTAssertFalse(query.isFiltering)
        XCTAssertEqual(query.sort, .largest)
        query.search = "city jpeg"
        XCTAssertEqual(query.results(in: entries).map(\.id), [latest.id])
        query.favoritesOnly = true
        XCTAssertTrue(query.results(in: entries).isEmpty)
    }

    func testCreationIndexReportsBrokenAndMismatchedRecordsWithoutDeletingAnything() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let png = makePNG(width: 12, height: 16)
        let good = try await store.importImage(png, name: "Original", category: .nature)
        let copied = storage.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let broken = storage.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: copied, withIntermediateDirectories: false)
        try fm.createDirectory(at: broken, withIntermediateDirectories: false)
        let copiedIndex = copied.appendingPathComponent("Entry.plist")
        try fm.copyItem(at: storage.appendingPathComponent(good.id.uuidString).appendingPathComponent("Entry.plist"),
                        to: copiedIndex)
        let index = try await store.index()
        XCTAssertEqual(index.entries.map(\.id), [good.id])
        XCTAssertEqual(index.unreadableCount, 2)
        let model = await WallpaperLibraryModel(store: store)
        await model.load()
        let unreadable = await model.unreadableCount
        let failure = await model.loadFailure
        XCTAssertEqual(unreadable, 2)
        XCTAssertNil(failure)
        XCTAssertTrue(fm.fileExists(atPath: copiedIndex.path))
        XCTAssertTrue(fm.fileExists(atPath: broken.path))
        let original = try await store.imageData(good.id)
        XCTAssertEqual(original, png)
    }

    func testCreationIndexFailureCanRetryWithoutShowingAnEmptyLibrary() async throws {
        let root = try tempStorage()
        defer { try? fm.removeItem(at: root) }
        let storage = root.appendingPathComponent("Library")
        try Data("blocked".utf8).write(to: storage)
        let model = await WallpaperLibraryModel(store: WallpaperLibraryStore(storage: storage))
        await model.load()
        let failure = await model.loadFailure
        let loadedBeforeRetry = await model.hasLoaded
        XCTAssertNotNil(failure)
        XCTAssertFalse(loadedBeforeRetry)
        XCTAssertEqual(try Data(contentsOf: storage), Data("blocked".utf8))
        try fm.removeItem(at: storage)
        await model.load()
        let retriedFailure = await model.loadFailure
        let loadedAfterRetry = await model.hasLoaded
        XCTAssertNil(retriedFailure)
        XCTAssertTrue(loadedAfterRetry)
    }

    func testCreationPickerRejectsEmptyAndOversizedImagesBeforeImport() throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let file = storage.appendingPathComponent("TooLarge.png")
        try Data().write(to: file)
        XCTAssertThrowsError(try WallpaperLibraryStore.readSelectedImage(file)) { error in
            XCTAssertEqual(error as? AppAppearanceValidatedImage.ValidationError, .empty)
        }
        try Data(count: AppAppearanceValidatedImage.maximumBytes + 1).write(to: file)
        XCTAssertThrowsError(try WallpaperLibraryStore.readSelectedImage(file)) { error in
            XCTAssertEqual(error as? AppAppearanceValidatedImage.ValidationError, .tooLarge)
        }
        let valid = makePNG(width: 32, height: 24)
        try valid.write(to: file)
        XCTAssertEqual(try WallpaperLibraryStore.readSelectedImage(file), valid)
        let link = storage.appendingPathComponent("link.png")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        for unsupported in [link, storage] {
            XCTAssertThrowsError(try WallpaperLibraryStore.readSelectedImage(unsupported)) { error in
                XCTAssertEqual(error as? AppAppearanceValidatedImage.ValidationError, .undecodable)
            }
        }
    }

    func testCreationCancelWhileReadingDoesNotCommitOrReportSuccess() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let data = makePNG(width: 32, height: 32)
        let reading = expectation(description: "waiting for the selected file")
        let model = await WallpaperLibraryModel(store: store, fileReader: { _ in
            reading.fulfill()
            // Even a late provider response must not commit after cancellation.
            try? await Task.sleep(for: .seconds(5))
            return data
        })
        let file = storage.appendingPathComponent("Picking.png")
        let job = Task { await model.importFile(file, category: .city) }
        await fulfillment(of: [reading], timeout: 3)
        let initialStep = await model.processingStep
        XCTAssertEqual(initialStep?.completed, 0)
        await model.cancelProcessing()
        await job.value
        let busy = await model.busy
        let finishedStep = await model.processingStep
        let message = await model.message
        let entries = try await store.list()
        XCTAssertFalse(busy)
        XCTAssertNil(finishedStep)
        XCTAssertTrue(entries.isEmpty)
        XCTAssertEqual(message, LilaCopy.localized("已取消处理", "Processing canceled"))
    }

    func testCreationFileImportEditsAndCacheCleanupKeepTheOriginal() async throws {
        let root = try tempStorage()
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Sea.png")
        let png = makePNG(width: 48, height: 32)
        try png.write(to: source)
        let store = WallpaperLibraryStore(storage: root.appendingPathComponent("Library", isDirectory: true))
        let model = await WallpaperLibraryModel(store: store)
        await model.load()
        await model.importFile(source, category: .city)
        let imported = await model.entries
        let entry = try XCTUnwrap(imported.first)
        XCTAssertEqual(entry.name, "Sea")
        XCTAssertEqual(entry.category, .city)
        await model.setFavorite(entry, isFavorite: true)
        await model.setCategory(entry, category: .nature)
        await model.rename(entry, name: "Beach")
        let listed = try await store.list()
        let presented = await model.entries
        XCTAssertEqual(listed, presented)
        XCTAssertEqual(presented.count, 1)
        XCTAssertTrue(presented[0].isFavorite)
        XCTAssertEqual(presented[0].name, "Beach")
        XCTAssertEqual(presented[0].category, .nature)
        let request = WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: .thumbnail)
        let preview = await model.loadPreview(request)
        XCTAssertNotNil(preview)
        await model.clearPreviewCache()
        let cached = await model.cachedPreview(for: request)
        XCTAssertNil(cached)
        let reloaded = await model.loadPreview(request)
        XCTAssertNotNil(reloaded)
        let original = try await store.imageData(entry.id)
        XCTAssertEqual(original, png)
        XCTAssertEqual(try Data(contentsOf: source), png)
    }

    func testCreationShareUsesVerifiedOriginalAndCleansOnlyItsOwnExport() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let original = makeJPEG(width: 32, height: 24)
        let entry = try await store.importImage(original, name: " Sea/Trip:4 ", category: .nature)
        let export = try await store.shareOriginal(entry.id)
        defer { export.cleanUp() }
        XCTAssertEqual(export.url.lastPathComponent, "Sea-Trip-4-wallpaper.jpg")
        XCTAssertEqual(try Data(contentsOf: export.url), original)
        export.cleanUp()
        XCTAssertFalse(fm.fileExists(atPath: export.url.path))
        let saved = try await store.imageData(entry.id)
        XCTAssertEqual(saved, original)
        var longName = entry
        longName.name = String(repeating: "紫", count: 100)
        XCTAssertLessThan(try longName.exportFilename().utf8.count, 255)
        let file = storage.appendingPathComponent(entry.id.uuidString).appendingPathComponent("Original.jpg")
        try Data("unreadable".utf8).write(to: file)
        let model = await WallpaperLibraryModel(store: store)
        let refused = await model.shareOriginal(entry)
        let message = await model.message
        XCTAssertNil(refused)
        XCTAssertNotNil(message)
    }

    func testPortraitCameraImageUsesDisplayedDimensionsAndRetainsOriginalBytes() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let raw = makeJPEG(width: 120, height: 60)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(raw as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let entry = try await store.importImage(data as Data, name: "Portrait", category: .other)
        XCTAssertEqual(entry.pixelSize, CGSize(width: 60, height: 120))
        let original = try await store.imageData(entry.id)
        XCTAssertEqual(original, data as Data)
        let crop = WallpaperCropSuggestions.aspectFillCrop(for: entry.pixelSize, targetAspectRatio: 0.5)
        let output = try await store.croppedImage(entry.id, crop: crop, size: entry.pixelSize, format: .png)
        let dimensions = decodedSize(of: try XCTUnwrap(output))
        XCTAssertEqual(dimensions?.width, 60)
        XCTAssertEqual(dimensions?.height, 120)
    }

    // MARK: - Photos export boundary (recording fake)

    actor FakeWallpaperPhotoExporter: WallpaperPhotoExporting {
        var saved: [(data: Data, filename: String)] = []
        var error: (any Error)?

        func setError(_ error: (any Error)?) {
            self.error = error
        }

        func saveToPhotos(_ data: Data, filename: String) async throws {
            if let error { throw error }
            saved.append((data, filename))
        }
    }

    func testSaveToPhotosRequestsExportWithOriginalBytes() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let fake = FakeWallpaperPhotoExporter()
        let model = await WallpaperLibraryModel(store: store, exporter: fake)
        let png = makePNG(width: 32, height: 24)
        let entry = try await store.importImage(png, name: "Beach", category: .nature)
        await model.saveToPhotos(entry)
        let saved = await fake.saved
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].data, png)
        XCTAssertEqual(saved[0].filename, "Beach-wallpaper.png")
        let message = await model.message
        XCTAssertEqual(message, L("Wallpaper saved to Photos. Set it from Photos (Use as Wallpaper) or with the Shortcuts Set Wallpaper action."))
    }

    func testSaveToPhotosSurfacesExporterError() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let fake = FakeWallpaperPhotoExporter()
        await fake.setError(CustomizationFailure("Allow LilaShift to add photos in Settings, then try again."))
        let model = await WallpaperLibraryModel(store: store, exporter: fake)
        let entry = try await store.importImage(makePNG(width: 16, height: 16), name: "Nope", category: .other)
        await model.saveToPhotos(entry)
        let saved = await fake.saved
        XCTAssertTrue(saved.isEmpty)
        let message = await model.message
        XCTAssertEqual(message, L("Allow LilaShift to add photos in Settings, then try again."))
    }

    func testConvertAndSaveCopyKeepsOriginal() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let fake = FakeWallpaperPhotoExporter()
        let model = await WallpaperLibraryModel(store: store, exporter: fake)
        let entry = try await store.importImage(makePNG(width: 64, height: 48), name: "Original", category: .abstract)
        await model.convertAndSaveCopy(entry, to: .jpeg)
        let listed = try await store.list()
        XCTAssertEqual(listed.count, 2)
        XCTAssertTrue(listed.contains(where: { $0.id == entry.id }))
        XCTAssertTrue(listed.contains(where: { $0.name == "Original (JPEG)" && $0.format == .jpeg }))
    }

    func testSaveCroppedCopyHasTargetSize() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let fake = FakeWallpaperPhotoExporter()
        let model = await WallpaperLibraryModel(store: store, exporter: fake)
        let entry = try await store.importImage(makePNG(width: 400, height: 800), name: "Tall", category: .other)
        let suggestions = WallpaperCropSuggestions.suggestions(
            for: entry.pixelSize, targetPixelSize: CGSize(width: 1206, height: 2622), deviceName: "iPhone 17")
        guard let portrait = suggestions.first(where: { $0.orientation == .portrait }) else {
            return XCTFail("No portrait suggestion")
        }
        await model.saveCroppedCopy(entry, suggestion: portrait, format: .png)
        let listed = try await store.list()
        XCTAssertEqual(listed.count, 2)
        guard let copy = listed.first(where: { $0.id != entry.id }) else {
            return XCTFail("Cropped copy missing")
        }
        XCTAssertEqual(copy.width, 1206)
        XCTAssertEqual(copy.height, 2622)
    }

    // MARK: - Model decoded-preview cache (stage 6, TASKBOOK §7.2)

    func testIndexLoadDefersDecodingUntilDemand() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let fake = FakeWallpaperPhotoExporter()
        let model = await WallpaperLibraryModel(store: store, exporter: fake)
        let entry = try await store.importImage(makePNG(width: 64, height: 48), name: "Cached", category: .abstract)
        let key = WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: .thumbnail)
        await model.load()
        let initiallyCached = await model.cachedPreview(for: key)
        XCTAssertNil(initiallyCached, "Index load must not eagerly decode the library")
        let bytes = try await store.thumbnailData(entry.id)
        XCTAssertNotNil(bytes, "The thumbnail remains on disk")
        let decoded = await model.loadPreview(key)
        let cached = await model.cachedPreview(for: key)
        XCTAssertNotNil(decoded, "Visible demand decodes the thumbnail")
        XCTAssertTrue(decoded === cached, "Re-renders may reuse the same image")
        // fix24: `decoded` is `UIImage?`, so `decoded?.size.width`
        // is `CGFloat?` — there is no `XCTAssertEqual` overload with
        // `accuracy:` for an optional, and the compiler fell back
        // to the `Int` overload and failed (Tests #599, two errors,
        // 0 tests ran). Unwrap with `?? 0` first, the same pattern
        // the other accuracy assertions in this target already use
        // (DVTPortCoreTests, PowerTelemetryTests, W7AppleLensTests).
        XCTAssertEqual(decoded?.size.width ?? 0, 64, accuracy: 1)
        XCTAssertEqual(decoded?.size.height ?? 0, 48, accuracy: 1)
    }

    func testDeleteDropsCachedPreview() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let fake = FakeWallpaperPhotoExporter()
        let model = await WallpaperLibraryModel(store: store, exporter: fake)
        let entry = try await store.importImage(makePNG(width: 64, height: 48), name: "Gone", category: .other)
        let key = WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: .thumbnail)
        await model.load()
        _ = await model.loadPreview(key)
        let cachedAfterLoad = await model.cachedPreview(for: key)
        XCTAssertNotNil(cachedAfterLoad)
        let removed = await model.deleteEntry(entry)
        XCTAssertTrue(removed)
        let cachedAfterDelete = await model.cachedPreview(for: key)
        XCTAssertNil(cachedAfterDelete, "Deleting an entry drops its cached image")
        let staleDemand = await model.loadPreview(key)
        XCTAssertNil(staleDemand)
        let remaining = try await store.list()
        XCTAssertFalse(remaining.contains { $0.id == entry.id })
    }

    func testMissingAndCorruptThumbnailRepairKeepsOriginalAndSharpDetail() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let original = makePNG(width: 1024, height: 768)
        let entry = try await store.importImage(original, name: "Recovery", category: .abstract)
        let url = storage.appendingPathComponent(entry.id.uuidString).appendingPathComponent("Thumbnail.png")
        try fm.removeItem(at: url)
        let small = WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: .thumbnail)
        let detail = WallpaperLibraryPreviewRequest(id: entry.id, digest: entry.sha256, quality: .detail)
        let repairedMissing = try await store.previewImage(small)
        XCTAssertEqual(repairedMissing?.width, 512)
        let missingReplacement = try Data(contentsOf: url)
        try Data("Corrupt preview".utf8).write(to: url)
        let repairedCorrupt = try await store.previewImage(small)
        XCTAssertEqual(repairedCorrupt?.width, 512)
        XCTAssertEqual(try Data(contentsOf: url), missingReplacement)
        let large = try await store.previewImage(detail)
        XCTAssertEqual(large?.width, 1024)
        let afterRepair = try await store.imageData(entry.id)
        XCTAssertEqual(afterRepair, original)
    }

    func testDamagedOriginalCannotBeDisguisedByThumbnailRepair() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let entry = try await store.importImage(makePNG(width: 64, height: 48), name: "Original", category: .other)
        let dir = storage.appendingPathComponent(entry.id.uuidString)
        let thumbnail = dir.appendingPathComponent("Thumbnail.png")
        let original = dir.appendingPathComponent("Original.png")
        let damaged = Data("Corrupt original".utf8)
        try fm.removeItem(at: thumbnail)
        try damaged.write(to: original)
        do {
            _ = try await store.previewImage(.init(id: entry.id, digest: entry.sha256, quality: .thumbnail))
            XCTFail("Repair must not use a damaged original")
        } catch {
            XCTAssertFalse(fm.fileExists(atPath: thumbnail.path))
            XCTAssertEqual(try Data(contentsOf: original), damaged)
        }
    }

    func testEvictedThumbnailLoadsAgainOnDemand() async throws {
        let storage = try tempStorage()
        defer { try? fm.removeItem(at: storage) }
        let store = WallpaperLibraryStore(storage: storage)
        let model = await WallpaperLibraryModel(store: store, maxPreviewCount: 1)
        let a = try await store.importImage(makePNG(width: 64, height: 48), name: "A", category: .other)
        let b = try await store.importImage(makePNG(width: 64, height: 48), name: "B", category: .other)
        let ak = WallpaperLibraryPreviewRequest(id: a.id, digest: a.sha256, quality: .thumbnail)
        let bk = WallpaperLibraryPreviewRequest(id: b.id, digest: b.sha256, quality: .thumbnail)
        await model.load()
        let first = await model.loadPreview(ak)
        let second = await model.loadPreview(bk)
        let evicted = await model.cachedPreview(for: ak)
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertNil(evicted)
        let restored = await model.loadPreview(ak)
        XCTAssertNotNil(restored)
        let newCache = await model.cachedPreview(for: ak)
        XCTAssertTrue(restored === newCache)
    }

    private actor PreviewGate {
        private(set) var started: [WallpaperLibraryPreviewRequest] = []
        private var parked: CheckedContinuation<Void, Never>?
        private var opened = false

        func load(_ key: WallpaperLibraryPreviewRequest) async throws -> CGImage? {
            started.append(key)
            if !opened { await withCheckedContinuation { parked = $0 } }
            try Task.checkCancellation()
            return nil
        }

        func release() {
            opened = true
            parked?.resume()
            parked = nil
        }
    }

    @MainActor
    func testPreviewQueueCoalescesReadersAndCancelsQueuedWorkWithoutStartingIt() async throws {
        let gate = PreviewGate()
        let queue = WallpaperLibraryPreviewQueue { try await gate.load($0) }
        let key = WallpaperLibraryPreviewRequest(id: UUID(), digest: "same", quality: .thumbnail)
        let later = WallpaperLibraryPreviewRequest(id: UUID(), digest: "later", quality: .thumbnail)
        let first = Task { try await queue.image(for: key) }
        let deadline = ContinuousClock.now + .seconds(10)
        while queue.pendingReaders(for: key) != 1, ContinuousClock.now < deadline { await Task.yield() }
        if queue.pendingReaders(for: key) != 1 {
            first.cancel()
            await gate.release()
            return XCTFail("First reader did not reach the preview queue")
        }
        let survivor = Task { try await queue.image(for: key) }
        let queued = Task { try await queue.image(for: later) }
        while (queue.pendingReaders(for: key) != 2 || queue.pendingReaders(for: later) != 1),
              ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertEqual(queue.pendingReaders(for: key), 2)
        XCTAssertEqual(queue.pendingReaders(for: later), 1)
        first.cancel()
        queued.cancel()
        for task in [first, queued] {
            do {
                _ = try await task.value
                XCTFail("Cancelled readers must finish without waiting for the producer")
            } catch is CancellationError {}
        }
        await gate.release()
        _ = try await survivor.value
        let started = await gate.started
        XCTAssertEqual(started, [key], "Exactly one render; no queued decode after cancellation")
    }

    // MARK: - Home background setting (store-level round-trip)

    @MainActor
    func testGalleryDeletionRespectsAnUpdatedWallpaperSelectionAndOtherPreferences() async throws {
        let folder = try tempStorage()
        defer { try? fm.removeItem(at: folder) }
        let store = WallpaperLibraryStore(storage: folder.appendingPathComponent("Library"))
        let settings = PersonalizationSettingsStore(directory: folder.appendingPathComponent("Preferences"), deviceID: "local")
        let model = WallpaperLibraryModel(store: store, exporter: FakeWallpaperPhotoExporter(),
                                         selection: WallpaperSelectionStore { settings })
        let first = try await store.importImage(makePNG(width: 80, height: 48), name: "First", category: .other)
        let next = try await store.importImage(makePNG(width: 96, height: 54), name: "Second", category: .other)
        var initial = PersonalizationSettings.defaults
        initial.homeWallpaperID = first.id
        try settings.save(initial)
        await model.load()
        XCTAssertEqual(model.homeBackgroundID, first.id)
        var later = initial
        later.homeWallpaperID = next.id
        later.favoritesFirst = true
        try settings.save(later)
        let deleted = await model.deleteEntry(first)
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.homeBackgroundID, next.id)
        XCTAssertEqual(settings.load().settings, later)
        await model.useDefaultHomeBackground()
        later.homeWallpaperID = nil
        XCTAssertEqual(settings.load().settings, later)
        let retained = try await store.list()
        XCTAssertEqual(retained.map(\.id), [next.id])
    }

    func testClearingLegacySelectionDoesNotOverwriteAnUnverifiedSettingsFile() throws {
        let folder = try tempStorage()
        defer { try? fm.removeItem(at: folder) }
        let settings = PersonalizationSettingsStore(directory: folder, deviceID: "local")
        let id = UUID()
        try settings.save(PersonalizationSettings(homeWallpaperID: id))
        let file = folder.appendingPathComponent(PersonalizationSettingsStore.fileName)
        let digest = HistoryJournal.digestURL(for: file)
        let originalDigest = try Data(contentsOf: digest)
        let changed = Data("unrecognized settings".utf8)
        try changed.write(to: file)
        XCTAssertNotNil(settings.replaceWallpaper(nil, onlyIfSelected: id).error)
        XCTAssertEqual(try Data(contentsOf: file), changed)
        XCTAssertEqual(try Data(contentsOf: digest), originalDigest)
    }

    func testHomeWallpaperIDRoundTripsThroughSettingsStore() throws {
        let directory = fm.temporaryDirectory.appendingPathComponent("GX-HomeBG-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: directory) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = PersonalizationSettingsStore(directory: directory, deviceID: "test-device")
        XCTAssertNil(store.load().settings.homeWallpaperID)
        let id = UUID()
        var settings = PersonalizationSettings.defaults
        settings.homeWallpaperID = id
        try store.save(settings)
        XCTAssertEqual(store.load().settings.homeWallpaperID, id)
        // An old file without the field decodes as nil (the default).
        var oldSettings = PersonalizationSettings.defaults
        oldSettings.homeWallpaperID = nil
        try store.save(oldSettings)
        XCTAssertNil(store.load().settings.homeWallpaperID)
    }
}

#if AURORA55_PERF_EVIDENCE
final class Aurora55PersonalGalleryFixtureTests: XCTestCase {
    func testExistingAuroraFixtureRepairsAll80PreviewsAndRetainsOriginals() async throws {
        // The simulator test host gets a private fixture directory, never
        // the application's actual gallery. Repairs run in a temporary copy.
        let input = URL.documentsDirectory.appendingPathComponent("Aurora55TestGallery", isDirectory: true)
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent("GX-PersonalGallery-" + UUID().uuidString)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temporary) }
        let storage = temporary.appendingPathComponent("Workload", isDirectory: true)
        try fm.copyItem(at: input, to: storage)
        let store = WallpaperLibraryStore(storage: storage)
        let entries = try await store.list()
        XCTAssertEqual(entries.count, 80)
        var missing = 0
        var corrupt = 0
        for entry in entries {
            let before = try await store.thumbnailData(entry.id)
            if let before {
                if AppAppearanceImageFormat.detect(from: before) != .png { corrupt += 1 }
            } else {
                missing += 1
            }
            let image = try await store.previewImage(.init(id: entry.id, digest: entry.sha256, quality: .thumbnail))
            let bitmap = try XCTUnwrap(image, entry.name)
            XCTAssertLessThanOrEqual(max(bitmap.width, bitmap.height), 512)
            let actual = try await store.imageData(entry.id)
            XCTAssertEqual(CustomizationFiles.digest(actual), entry.sha256)
        }
        XCTAssertEqual(missing, 8)
        XCTAssertEqual(corrupt, 8)
    }
}
#endif
