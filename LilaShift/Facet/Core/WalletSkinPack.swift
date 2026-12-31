// SPDX-License-Identifier: GPL-3.0-only
//
//  WalletSkinPack.swift
//  Wallet card-face extras (checklist item 170 union):
//   * a `.json` skin-pack format (one card-face PNG, base64) for
//     export / import,
//   * a built-in gallery whose artwork is GENERATED on device
//     from the palette/pattern table below — no image assets are
//     bundled, so the gallery works fully offline and carries no
//     third-party artwork. 8 categories, 56 designs.
//   * a text-overlay renderer used by the crop sheet.
//
//  All rendering is LilaShift's own code over Skins' primitives.
//

import Foundation
import UIKit

// MARK: - Skin pack (.json)

struct WalletSkinPack: Codable, Equatable {
    static let formatID = "lilashift-wallet-skin"
    static let currentVersion = 1
    static let maximumPNGBytes = 8 * 1_048_576

    var format: String
    var version: Int
    var name: String
    var pngBase64: String

    init(name: String, pngData: Data) {
        format = Self.formatID
        version = Self.currentVersion
        self.name = name
        pngBase64 = pngData.base64EncodedString()
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Validates a decoded pack and returns its PNG bytes. A pack
    /// that is not decodable as an image is refused, never written.
    func validatedPNG() throws -> Data {
        guard format == Self.formatID, version == Self.currentVersion else {
            throw CardStoreError.io(LilaCopy.localized(
                "这不是可用的钱包卡面皮肤包（格式或版本不对）。",
                "Not a usable wallet skin pack (wrong format or version)."))
        }
        guard let data = Data(base64Encoded: pngBase64),
              data.count > 64, data.count <= Self.maximumPNGBytes,
              UIImage(data: data) != nil else {
            throw CardStoreError.io(LilaCopy.localized(
                "皮肤包里的图片无效或过大，未导入。",
                "The skin pack image is invalid or too large; not imported."))
        }
        return data
    }

    static func decode(_ data: Data) throws -> WalletSkinPack {
        guard data.count <= maximumPNGBytes * 2 else {
            throw CardStoreError.io(LilaCopy.localized(
                "皮肤包文件过大，未导入。", "The skin pack file is too large; not imported."))
        }
        do {
            return try JSONDecoder().decode(WalletSkinPack.self, from: data)
        } catch {
            throw CardStoreError.io(LilaCopy.localized(
                "皮肤包解析失败，未导入。", "The skin pack could not be parsed; not imported."))
        }
    }
}

// MARK: - Generated gallery

struct WalletSkinDesign: Identifiable, Equatable {
    enum Pattern: String, Equatable {
        case diagonalGradient
        case verticalGradient
        case stripes
        case dots
        case solid
    }

    let id: String
    let categoryID: String
    /// Display names are data, rendered through LilaCopy at the
    /// call site (nameZH/nameEN pair).
    let nameZH: String
    let nameEN: String
    let colors: [UIColor]   // 2–3 stops, in draw order
    let pattern: Pattern
}

struct WalletSkinCategory: Identifiable, Equatable {
    let id: String
    let nameZH: String
    let nameEN: String
    let designs: [WalletSkinDesign]
}

enum WalletSkinGallery {
    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func design(_ category: String, _ zh: String, _ en: String,
                               _ pattern: WalletSkinDesign.Pattern,
                               _ hexes: [UInt32]) -> WalletSkinDesign {
        WalletSkinDesign(id: "\(category).\(en.lowercased().replacingOccurrences(of: " ", with: "-"))",
                         categoryID: category, nameZH: zh, nameEN: en,
                         colors: hexes.map(rgb), pattern: pattern)
    }

