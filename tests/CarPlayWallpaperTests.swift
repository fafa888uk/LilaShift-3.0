// SPDX-License-Identifier: GPL-3.0-only
// CarPlay 壁纸：文件名白名单、CPBitmap 尾部签名/解析/重绘保留尾部、
// 缓存路径白名单、目录与主页入口接线。真机缓存读写不在此覆盖。
import CoreGraphics
import Foundation
import XCTest
@testable import GestaltX

final class CarPlayWallpaperTests: XCTestCase {

    // MARK: 文件名

    func testCacheNameParsing() {
        XCTAssertEqual(CarPlayCacheName.parse("CARWallpaperBlue-Dark.cpbitmap"),
                       CarPlayCacheName(color: "Blue", appearance: .dark))
        XCTAssertEqual(CarPlayCacheName.parse("CARWallpaperPurple-Light.cpbitmap"),
                       CarPlayCacheName(color: "Purple", appearance: .light))
        XCTAssertEqual(CarPlayCacheName.parse("CARWallpaperGray-Dark-14.cpbitmap"),
                       CarPlayCacheName(color: "Gray", appearance: .dark))
    }

    func testCacheNameRejectsNonWhitelisted() {
        for name in ["CARWallpaperBlue.cpbitmap",
                     "CARWallpaper-Dark.cpbitmap",
                     "CARWallpaperBlue1-Dark.cpbitmap",
                     "WallpaperBlue-Dark.cpbitmap",
                     "CARWallpaperBlue-Dark.png",
                     "CARWallpaperBlue-dark.cpbitmap",
                     "../CARWallpaperBlue-Dark.cpbitmap",
                     "CARWallpaperBlue-Dark-14x.cpbitmap"] {
            XCTAssertNil(CarPlayCacheName.parse(name), name)
        }
    }

    // MARK: 路径白名单

    func testCacheDirectoryWhitelist() {
        let uuid = "123E4567-E89B-12D3-A456-426614174000"
        let dir = CarPlayWallpaperStore.containersRoot + "/" + uuid
            + "/" + CarPlayWallpaperStore.cacheRelativePath
        XCTAssertTrue(CarPlayWallpaperStore.isAllowedCacheDirectory(dir))
        XCTAssertTrue(CarPlayWallpaperStore.isAllowedCacheFile(
            dir + "/CARWallpaperBlue-Light.cpbitmap", in: dir))
        XCTAssertFalse(CarPlayWallpaperStore.isAllowedCacheFile(
            dir + "/evil.cpbitmap", in: dir))
        XCTAssertFalse(CarPlayWallpaperStore.isAllowedCacheFile(
            dir + "/sub/CARWallpaperBlue-Light.cpbitmap", in: dir))
        XCTAssertFalse(CarPlayWallpaperStore.isAllowedCacheDirectory(
            CarPlayWallpaperStore.containersRoot + "/not-a-uuid/"
                + CarPlayWallpaperStore.cacheRelativePath))
        XCTAssertFalse(CarPlayWallpaperStore.isAllowedCacheDirectory(
            "/private/var/mobile/Library/Caches"))
    }

    // MARK: CPBitmap

