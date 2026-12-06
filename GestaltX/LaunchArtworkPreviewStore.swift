// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum LaunchArtworkError: LocalizedError, Equatable {
    case systemUnavailable
    case unverifiedPreview

    var errorDescription: String? {
        switch self {
        case .systemUnavailable: AL("iOS does not allow Aurora to read or change another app’s launch screen.")
        case .unverifiedPreview: AL("The saved launch preview could not be verified.")
        }
    }
}

/// Stores one applied preview in Aurora's Application Support. System launch artwork is supplied by each installed app.
actor LaunchArtworkPreviewStore {
    private static let width = 360
    private static let height = 780
    private let file: URL

    init(storage: URL) {
        file = storage.appendingPathComponent("LocalPreview.png")
    }

    func prepare(_ source: Data) throws -> Data {
        try Task.checkCancellation()
        return try LaunchArtworkImages.render(source, width: Self.width, height: Self.height)
    }

    func read() throws -> Data? {
        do {
            let data = try CustomizationFiles.read(file)
            try Self.validate(data)
            return data
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    func apply(_ preview: Data) throws {
        try Self.validate(preview)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try preview.write(to: file, options: .atomic)
        guard try CustomizationFiles.read(file) == preview else {
            throw LaunchArtworkError.unverifiedPreview
        }
    }

    func restore() throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }

    private static func validate(_ data: Data) throws {
        guard data.count <= 2 * 1024 * 1024, AppAppearanceImageFormat.detect(from: data) == .png,
              let size = try? LaunchArtworkImages.dimensions(data), size.width == width, size.height == height,
              LaunchArtworkImages.preview(data) != nil else {
            throw LaunchArtworkError.unverifiedPreview
        }
    }
}
