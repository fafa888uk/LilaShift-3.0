// SPDX-License-Identifier: GPL-3.0-only
//
//  Skins.swift
//  卡面图片生成：按卡里现有的文件集生成同尺寸的 PNG / PDF。
//  1536×969（@3x）、1024×646（@2x）、512×323（1x）三种尺寸，PDF 用 @3x 尺寸。
//

import ImageIO
import UIKit
import UniformTypeIdentifiers

/// 卡面资源的像素安全边界。打开钱包页时 scan() 会自动解码已有卡面，
/// 一张尺寸异常的 PDF/PNG 若按原始尺寸整页渲染会在原生层崩溃或被系统
/// 因内存终止，那不是 Swift Error，调用方的 do/catch 拦不住。所以任何
/// 来自卡包文件的尺寸在解码/渲染前必须先过这道校验。
/// (Ported from the fix-all wallet repair, 440a8fd.)
enum ArtThumbnailSafety {
    /// 单边像素上限（真实卡面最大 1536，留足余量）。
    static let maxPixelSide: CGFloat = 8192
    /// 总像素上限：8192×8192 的整图渲染也足以拖垮内存，卡面远小于此。
    static let maxPixelCount: CGFloat = 40_000_000

    static func isSafePixelSize(width: CGFloat, height: CGFloat) -> Bool {
        guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { return false }
        guard width <= maxPixelSide, height <= maxPixelSide else { return false }
        return width * height <= maxPixelCount
    }

    static func isSafePixelSize(_ size: CGSize) -> Bool {
        isSafePixelSize(width: size.width, height: size.height)
    }

    /// PDF 缩略图的实际渲染尺寸：先校验 media box，再按最长边反算缩放，
    /// 只缩小不放大。尺寸异常（非有限、超限、为零）返回 nil，调用方用占位图。
    static func pdfRenderSize(mediaBox: CGSize, maxDimension: CGFloat = 480) -> CGSize? {
        guard isSafePixelSize(mediaBox), maxDimension >= 1 else { return nil }
        let longest = max(mediaBox.width, mediaBox.height)
        let scale = min(1, maxDimension / longest)
        let target = CGSize(width: floor(mediaBox.width * scale),
                            height: floor(mediaBox.height * scale))
        guard target.width >= 1, target.height >= 1, isSafePixelSize(target) else { return nil }
        return target
    }
}

enum Skins {
    static let cardSize = CGSize(width: 1536, height: 969)