    /// 构造合成 CPBitmap：裸像素 + 可选 bplist 元数据 + 28 字节尾部。
    private func makeCPBitmap(width: Int, height: Int, alignedWidth: Int,
                              format: UInt32 = 0, metadata: Data = Data()) -> Data {
        var data = Data(count: alignedWidth * height * 4)
        data.append(metadata)
        func appendWord(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        appendWord(UInt32(metadata.count)) // -24 元数据长度
        appendWord(UInt32(width))          // -20 宽
        appendWord(UInt32(height))         // -16 高
        appendWord(format)                 // -12 格式
        appendWord(1)                      // -8 版本
        appendWord(0xDCB5_43A2)            // -4 签名
        // 尾部共 28 字节：上面 6 个字 24 字节，还差首字。
        // 重新组装：首字补在元数据之后。
        var rebuilt = Data(data.prefix(alignedWidth * height * 4))
        rebuilt.append(metadata)
        var first = UInt32(0).littleEndian
        withUnsafeBytes(of: &first) { rebuilt.append(contentsOf: $0) }
        rebuilt.append(data.suffix(24))
        return rebuilt
    }

    func testParseValidTemplate() {
        let data = makeCPBitmap(width: 100, height: 50, alignedWidth: 112)
        XCTAssertTrue(CPBitmapTemplate.hasValidSignature(data))
        let template = CPBitmapTemplate.parse(data)
        XCTAssertEqual(template?.width, 100)
        XCTAssertEqual(template?.height, 50)
        XCTAssertEqual(template?.alignedWidth, 112)
        XCTAssertEqual(template?.trailerLength, 28)
    }

    func testParseWithMetadata() throws {
        let metadata = try PropertyListSerialization.data(
            fromPropertyList: ["k": "v"], format: .binary, options: 0)
        let data = makeCPBitmap(width: 64, height: 64, alignedWidth: 64,
                                format: 1, metadata: metadata)
        let template = CPBitmapTemplate.parse(data)
        XCTAssertEqual(template?.trailerLength, 28 + metadata.count)
        XCTAssertEqual(template?.format, 1)
    }

    func testParseRejectsBadSignatureAndLayout() {
        var bad = makeCPBitmap(width: 64, height: 64, alignedWidth: 64)
        bad[bad.count - 1] ^= 0xFF
        XCTAssertFalse(CPBitmapTemplate.hasValidSignature(bad))
        XCTAssertNil(CPBitmapTemplate.parse(bad))
        // 像素长度与任何对齐布局都不符。
        let odd = makeCPBitmap(width: 100, height: 50, alignedWidth: 103)
        XCTAssertNil(CPBitmapTemplate.parse(odd))
        XCTAssertNil(CPBitmapTemplate.parse(Data(count: 10)))
        XCTAssertNil(CPBitmapTemplate.parse(Data()))
    }

    func testRenderPreservesTrailerAndSize() throws {
        let metadata = try PropertyListSerialization.data(
            fromPropertyList: ["k": "v"], format: .binary, options: 0)
        let original = makeCPBitmap(width: 64, height: 32, alignedWidth: 64,
                                    metadata: metadata)
        let template = try XCTUnwrap(CPBitmapTemplate.parse(original))
        // 合成一张纯色照片。
        var photoPixels = Data(count: 16 * 16 * 4)
        photoPixels.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in stride(from: 0, to: bytes.count, by: 4) {
                bytes[index] = 255     // B
                bytes[index + 1] = 0   // G
                bytes[index + 2] = 0   // R
                bytes[index + 3] = 255 // A
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: photoPixels as CFData))
        let photo = try XCTUnwrap(CGImage(
            width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little),
            provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent))
        let rendered = try XCTUnwrap(template.render(image: photo, originalData: original))
        XCTAssertEqual(rendered.count, original.count)
        XCTAssertEqual(rendered.suffix(template.trailerLength),
                       original.suffix(template.trailerLength))
        XCTAssertTrue(CPBitmapTemplate.hasValidSignature(rendered))
        XCTAssertNotNil(CPBitmapTemplate.parse(rendered))
        XCTAssertNotNil(template.previewImage(from: rendered))
    }

    /// 真机压缩缓存：裸像素解析拒绝，但尾部尺寸可读、诊断含 format。
    func testCompressedFormatDiagnosticAndPixelSize() {
        let data = makeCPBitmap(width: 1920, height: 1080,
                                alignedWidth: 1920, format: 2)
        XCTAssertNil(CPBitmapTemplate.parse(data))
        XCTAssertTrue(CPBitmapTemplate.hasValidSignature(data))
        XCTAssertEqual(CPBitmapTemplate.pixelSize(data)?.width, 1920)
        XCTAssertEqual(CPBitmapTemplate.pixelSize(data)?.height, 1080)
        XCTAssertTrue(CPBitmapTemplate.diagnostic(data).contains("format=2"))
    }

    /// 系统编解码往返：写入器可用时编码产物可被系统解码且尺寸一致。
    func testSystemCodecRoundTrip() throws {
        try XCTSkipUnless(CPBitmapSystemCodec.writerAvailable,
                          "system CPBitmap writer unavailable")
        var pixels = Data(count: 64 * 32 * 4)
        pixels.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in stride(from: 0, to: bytes.count, by: 4) {
                bytes[index] = 255
                bytes[index + 3] = 255
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let photo = try XCTUnwrap(CGImage(
            width: 64, height: 32, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                .union(.byteOrder32Big),
            provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent))
        let encoded = try XCTUnwrap(
            CPBitmapSystemCodec.encode(photo: photo, width: 64, height: 32))
        XCTAssertTrue(CPBitmapTemplate.hasValidSignature(encoded))
        let decoded = try XCTUnwrap(CPBitmapSystemCodec.decode(encoded))
        XCTAssertEqual(decoded.width, 64)
        XCTAssertEqual(decoded.height, 32)
    }

    // MARK: 接线

    func testCatalogAndHomeWiring() {
        let feature = LilaFeatureRegistry.feature(id: "page.carPlayWallpaper")
        XCTAssertNotNil(feature)
        XCTAssertEqual(feature?.auroraDestination, .official(.carPlayWallpaper))
        // Filed in the Tools directory's creative group since
        // the 2027-01-01 layout ruling retired the Home beauty
        // section.
        XCTAssertTrue(LilaToolGroup.creative.orderedIDs.contains("page.carPlayWallpaper"))
        XCTAssertTrue(BeautifyCatalog.allEntries.contains {
            $0.id == "beauty.carPlayWallpaper" && $0.targetID == "page.carPlayWallpaper"
        })
        XCTAssertFalse(LilaFeatureRegistry.search("CarPlay").isEmpty)
        XCTAssertFalse(LilaFeatureRegistry.search("车机壁纸").isEmpty)
    }
}