    /// 8 categories × 7 generated designs = 56. Palettes are plain
    /// colour data chosen for this app; the artwork itself is
    /// rendered procedurally at apply time (see render(_:)).
    static let categories: [WalletSkinCategory] = [
        WalletSkinCategory(id: "gradient", nameZH: "渐变", nameEN: "Gradient", designs: [
            design("gradient", "紫霞", "Purple Haze", .diagonalGradient, [0x7B5CD6, 0xB18CFF, 0xE3D7FF]),
            design("gradient", "海蓝", "Ocean Blue", .diagonalGradient, [0x0B3C6C, 0x1D7FB8, 0x7FD4F2]),
            design("gradient", "落日", "Sunset", .verticalGradient, [0x2E1A47, 0xB23A48, 0xF2A65A]),
            design("gradient", "青柠", "Lime Mist", .diagonalGradient, [0x0E5E4A, 0x39B98A, 0xCFF5DF]),
            design("gradient", "蜜桃", "Peach", .verticalGradient, [0x8A2D4B, 0xE56B8C, 0xFFD3C2]),
            design("gradient", "极光", "Aurora", .diagonalGradient, [0x101D42, 0x3E7CB1, 0x9BF2D5]),
            design("gradient", "熔岩", "Lava", .verticalGradient, [0x1A0505, 0x8F1D1D, 0xF2762E]),
        ]),
        WalletSkinCategory(id: "solid", nameZH: "纯色", nameEN: "Solid", designs: [
            design("solid", "深紫", "Deep Purple", .solid, [0x4B2E83]),
            design("solid", "墨黑", "Ink Black", .solid, [0x14151A]),
            design("solid", "藏青", "Navy", .solid, [0x1B2A4A]),
            design("solid", "酒红", "Wine", .solid, [0x5E1224]),
            design("solid", "森绿", "Forest", .solid, [0x14532D]),
            design("solid", "沙色", "Sand", .solid, [0xC9B18C]),
            design("solid", "雾灰", "Fog Grey", .solid, [0x6B7280]),
        ]),
        WalletSkinCategory(id: "stripes", nameZH: "条纹", nameEN: "Stripes", designs: [
            design("stripes", "紫带", "Purple Bands", .stripes, [0x2A1650, 0x7B5CD6]),
            design("stripes", "蓝带", "Blue Bands", .stripes, [0x0A2540, 0x2E86AB]),
            design("stripes", "金带", "Gold Bands", .stripes, [0x20180A, 0xC9A227]),
            design("stripes", "红带", "Red Bands", .stripes, [0x2B0A0A, 0xB23A48]),
            design("stripes", "绿带", "Green Bands", .stripes, [0x0B241A, 0x39B98A]),
            design("stripes", "灰带", "Grey Bands", .stripes, [0x17181C, 0x9CA3AF]),
            design("stripes", "粉带", "Pink Bands", .stripes, [0x33101F, 0xE56B8C]),
        ]),
        WalletSkinCategory(id: "dots", nameZH: "波点", nameEN: "Dots", designs: [
            design("dots", "星点紫", "Starlit Purple", .dots, [0x1D1140, 0xB18CFF]),
            design("dots", "星点蓝", "Starlit Blue", .dots, [0x0A1E3C, 0x7FD4F2]),
            design("dots", "星点金", "Starlit Gold", .dots, [0x191104, 0xE8C766]),
            design("dots", "星点绿", "Starlit Green", .dots, [0x0A241A, 0x9BF2D5]),
            design("dots", "星点红", "Starlit Red", .dots, [0x26090D, 0xF2768A]),
            design("dots", "星点灰", "Starlit Grey", .dots, [0x101114, 0xD1D5DB]),
            design("dots", "星点橙", "Starlit Orange", .dots, [0x241106, 0xF2A65A]),
        ]),
        WalletSkinCategory(id: "dark", nameZH: "深色", nameEN: "Dark", designs: [
            design("dark", "午夜", "Midnight", .diagonalGradient, [0x05060A, 0x1B2340]),
            design("dark", "碳纤", "Carbon", .stripes, [0x0B0B0D, 0x2A2B31]),
            design("dark", "深渊", "Abyss", .verticalGradient, [0x020617, 0x0F2B46]),
            design("dark", "曜石", "Obsidian", .solid, [0x0D0D10]),
            design("dark", "夜紫", "Night Purple", .diagonalGradient, [0x0D0618, 0x3B1D6E]),
            design("dark", "暗金", "Dark Gold", .dots, [0x0C0A05, 0x8A6D1F]),
            design("dark", "深林", "Deep Forest", .verticalGradient, [0x04120B, 0x14532D]),
        ]),
        WalletSkinCategory(id: "nature", nameZH: "自然", nameEN: "Nature", designs: [
            design("nature", "山雾", "Mountain Mist", .verticalGradient, [0x274156, 0x9DB8CC, 0xE8F0F2]),
            design("nature", "海浪", "Wave", .diagonalGradient, [0x065A60, 0x1B98A2, 0xBFEFFF]),
            design("nature", "竹林", "Bamboo", .stripes, [0x1E4634, 0x6FB98F]),
            design("nature", "沙漠", "Desert", .verticalGradient, [0x7A4A21, 0xD9A05B, 0xF5E0B8]),
            design("nature", "樱粉", "Sakura", .dots, [0x5E2436, 0xF2A7BB]),
            design("nature", "苔原", "Tundra", .solid, [0x5B7553]),
            design("nature", "湖光", "Lake Light", .diagonalGradient, [0x123B5C, 0x4E9BB5, 0xDFF6F0]),
        ]),
        WalletSkinCategory(id: "festive", nameZH: "节日", nameEN: "Festive", designs: [
            design("festive", "喜庆红", "Celebration Red", .diagonalGradient, [0x6E0E14, 0xC1272D, 0xF2B33D]),
            design("festive", "鎏金", "Gilded", .stripes, [0x3A2503, 0xC9A227]),
            design("festive", "圣诞绿", "Pine Green", .dots, [0x0E2E1B, 0xD9A441]),
            design("festive", "烟花", "Fireworks", .dots, [0x14082E, 0xF2762E]),
            design("festive", "霓虹", "Neon Night", .diagonalGradient, [0x12002B, 0xB5179E, 0x2DE2E6]),
            design("festive", "香槟", "Champagne", .verticalGradient, [0x4A3410, 0xB98A2F, 0xF5E3B3]),
            design("festive", "莓果", "Berry", .solid, [0x7A1E3F]),
        ]),
        WalletSkinCategory(id: "business", nameZH: "商务", nameEN: "Business", designs: [
            design("business", "钢蓝", "Steel Blue", .solid, [0x2F4356]),
            design("business", "石板", "Slate", .verticalGradient, [0x1F2937, 0x4B5563]),
            design("business", "银线", "Silver Line", .stripes, [0x23272E, 0xC0C6CE]),
            design("business", "深咖", "Espresso", .solid, [0x2E1D16]),
            design("business", "藏蓝格", "Navy Check", .stripes, [0x101E33, 0x37506E]),
            design("business", "珍珠白", "Pearl", .verticalGradient, [0x8E939B, 0xE9EBEE]),
            design("business", "墨绿格", "Racing Green", .diagonalGradient, [0x0C2B1E, 0x1F5C40]),
        ]),
    ]

