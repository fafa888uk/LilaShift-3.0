import Foundation
import XCTest
@testable import GestaltX

/// Cloud gallery channel tests (line H, S-34): the four
/// channels carry their verified index locations, the tolerant
/// decoder accepts both index shapes and both file-reference
/// keys, relative references resolve against the channel repo,
/// and unsafe references are dropped.
final class WallpaperChannelTests: XCTestCase {
    func testChannelIndexLocations() {
        XCTAssertEqual(WallpaperChannel.allCases.count, 4)
        XCTAssertEqual(WallpaperChannel.official.indexURL.absoluteString,
                       "https://raw.githubusercontent.com/Kianuni/Camlo/main/wallpapers/catalog.json")
        XCTAssertEqual(WallpaperChannel.community.indexURL.absoluteString,
                       "https://raw.githubusercontent.com/CAPlayground/wallpapers/main/wallpapers.json")
        XCTAssertEqual(WallpaperChannel.curated.indexURL.absoluteString,
                       "https://raw.githubusercontent.com/SerStars/nugget-wallpapers/main/wallpapers-custom.json")
        XCTAssertEqual(WallpaperChannel.appleCollections.indexURL.absoluteString,
                       "https://raw.githubusercontent.com/SerStars/nugget-wallpapers/main/wallpapers-apple.json")
    }

    func testDecodeArrayShape() throws {
        let json = """
        [{"name": "A", "url": "https://example.com/a.tendies", "author": "x"},
         {"name": "B", "file": "packs/b.tendies"},
         {"name": "C", "url": "http://example.com/c.tendies"},
         {"name": "", "url": "https://example.com/d.tendies"}]
        """
        let entries = try WallpaperChannel.decodeIndex(
            Data(json.utf8), channel: .community)
        XCTAssertEqual(entries.map(\.name), ["A", "B"])
        XCTAssertEqual(entries[1].url,
                       "https://raw.githubusercontent.com/CAPlayground/wallpapers/main/packs/b.tendies")
    }

    func testDecodeObjectShape() throws {
        let json = """
        {"packs": [{"name": "P", "path": "wallpapers/p.tendies"}]}
        """
        let entries = try WallpaperChannel.decodeIndex(
            Data(json.utf8), channel: .official)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].url,
                       "https://raw.githubusercontent.com/Kianuni/Camlo/main/wallpapers/p.tendies")
    }

    func testPackURLRefusesTraversal() {
        XCTAssertNil(WallpaperChannel.official.packURL(for: "../secret.tendies"))
        XCTAssertNil(WallpaperChannel.official.packURL(for: "/abs.tendies"))
        XCTAssertNil(WallpaperChannel.official.packURL(for: ""))
    }

    func testLandscapeFilter() {
        let entries = [
            WallpaperCatalogEntry(name: "Sunset Landscape", url: "https://e.com/a.tendies"),
            WallpaperCatalogEntry(name: "Portrait", url: "https://e.com/b.tendies"),
            WallpaperCatalogEntry(name: "横屏山水", url: "https://e.com/c.tendies"),
        ]
        XCTAssertEqual(WallpaperChannel.landscapePacks(from: entries).count, 2)
    }
}
