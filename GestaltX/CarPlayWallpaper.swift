// SPDX-License-Identifier: GPL-3.0-only
//
//  CarPlayWallpaper.swift
//  CarPlay 壁纸：枚举 CarPlay 壁纸缓存、选照片转 CPBitmap 覆写、
//  深浅色分别替换、原缓存备份一键恢复，经现有 令牌通道。
//
//  独立实现，仅借鉴思路（缓存路径白名单、CPBitmap 尾部签名校验、
//  深浅色文件名区分、备份后覆写、写后回读校验），不复制上游文件、
//  不使用上游图片素材。致谢：CarCanvas（LinkPass888，
//  GPL-3.0-or-later，https://github.com/LinkPass888/CarCanvas）、
//  hotd0g / worse_query（GPL-3.0-or-later）、NeoSpring 源自
//  placard（GPL-3.0）。见 THIRD_PARTY_NOTICES.md。
//
//  缓存事实（2026-12-21 核对）：壁纸缓存位于
//  com.apple.CarPlayWallpaper 数据容器内
//  Library/Caches/MappedImageCache/com.apple.CarPlayApp.wallpaper-images，
//  文件名 CARWallpaper<颜色>-(Dark|Light)(-数字)?.cpbitmap。
//  CPBitmap 尾部 28 字节（宽/高/格式/元数据长度/版本/签名）；
//  裸像素格式（format<=1）可保留尾部只重绘像素区。真机缓存多为
//  系统压缩格式，裸像素解析识别不了（2026-12-22 真机 4 个缓存
//  全部不可识别即此因），必须走系统 CPBitmap 读写器
//  （GXCPBitmapCodec，动态解析 UIImage 私有类目 + ABI 校验），
//  裸像素模板只作兜底。
//

import CoreGraphics
import CryptoKit
import Foundation
import UIKit

// MARK: - 文件名与外观

enum CarPlayAppearance: String, Equatable, Sendable {
    case light
    case dark

    var title: String {
        switch self {
        case .light: return LilaCopy.localized("浅色", "Light")
        case .dark: return LilaCopy.localized("深色", "Dark")
        }
    }
}

struct CarPlayCacheName: Equatable, Sendable {
    /// 颜色名，如 "Blue"（文件名 CARWallpaperBlue-Dark.cpbitmap）。
    let color: String
    let appearance: CarPlayAppearance

    /// 只接受系统生成的缓存文件名，其余一律拒绝（白名单）。
    static func parse(_ fileName: String) -> CarPlayCacheName? {
        let prefix = "CARWallpaper"
        let suffix = ".cpbitmap"
        guard fileName.hasPrefix(prefix), fileName.hasSuffix(suffix) else { return nil }
        var body = String(fileName.dropFirst(prefix.count).dropLast(suffix.count))
        // 可选的设备相关数字后缀，如 -14。
        if let dash = body.lastIndex(of: "-") {
            let tail = body[body.index(after: dash)...]
            if !tail.isEmpty, tail.allSatisfy(\.isNumber) {
                body = String(body[..<dash])
            }
        }
        for appearance in [CarPlayAppearance.dark, .light] {
            let marker = appearance == .dark ? "-Dark" : "-Light"
            guard body.hasSuffix(marker) else { continue }
            let color = String(body.dropLast(marker.count))
            guard !color.isEmpty, color.allSatisfy(\.isLetter) else { return nil }
            return CarPlayCacheName(color: color, appearance: appearance)
        }
        return nil
    }
}

// MARK: - CPBitmap 编解码（纯逻辑，可单测）

struct CPBitmapTemplate: Equatable, Sendable {
    let width: Int
    let height: Int
    /// 每行像素数（含对齐填充）。
    let alignedWidth: Int
    /// 像素区之后的字节数（元数据 + 28 字节尾部），原样保留。
    let trailerLength: Int
    let format: UInt32

    var pixelByteCount: Int { alignedWidth * height * 4 }

    private static func word(_ data: Data, fromEnd distance: Int) -> UInt32 {
        data.withUnsafeBytes { raw in
            UInt32(littleEndian: raw.loadUnaligned(
                fromByteOffset: data.count - distance, as: UInt32.self))
        }
    }

