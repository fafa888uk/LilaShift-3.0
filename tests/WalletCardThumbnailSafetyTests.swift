// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// 打开钱包卡面页闪退的回归测试：scan() 自动解码已有卡面时，尺寸异常的
/// PDF/PNG 曾按原始尺寸整页渲染，在原生层崩溃且 Swift do/catch 拦不住。
/// 这里钉住 ArtThumbnailSafety 的判定边界，异常尺寸必须在解码/渲染前被拒。
final class WalletCardThumbnailSafetyTests: XCTestCase {

    func testAcceptsRealCardArtSizes() {
        XCTAssertTrue(ArtThumbnailSafety.isSafePixelSize(width: 1536, height: 969)) // @3x
        XCTAssertTrue(ArtThumbnailSafety.isSafePixelSize(width: 1024, height: 646)) // @2x
        XCTAssertTrue(ArtThumbnailSafety.isSafePixelSize(width: 512, height: 323))  // 1x
        XCTAssertTrue(ArtThumbnailSafety.isSafePixelSize(CGSize(width: 480, height: 480)))
    }

    func testRejectsNonFiniteSizes() {
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: .nan, height: 100))
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: 100, height: .infinity))
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: -.infinity, height: -.infinity))
    }

    func testRejectsZeroAndNegativeSizes() {
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: 0, height: 100))
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: 100, height: 0))
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: -10, height: 100))
    }

    func testRejectsOversizedSide() {
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(
            width: ArtThumbnailSafety.maxPixelSide + 1, height: 100))
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(
            width: 100, height: 100_000))
    }

    func testRejectsExcessivePixelCountEvenWhenSidesPass() {
        // 单边都没超限，但总像素足以让整图渲染拖垮内存。
        let side = ArtThumbnailSafety.maxPixelSide
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: side, height: side))
        XCTAssertFalse(ArtThumbnailSafety.isSafePixelSize(width: 8000, height: 8000))
    }

    func testPDFRenderSizeScalesDownToMaxDimension() {
        let target = ArtThumbnailSafety.pdfRenderSize(mediaBox: CGSize(width: 2000, height: 1000))
        XCTAssertEqual(target, CGSize(width: 480, height: 240))
    }

    func testPDFRenderSizeNeverUpscales() {
        let target = ArtThumbnailSafety.pdfRenderSize(mediaBox: CGSize(width: 300, height: 200))
        XCTAssertEqual(target, CGSize(width: 300, height: 200))
    }

    func testPDFRenderSizeRejectsAbnormalMediaBox() {
        XCTAssertNil(ArtThumbnailSafety.pdfRenderSize(mediaBox: CGSize(width: 1e9, height: 1e9)))
        XCTAssertNil(ArtThumbnailSafety.pdfRenderSize(mediaBox: CGSize(width: .nan, height: 100)))
        XCTAssertNil(ArtThumbnailSafety.pdfRenderSize(mediaBox: CGSize(width: 0, height: 0)))
        XCTAssertNil(ArtThumbnailSafety.pdfRenderSize(mediaBox: CGSize(width: 100, height: .infinity)))
    }

    func testPixelSizeOfGarbageArtIsNil() {
        XCTAssertNil(Skins.pixelSize(ofArt: Data("not an image".utf8)))
        XCTAssertNil(Skins.thumbnailPNG(fromArt: Data("not an image".utf8)))
    }
}