    static func normalize(_ image: UIImage, maxDimension: CGFloat = 2560) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return fixedOrientation(image) }

        let scale = maxDimension / longest
        let target = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        return pngImage(from: image, size: target)
    }

    /// 把 EXIF 方向烘焙进像素，避免 renderer 里画歪。
    static func fixedOrientation(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        return pngImage(from: image, size: image.size)
    }

    /// 等比填满目标尺寸（会裁切），输出不透明 PNG 图片。
    static func pngImage(from image: UIImage, size: CGSize) -> UIImage {
        guard image.size.width > 0, image.size.height > 0, size.width > 0, size.height > 0 else { return image }
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let scaled = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (size.width - scaled.width) / 2,
                             y: (size.height - scaled.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: scaled))
        }
    }

    static func png(from image: UIImage, size: CGSize) -> Data? {
        pngImage(from: image, size: size).pngData()
    }

    /// Renders the exact visible region from an interactive aspect-fill crop viewport.
    /// `image` should already be orientation-normalized (`.up`).
    static func cropAndRender(_ image: UIImage, zoom: CGFloat, offset: CGSize,
                              viewportSize: CGSize, outputSize: CGSize = cardSize) -> Data? {
        let imgSize = image.size
        guard imgSize.width > 0, imgSize.height > 0,
              viewportSize.width > 0, viewportSize.height > 0,
              outputSize.width > 0, outputSize.height > 0 else {
            return png(from: image, size: outputSize)
        }
        let baseScale = max(viewportSize.width / imgSize.width, viewportSize.height / imgSize.height)
        let displayed = CGSize(width: imgSize.width * baseScale * zoom,
                               height: imgSize.height * baseScale * zoom)
        let ratioX = outputSize.width / viewportSize.width
        let ratioY = outputSize.height / viewportSize.height
        let drawSize = CGSize(width: displayed.width * ratioX, height: displayed.height * ratioY)
        let drawOrigin = CGPoint(
            x: ((viewportSize.width - displayed.width) / 2 + offset.width) * ratioX,
            y: ((viewportSize.height - displayed.height) / 2 + offset.height) * ratioY
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: outputSize, format: format).image { _ in
            image.draw(in: CGRect(origin: drawOrigin, size: drawSize))
        }.pngData()
    }

    static func pdf(from image: UIImage, size: CGSize = cardSize) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format)
        return renderer.pdfData { ctx in
            ctx.beginPage()
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Upper bound for artwork bytes we will decode in-process.
    /// A real card face is well under this; anything larger is
    /// treated as unreadable instead of risking a jetsam kill
    /// (the wallet page appeared to crash on entry when the scan
    /// decoded every card's full-size artwork up front).
    static let maxArtBytes = 32 * 1024 * 1024
    /// Upper bound for a rendered PDF card face, in pixels per side.
    static let maxRenderDimension: CGFloat = 1536

    /// 读卡面：可能是 PNG，也可能是 PDF（八达通这类只有 PDF 的卡）。
    /// PDF 的 mediaBox 是点数且不受控：直接按 rect.size 建
    /// renderer，异常大的 box 会一次分配数百 MB 把进程打死，
    /// 所以渲染尺寸封顶、等比缩放。
    static func image(fromArt data: Data) -> UIImage? {
        guard !data.isEmpty, data.count <= maxArtBytes else { return nil }
        if let image = UIImage(data: data) {
            let px = CGSize(width: image.size.width * image.scale,
                            height: image.size.height * image.scale)
            guard ArtThumbnailSafety.isSafePixelSize(px) else { return nil }
            return image
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              document.numberOfPages > 0,
              let page = document.page(at: 1) else { return nil }
        let rect = page.getBoxRect(.mediaBox)
        guard ArtThumbnailSafety.isSafePixelSize(rect.size) else { return nil }
        let scale = min(1, maxRenderDimension / max(rect.width, rect.height))
        let target = CGSize(width: max(1, floor(rect.width * scale)),
                            height: max(1, floor(rect.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: target.height)
            cg.scaleBy(x: scale, y: -scale)
            cg.translateBy(x: -rect.origin.x, y: -rect.origin.y)
            cg.drawPDFPage(page)
        }
    }

    /// 卡面资源的像素尺寸（只读元数据，不解码像素）：光栅图读
    /// ImageIO 属性，PDF 读第一页 media box。供扫描日志定位坏卡。
    static func pixelSize(ofArt data: Data) -> CGSize? {
        if let source = CGImageSourceCreateWithData(data as CFData,
                                                      [kCGImageSourceShouldCache: false] as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
           let height = props[kCGImagePropertyPixelHeight] as? NSNumber {
            return CGSize(width: CGFloat(truncating: width), height: CGFloat(truncating: height))
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        return page.getBoxRect(.mediaBox).size
    }

    /// 列表首屏用的有界缩略图（PNG 数据）：光栅图先校验像素尺寸再走
    /// ImageIO 有界缩略，PDF 按目标尺寸反算后直接渲染。全程不整图
    /// 全量解码、不按原始尺寸整页渲染；任何一步尺寸异常都返回 nil，
    /// 调用方保留卡片占位图。
    static func thumbnailPNG(fromArt data: Data, maxDimension: Int = 480) -> Data? {
        if let raster = rasterThumbnailPNG(data, maxDimension: maxDimension) { return raster }
        return pdfThumbnailPNG(data, maxDimension: maxDimension)
    }

    private static func rasterThumbnailPNG(_ data: Data, maxDimension: Int) -> Data? {
        guard maxDimension > 0,
              let source = CGImageSourceCreateWithData(data as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = props[kCGImagePropertyPixelHeight] as? NSNumber,
              ArtThumbnailSafety.isSafePixelSize(width: CGFloat(truncating: width),
                                                 height: CGFloat(truncating: height)),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxDimension,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private static func pdfThumbnailPNG(_ data: Data, maxDimension: Int) -> Data? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let rect = page.getBoxRect(.mediaBox)
        guard let target = ArtThumbnailSafety.pdfRenderSize(mediaBox: rect.size,
                                                            maxDimension: CGFloat(maxDimension))
        else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: target.height)
            cg.scaleBy(x: target.width / rect.width, y: -target.height / rect.height)
            cg.translateBy(x: -rect.origin.x, y: -rect.origin.y)
            cg.drawPDFPage(page)
        }
        return image.pngData()
    }

    /// 列表缩略图：不占太多内存。极端长宽比下 floor 会得到
    /// 0 边长，renderer 收到零尺寸会崩，目标尺寸下限 1。
    static func thumbnail(fromImage image: UIImage, maxDimension: CGFloat = 480) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0,
              size.width.isFinite, size.height.isFinite else { return nil }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: max(1, floor(size.width * scale)),
                            height: max(1, floor(size.height * scale)))
        return png(from: image, size: target)
    }

    /// 有界解码用户从相册选的照片：先用 ImageIO 读像素尺寸做
    /// 安全校验，再按上限降采样生成位图，全程不整图全量解码。
    /// 详情页选图入口用这条——一张超大或异常的照片此前走
    /// UIImage(data:) 整图解码，像素不受控，和卡面解码是
    /// 同一类原生层风险。maxPixelDimension 与 normalize 的
    /// 2560 上限对齐，选完的图随后仍走 normalize/crop。
    static func boundedImage(fromPhotoData data: Data, maxPixelDimension: Int = 2560) -> UIImage? {
        guard !data.isEmpty, data.count <= maxArtBytes, maxPixelDimension > 0,
              let source = CGImageSourceCreateWithData(data as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = props[kCGImagePropertyPixelHeight] as? NSNumber,
              ArtThumbnailSafety.isSafePixelSize(width: CGFloat(truncating: width),
                                                 height: CGFloat(truncating: height)),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 缩略图直达：位图走 ImageIO 降采样，不先整图解码；
    /// PDF 走封顶渲染。扫描列表时只用这条，避免每张卡
    /// 全尺寸解码叠加内存峰值。
    static func thumbnail(fromArtData data: Data, maxDimension: CGFloat = 480) -> Data? {
        guard !data.isEmpty, data.count <= maxArtBytes else { return nil }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           CGImageSourceGetCount(source) > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension),
                kCGImageSourceShouldCacheImmediately: true,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cg).pngData()
            }
            return nil
        }
        guard let image = image(fromArt: data) else { return nil }
        return thumbnail(fromImage: image, maxDimension: maxDimension)
    }

    /// 自检用的测试图：渐变 + 斜纹 + 文字，方便一眼看出钱包里换没换。
    static func testImage(label: String = "CARD FACE TEST") -> UIImage {
        let size = cardSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [
                UIColor(red: 0.05, green: 0.09, blue: 0.12, alpha: 1).cgColor,
                UIColor(red: 0.10, green: 0.55, blue: 0.50, alpha: 1).cgColor,
                UIColor(red: 0.18, green: 0.83, blue: 0.66, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors, locations: [0, 0.55, 1]) {
                cg.drawLinearGradient(gradient, start: .zero,
                                      end: CGPoint(x: size.width, y: size.height), options: [])
            }
            cg.saveGState()
            cg.setFillColor(UIColor.white.withAlphaComponent(0.08).cgColor)
            cg.rotate(by: -.pi / 7)
            for i in -8..<20 {
                cg.fill(CGRect(x: CGFloat(i) * 150, y: -400, width: 54, height: 2000))
            }
            cg.restoreGState()

            let title = "CARD FACE" as NSString
            let sub = label as NSString
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 132, weight: .heavy),
                .foregroundColor: UIColor.white,
                .kern: 6,
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 38, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.8),
                .kern: 4,
            ]
            title.draw(at: CGPoint(x: 96, y: size.height - 300), withAttributes: titleAttrs)
            sub.draw(at: CGPoint(x: 100, y: size.height - 130), withAttributes: subAttrs)
        }
    }
}