    /// 尾部签名校验：版本、魔数与尺寸范围都合理才认。
    static func hasValidSignature(_ data: Data) -> Bool {
        guard data.count >= 28, data.count <= 256 * 1024 * 1024 else { return false }
        return word(data, fromEnd: 4) == 0xDCB5_43A2
            && word(data, fromEnd: 8) == 1
            && (1...16_384).contains(Int(word(data, fromEnd: 20)))
            && (1...16_384).contains(Int(word(data, fromEnd: 16)))
    }

    /// 尾部诊断：识别失败时记录各字段，真机可据此确认实际格式。
    static func diagnostic(_ data: Data) -> String {
        guard data.count >= 28 else { return "bytes=\(data.count) too-short" }
        return "bytes=\(data.count) meta=\(word(data, fromEnd: 24)) "
            + "w=\(word(data, fromEnd: 20)) h=\(word(data, fromEnd: 16)) "
            + "format=\(word(data, fromEnd: 12)) ver=\(word(data, fromEnd: 8)) "
            + "sig=\(String(word(data, fromEnd: 4), radix: 16))"
    }

    /// 尾部声明的像素尺寸（签名成立即可读，不要求裸像素布局）。
    static func pixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard hasValidSignature(data) else { return nil }
        return (Int(word(data, fromEnd: 20)), Int(word(data, fromEnd: 16)))
    }

    /// 解析裸像素模板；压缩或未知格式返回 nil，改走系统编解码。
    static func parse(_ data: Data) -> CPBitmapTemplate? {
        guard hasValidSignature(data) else { return nil }
        let width = Int(word(data, fromEnd: 20))
        let height = Int(word(data, fromEnd: 16))
        let format = word(data, fromEnd: 12)
        let metadataLength = Int(word(data, fromEnd: 24))
        guard format <= 1, metadataLength <= data.count - 28 else { return nil }
        let trailerLength = 28 + metadataLength
        let pixelLength = data.count - trailerLength
        guard pixelLength > 0, pixelLength <= 128 * 1024 * 1024 else { return nil }
        if metadataLength > 0 {
            let metadata = data.subdata(in: pixelLength..<(data.count - 28))
            guard metadata.starts(with: Data("bplist00".utf8)),
                  (try? PropertyListSerialization.propertyList(
                      from: metadata, options: [], format: nil)) != nil
            else { return nil }
        }
        // 不同对齐可能给出同一行宽（如宽度本身已对齐），去重后
        // 必须只剩一种布局，否则视为未知格式拒绝。
        let strides = Set([16, 8, 4, 1].map { ((width + $0 - 1) / $0) * $0 })
            .filter { $0 * height * 4 == pixelLength }
        guard strides.count == 1, let alignedWidth = strides.first else { return nil }
        return CPBitmapTemplate(width: width, height: height,
                                alignedWidth: alignedWidth,
                                trailerLength: trailerLength, format: format)
    }

    private var bitmapInfo: CGBitmapInfo {
        // CPBitmap 裸像素为小端 BGRA；format 0 无 alpha，1 预乘。
        let alpha: CGImageAlphaInfo = format == 0 ? .noneSkipFirst : .premultipliedFirst
        return CGBitmapInfo(rawValue: alpha.rawValue).union(.byteOrder32Little)
    }

    /// 把照片按 aspect-fill 居中裁剪重绘进像素区，尾部原样保留。
    func render(image: CGImage, originalData: Data) -> Data? {
        guard originalData.count == pixelByteCount + trailerLength else { return nil }
        var pixels = Data(count: pixelByteCount)
        let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: alignedWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo.rawValue) else { return false }
            context.interpolationQuality = .high
            let scale = max(CGFloat(width) / CGFloat(image.width),
                            CGFloat(height) / CGFloat(image.height))
            let drawnWidth = CGFloat(image.width) * scale
            let drawnHeight = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(
                x: (CGFloat(width) - drawnWidth) / 2,
                y: (CGFloat(height) - drawnHeight) / 2,
                width: drawnWidth, height: drawnHeight))
            return true
        }
        guard drew else { return nil }
        pixels.append(originalData.suffix(trailerLength))
        return pixels
    }

    /// 预览图（全尺寸 CGImage，调用方负责缩放展示）。
    func previewImage(from data: Data) -> CGImage? {
        guard data.count == pixelByteCount + trailerLength,
              let provider = CGDataProvider(data: Data(data.prefix(pixelByteCount)) as CFData)
        else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8,
                       bitsPerPixel: 32, bytesPerRow: alignedWidth * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: bitmapInfo, provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - 系统 CPBitmap 编解码（压缩缓存主路径）

/// 真机缓存多为系统压缩格式：解码/编码都走系统读写器，
/// 经本机临时文件中转，不依赖缓存路径的直接可读性。
enum CPBitmapSystemCodec {
    static var writerAvailable: Bool { GXCPBitmapWriterIsAvailable() }

    /// 系统解码任意格式 CPBitmap；失败返回 nil。
    static func decode(_ data: Data) -> CGImage? {
        withTempFile(data) { url in
            var error: NSError?
            return GXCPBitmapCopyImage(url, &error)
        }
    }

    /// 照片 aspect-fill 裁到目标尺寸后用系统写入器编码，
    /// 产物须签名成立且尾部尺寸与目标一致才认。
    static func encode(photo: CGImage, width: Int, height: Int) -> Data? {
        guard writerAvailable,
              let cropped = aspectFill(photo, width: width, height: height)
        else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilashift-cpbitmap-\(UUID().uuidString).cpbitmap")
        defer { try? FileManager.default.removeItem(at: url) }
        var error: NSError?
        guard GXCPBitmapWriteImage(cropped, url, &error),
              let data = try? Data(contentsOf: url), !data.isEmpty,
              let size = CPBitmapTemplate.pixelSize(data),
              size.width == width, size.height == height
        else { return nil }
        return data
    }

    private static func withTempFile<T>(_ data: Data,
                                        _ body: (URL) -> T?) -> T? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilashift-cpbitmap-\(UUID().uuidString).cpbitmap")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return body(url)
    }

    private static func aspectFill(_ image: CGImage,
                                   width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        let scale = max(CGFloat(width) / CGFloat(image.width),
                        CGFloat(height) / CGFloat(image.height))
        let drawnWidth = CGFloat(image.width) * scale
        let drawnHeight = CGFloat(image.height) * scale
        context.draw(image, in: CGRect(
            x: (CGFloat(width) - drawnWidth) / 2,
            y: (CGFloat(height) - drawnHeight) / 2,
            width: drawnWidth, height: drawnHeight))
        return context.makeImage()
    }
}