    static var designCount: Int { categories.reduce(0) { $0 + $1.designs.count } }

    static func design(id: String) -> WalletSkinDesign? {
        categories.lazy.flatMap(\.designs).first { $0.id == id }
    }

    /// Renders one design; full size (1536×969) for applying,
    /// small sizes for gallery thumbnails. Pattern metrics scale
    /// with the width so thumbnails match the full render.
    static func render(_ design: WalletSkinDesign, size: CGSize = Skins.cardSize) -> UIImage {
        let unit = size.width / 1536
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let base = design.colors.first ?? .black
            base.setFill()
            cg.fill(rect)
            switch design.pattern {
            case .solid:
                break
            case .diagonalGradient, .verticalGradient:
                let colors = design.colors.map(\.cgColor) as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                             colors: colors, locations: nil) {
                    let end = design.pattern == .diagonalGradient
                        ? CGPoint(x: size.width, y: size.height) : CGPoint(x: 0, y: size.height)
                    cg.drawLinearGradient(gradient, start: .zero, end: end, options: [])
                }
            case .stripes:
                let accent = design.colors.last ?? .white
                cg.setFillColor(accent.withAlphaComponent(0.16).cgColor)
                cg.saveGState()
                cg.translateBy(x: size.width / 2, y: size.height / 2)
                cg.rotate(by: -.pi / 9)
                cg.translateBy(x: -size.width / 2, y: -size.height / 2)
                var x: CGFloat = -size.height
                while x < size.width + size.height {
                    cg.fill(CGRect(x: x, y: -size.height, width: 64 * unit, height: size.height * 3))
                    x += 190 * unit
                }
                cg.restoreGState()
            case .dots:
                let accent = design.colors.last ?? .white
                var rng = SeededRandom(seed: design.id.utf8.reduce(UInt64(7)) { $0 &* 31 &+ UInt64($1) })
                for _ in 0..<130 {
                    let radius = (CGFloat(rng.next() % 5 + 2)) * unit
                    let px = CGFloat(rng.next() % UInt64(size.width))
                    let py = CGFloat(rng.next() % UInt64(size.height))
                    cg.setFillColor(accent.withAlphaComponent(0.25 + CGFloat(rng.next() % 55) / 100).cgColor)
                    cg.fillEllipse(in: CGRect(x: px, y: py, width: radius * 2, height: radius * 2))
                }
            }
        }
    }

    /// Small deterministic PRNG so a design renders identically
    /// every time (thumbnails must match the applied artwork).
    private struct SeededRandom {
        var state: UInt64
        init(seed: UInt64) { state = seed == 0 ? 1 : seed }
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }
}

// MARK: - Text overlay

extension Skins {
    /// Draws a text line (and optional smaller second line) over
    /// the lower-left of a card-face image, with a soft shadow so
    /// it stays readable on light artwork. Returns the input when
    /// both lines are empty.
    static func withTextOverlay(_ image: UIImage, title: String, subtitle: String = "") -> UIImage {
        let titleText = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subText = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !titleText.isEmpty || !subText.isEmpty else { return image }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
            shadow.shadowBlurRadius = size.width * 0.006
            shadow.shadowOffset = CGSize(width: 0, height: size.width * 0.002)
            let margin = size.width * 0.0625
            var y = size.height - margin
            if !subText.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: size.width * 0.026, weight: .medium),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.85),
                    .shadow: shadow,
                ]
                let text = subText as NSString
                let textSize = text.size(withAttributes: attrs)
                y -= textSize.height
                text.draw(at: CGPoint(x: margin, y: y), withAttributes: attrs)
                y -= size.height * 0.012
            }
            if !titleText.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: size.width * 0.042, weight: .semibold),
                    .foregroundColor: UIColor.white,
                    .shadow: shadow,
                ]
                let text = titleText as NSString
                let textSize = text.size(withAttributes: attrs)
                y -= textSize.height
                text.draw(at: CGPoint(x: margin, y: y), withAttributes: attrs)
            }
        }
    }
}