// MARK: - 错误

enum CarPlayWallpaperError: LocalizedError {
    case tokenNeeded
    case outsideWhitelist
    case unsupportedFormat(String)
    case photoUnreadable
    case verifyFailed(String)
    case noBackup(String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .tokenNeeded:
            return LilaCopy.localized(
                "还没有可用的 令牌通道，读不到 CarPlay 壁纸缓存。随机包名证书请先在 令牌助手生成令牌，再粘贴导入；通配或匹配证书可直接使用。",
                "No usable token channel yet, so the CarPlay wallpaper cache cannot be read. With a random-bundle certificate, mint a token in the token helper and paste it here; wildcard or matching certificates work directly.")
        case .outsideWhitelist:
            return LilaCopy.localized(
                "目标路径不在 CarPlay 壁纸缓存白名单内，已拒绝写入。",
                "The target path is outside the CarPlay wallpaper cache whitelist; nothing was written.")
        case .unsupportedFormat(let name):
            return LilaCopy.localized(
                "\(name) 不是可识别的裸像素 CPBitmap（签名或布局不符），已拒绝覆写，避免写坏缓存。",
                "\(name) is not a recognized raw-pixel CPBitmap (signature or layout mismatch); refusing to overwrite it.")
        case .photoUnreadable:
            return LilaCopy.localized("所选照片无法读取，请换一张再试。",
                                      "The selected photo could not be read; try another one.")
        case .verifyFailed(let name):
            return LilaCopy.localized(
                "\(name) 写后回读校验不一致，已尝试恢复原图。请重新连接车机确认壁纸状态。",
                "\(name) failed read-back verification after writing; restoring the original was attempted. Reconnect to the car to check the wallpaper.")
        case .noBackup(let name):
            return LilaCopy.localized(
                "\(name) 没有原图备份，无法恢复。连车机在 CarPlay 设置→壁纸重新切换图案可让系统重新生成。",
                "\(name) has no original backup to restore. Switching patterns in CarPlay Settings → Wallpaper lets the system regenerate it.")
        case .message(let text):
            return text
        }
    }
}

// MARK: - 缓存条目

struct CarPlayCacheEntry: Identifiable, Equatable, Sendable {
    let fileName: String
    let path: String
    let color: String
    let appearance: CarPlayAppearance
    /// nil 表示签名/布局不可识别，只展示不允许覆写。
    let width: Int?
    let height: Int?
    let byteCount: Int
    let hasBackup: Bool
    /// 当前内容与原图备份不同（已被替换）。
    let isReplaced: Bool
    /// 缩略图 PNG（本机生成，不含上游素材）。
    let thumbnailPNG: Data?

    var id: String { fileName }
    var isSupported: Bool { width != nil }
}

struct CarPlayScanResult: Sendable {
    var entries: [CarPlayCacheEntry] = []
    /// 找到容器但缓存目录不存在/为空：还没连过车机或没切换过图案。
    var cacheMissing = false
    /// 连容器都没找到：同样引导先连车机。
    var containerMissing = false
}

// MARK: - Store

enum CarPlayWallpaperStore {
    static let bundleID = "com.apple.CarPlayWallpaper"
    static let containersRoot = "/private/var/mobile/Containers/Data/Application"
    static let cacheRelativePath =
        "Library/Caches/MappedImageCache/com.apple.CarPlayApp.wallpaper-images"

    private static var backupDirectory: URL {
        // `.first` with a temporary-directory fallback instead of
        // the old `[0]` subscript (sweep item 11): the documents
        // directory is always present on iOS in practice, but a
        // forced subscript is a crash class, not a shortcut.
        (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("CarPlayWallpaperBackups", isDirectory: true)
    }

    // MARK: 白名单

    /// 缓存目录必须是 Application 下的直接 UUID 容器 + 固定相对路径。
    static func isAllowedCacheDirectory(_ path: String) -> Bool {
        let suffix = "/" + cacheRelativePath
        guard path.hasSuffix(suffix) else { return false }
        let container = String(path.dropLast(suffix.count))
        let prefix = containersRoot + "/"
        guard container.hasPrefix(prefix) else { return false }
        let name = String(container.dropFirst(prefix.count))
        guard !name.contains("/"), let uuid = UUID(uuidString: name) else { return false }
        return uuid.uuidString.caseInsensitiveCompare(name) == .orderedSame
    }

    static func isAllowedCacheFile(_ path: String, in cacheDirectory: String) -> Bool {
        guard isAllowedCacheDirectory(cacheDirectory),
              path.hasPrefix(cacheDirectory + "/"), !path.contains("..")
        else { return false }
        let name = (path as NSString).lastPathComponent
        guard path == cacheDirectory + "/" + name else { return false }
        return CarPlayCacheName.parse(name) != nil
    }

    // MARK: 通道与容器发现

    private static func grantContainersRoot() throws {
        Hotd0g.consumeSavedTokens()
        do {
            try Hotd0g.grant(containersRoot)
        } catch {
            if !Hotd0g.hasTokenCoverage(for: containersRoot) && !Hotd0g.isUnsandboxed {
                throw CarPlayWallpaperError.tokenNeeded
            }
        }
    }

    private static func metadataIdentifier(of container: String) -> String? {
        for name in [".com.apple.mobile_container_manager.metadata.plist",
                     "com.apple.mobile_container_manager.metadata.plist"] {
            guard let data = (try? Hotd0g.readOptional(container + "/" + name)) ?? nil,
                  let plist = try? PropertyListSerialization.propertyList(
                      from: data, options: [], format: nil) as? [String: Any],
                  let id = plist["MCMMetadataIdentifier"] as? String, !id.isEmpty
            else { continue }
            return id
        }
        return nil
    }

    /// 定位 CarPlay 壁纸容器：共享清单优先（60000017）；
    /// 清单没有时才走根目录遍历，元数据标识优先，元数据读不到时
    /// 以「缓存目录里有系统命名的壁纸文件」为标记且必须唯一命中。
    /// 返回 nil 表示没连过车机、容器尚未生成。
    private static func discoverCacheDirectory() throws -> String? {
        // Manifest first (60000017): the shared LaunchServices
        // inventory maps this bundle ID to its container with no
        // per-container channel calls at all. The root walk that
        // used to be the only path granted and read EVERY
        // container on the device and could park the page for
        // minutes (or forever, on a stalled call).
        if let container = ContainerInventory.containers(for: bundleID).first {
            try? Hotd0g.grant(container)
            let cacheDir = container + "/" + cacheRelativePath
            try? Hotd0g.grant(cacheDir)
            return cacheDir
        }
        try grantContainersRoot()
        let entries = Hotd0g.listDirectory(containersRoot)
        if entries.isEmpty, !Hotd0g.isUnsandboxed,
           !Hotd0g.hasTokenCoverage(for: containersRoot) {
            throw CarPlayWallpaperError.tokenNeeded
        }
        var metadataMatches: [String] = []
        var markerMatches: [String] = []
        var identifications = 0
        for entry in entries {
            // Bounded fallback walk (60000017): cancellation
            // checkpoints between containers and the same
            // identification cap as AppGlassStore.
            if Task.isCancelled { throw CancellationError() }
            guard identifications < 512 else { break }
            identifications += 1
            let container = containersRoot + "/" + entry
            guard UUID(uuidString: entry) != nil else { continue }
            try? Hotd0g.grant(container)
            if let id = metadataIdentifier(of: container) {
                if id == bundleID { metadataMatches.append(container) }
                continue
            }
            let cacheDir = container + "/" + cacheRelativePath
            try? Hotd0g.grant(cacheDir)
            let names = Hotd0g.listDirectory(cacheDir)
            if names.contains(where: { CarPlayCacheName.parse($0) != nil }) {
                markerMatches.append(container)
            }
        }
        let chosen: String?
        if metadataMatches.count == 1 {
            chosen = metadataMatches[0]
        } else if metadataMatches.isEmpty, markerMatches.count == 1 {
            chosen = markerMatches[0]
        } else if metadataMatches.count > 1 {
            chosen = metadataMatches.sorted()[0]
        } else {
            chosen = nil
        }
        return chosen.map { $0 + "/" + cacheRelativePath }
    }

    // MARK: 备份

    private static func backupURL(for fileName: String) -> URL {
        backupDirectory.appendingPathComponent(fileName)
    }

    /// 首次见到即备份且永不覆盖已有备份，保证恢复的始终是原图。
    private static func ensureBackup(fileName: String, currentData: Data) {
        let url = backupURL(for: fileName)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.createDirectory(
            at: backupDirectory, withIntermediateDirectories: true)
        try? currentData.write(to: url, options: .atomic)
    }

    private static func sha256(_ data: Data) -> String {
        // ADR-2-08: BackupEngine owns the only SHA-256
        // implementation; this helper delegates to it.
        BackupEngine.sha256Hex(of: data)
    }

    // MARK: 扫描

    static func scan() throws -> CarPlayScanResult {
        guard let cacheDir = try discoverCacheDirectory() else {
            return CarPlayScanResult(containerMissing: true)
        }
        return try scanCacheDirectory(cacheDir)
    }

    /// Bounded presence check for aggregate pages (one-click
    /// restore, 60000017): shared-inventory lookup plus reading
    /// the already-located cache directory ONLY — never the
    /// fallback root walk, so an aggregate scan cannot inherit
    /// the full discovery cost. A container the inventory does
    /// not map reports `containerMissing` here even though the
    /// CarPlay page's own full scan might still find it.
    static func scanInventoryOnly() -> CarPlayScanResult {
        guard let container = ContainerInventory.containers(for: bundleID).first
        else { return CarPlayScanResult(containerMissing: true) }
        try? Hotd0g.grant(container)
        let cacheDir = container + "/" + cacheRelativePath
        return (try? scanCacheDirectory(cacheDir))
            ?? CarPlayScanResult(containerMissing: true)
    }

    private static func scanCacheDirectory(_ cacheDir: String) throws -> CarPlayScanResult {
        try? Hotd0g.grant(cacheDir)
        let names = Hotd0g.listDirectory(cacheDir)
            .filter { CarPlayCacheName.parse($0) != nil }
            .sorted { lhs, rhs in
                // 同色浅色在前、深色在后，其余按文件名。
                let a = CarPlayCacheName.parse(lhs)!
                let b = CarPlayCacheName.parse(rhs)!
                if a.color != b.color { return a.color < b.color }
                if a.appearance != b.appearance { return a.appearance == .light }
                return lhs < rhs
            }
        guard !names.isEmpty else {
            return CarPlayScanResult(cacheMissing: true)
        }
        var result = CarPlayScanResult()
        for name in names {
            let path = cacheDir + "/" + name
            guard isAllowedCacheFile(path, in: cacheDir),
                  let parsed = CarPlayCacheName.parse(name),
                  let data = try Hotd0g.readOptional(path), !data.isEmpty
            else { continue }
            let template = CPBitmapTemplate.parse(data)
            // 压缩格式也先备份原图，恢复不依赖裸像素解析。
            ensureBackup(fileName: name, currentData: data)
            // 裸像素识别不了时走系统解码（真机压缩缓存主路径）。
            let decoded = template == nil ? CPBitmapSystemCodec.decode(data) : nil
            if template == nil, decoded == nil {
                FacetLog.shared.append("[carplay] unrecognized \(name): "
                    + CPBitmapTemplate.diagnostic(data))
            }
            let backup = try? Data(contentsOf: backupURL(for: name))
            result.entries.append(CarPlayCacheEntry(
                fileName: name, path: path, color: parsed.color,
                appearance: parsed.appearance,
                width: template?.width ?? decoded?.width,
                height: template?.height ?? decoded?.height,
                byteCount: data.count,
                hasBackup: backup != nil,
                isReplaced: backup.map { sha256($0) != sha256(data) } ?? false,
                thumbnailPNG: template.flatMap { thumbnail(template: $0, data: data) }
                    ?? decoded.flatMap { thumbnail(image: $0) }))
        }
        if result.entries.isEmpty {
            result.cacheMissing = true
        }
        return result
    }

    private static func thumbnail(template: CPBitmapTemplate, data: Data) -> Data? {
        guard let image = template.previewImage(from: data) else { return nil }
        return thumbnail(image: image)
    }

    private static func thumbnail(image: CGImage) -> Data? {
        let maxWidth: CGFloat = 480
        let scale = min(1, maxWidth / CGFloat(image.width))
        let size = CGSize(width: CGFloat(image.width) * scale,
                          height: CGFloat(image.height) * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let thumb = renderer.image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
        return thumb.pngData()
    }

    // MARK: 替换 / 恢复 / 清缓存

    /// 选照片覆写单个缓存文件：备份后覆写，写后回读校验。
    static func replace(entry: CarPlayCacheEntry, photoData: Data) throws {
        let cacheDir = (entry.path as NSString).deletingLastPathComponent
        guard isAllowedCacheFile(entry.path, in: cacheDir) else {
            throw CarPlayWallpaperError.outsideWhitelist
        }
        guard let photo = UIImage(data: photoData),
              let cgImage = normalizedCGImage(photo) else {
            throw CarPlayWallpaperError.photoUnreadable
        }
        try grantContainersRoot()
        try? Hotd0g.grant(cacheDir)
        guard let current = try Hotd0g.readOptional(entry.path),
              !current.isEmpty else {
            throw CarPlayWallpaperError.unsupportedFormat(entry.fileName)
        }
        ensureBackup(fileName: entry.fileName, currentData: current)
        // 裸像素：保留尾部重绘；压缩格式：系统解码取尺寸、系统写入器编码。
        let rendered: Data?
        let sizeDescription: String
        if let template = CPBitmapTemplate.parse(current) {
            rendered = template.render(image: cgImage, originalData: current)
            sizeDescription = "\(template.width)x\(template.height) raw"
        } else if let decoded = CPBitmapSystemCodec.decode(current) {
            rendered = CPBitmapSystemCodec.encode(
                photo: cgImage, width: decoded.width, height: decoded.height)
            sizeDescription = "\(decoded.width)x\(decoded.height) system"
        } else {
            FacetLog.shared.append("[carplay] unrecognized \(entry.fileName): "
                + CPBitmapTemplate.diagnostic(current))
            throw CarPlayWallpaperError.unsupportedFormat(entry.fileName)
        }
        guard let rendered,
              CPBitmapTemplate.hasValidSignature(rendered) else {
            throw CarPlayWallpaperError.unsupportedFormat(entry.fileName)
        }
        try Hotd0g.write(entry.path, rendered)
        let readBack = try Hotd0g.readOptional(entry.path)
        guard readBack == rendered else {
            // 回读不一致：尽力写回原图，再如实报错。
            if let backup = try? Data(contentsOf: backupURL(for: entry.fileName)) {
                try? Hotd0g.write(entry.path, backup)
            }
            throw CarPlayWallpaperError.verifyFailed(entry.fileName)
        }
        FacetLog.shared.append("[carplay] replaced \(entry.fileName) "
            + "\(sizeDescription), read-back verified")
    }

    /// 一键恢复单个原图备份，写后回读校验。
    static func restore(entry: CarPlayCacheEntry) throws {
        let cacheDir = (entry.path as NSString).deletingLastPathComponent
        guard isAllowedCacheFile(entry.path, in: cacheDir) else {
            throw CarPlayWallpaperError.outsideWhitelist
        }
        // 压缩原图备份同样可恢复：签名成立或系统可解码即认。
        guard let backup = try? Data(contentsOf: backupURL(for: entry.fileName)),
              CPBitmapTemplate.hasValidSignature(backup)
                || CPBitmapSystemCodec.decode(backup) != nil else {
            throw CarPlayWallpaperError.noBackup(entry.fileName)
        }
        try grantContainersRoot()
        try? Hotd0g.grant(cacheDir)
        try Hotd0g.write(entry.path, backup)
        guard try Hotd0g.readOptional(entry.path) == backup else {
            throw CarPlayWallpaperError.verifyFailed(entry.fileName)
        }
        FacetLog.shared.append("[carplay] restored \(entry.fileName), read-back verified")
    }

    /// Batch restore collects per-item results instead of
    /// throwing at the first failure: one bad entry must not
    /// discard the count of the ones already restored, and
    /// the caller reports both halves.
    static func restoreAll(entries: [CarPlayCacheEntry]) -> (restored: Int, failures: [String]) {
        var restored = 0
        var failures: [String] = []
        for entry in entries where entry.hasBackup && entry.isReplaced {
            do {
                try restore(entry: entry)
                restored += 1
            } catch {
                failures.append("\(entry.fileName): \(error.localizedDescription)")
            }
        }
        return (restored, failures)
    }

    /// 清除全部壁纸缓存与原图备份（破坏性，调用方必须二次确认）。
    /// 只删白名单内的缓存文件与本机备份目录。
    static func clearCache(entries: [CarPlayCacheEntry]) throws -> Int {
        try grantContainersRoot()
        var removed = 0
        for entry in entries {
            let cacheDir = (entry.path as NSString).deletingLastPathComponent
            guard isAllowedCacheFile(entry.path, in: cacheDir) else { continue }
            try? Hotd0g.grant(cacheDir)
            try Hotd0g.remove(entry.path)
            removed += 1
        }
        try? FileManager.default.removeItem(at: backupDirectory)
        FacetLog.shared.append("[carplay] cleared \(removed) cache file(s) and backups")
        return removed
    }

    /// 按 EXIF 方向摆正照片，避免横竖图写进车机后旋转。
    private static func normalizedCGImage(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up { return image.cgImage }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.cgImage
    }
}
