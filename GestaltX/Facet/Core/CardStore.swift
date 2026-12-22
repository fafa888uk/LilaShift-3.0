// SPDX-License-Identifier: GPL-3.0-only
//
//  CardStore.swift
//  钱包卡面的读取、写入、缓存失效与备份还原。
//
//  通道：hotd0g（WCLab 2.x 实现）。到 /private/var/mobile/Library 走
//  com.apple.FileProvider.LocalStorage 的 `fid=<inode>` 路由，先用
//  /private/var/mobile 锚点逐级 readdir 求出 inode，再让 siriactionsd 发租约。
//

import Foundation
import UIKit

enum CardStoreError: LocalizedError {
    case lease(String)
    case list(String)
    case io(String)
    case noCards

    var errorDescription: String? {
        switch self {
        case .lease(let s): return L("Could not obtain a lease:") + " " + s
        case .list(let s): return L("Could not list cards:") + " " + s
        case .io(let s): return L("Read/write failed:") + " " + s
        case .noCards: return L("No .pkpass found in the Passes directory")
        }
    }
}

final class CardStore {
    static let shared = CardStore()

    private let fm = FileManager.default
    /// Serialises scan / backups / apply / restore: the wallet
    /// page, the backups page and a manual refresh can all reach
    /// the shared store from detached tasks, and unsynchronised
    /// mutation of cardsRoot / accessMethod from two threads is
    /// a hard exclusivity crash. Recursive because apply and
    /// restore call backups() / acquire() internally.
    private let lock = NSRecursiveLock()
    private(set) var cardsRoot: String?
    private(set) var passesRoot: String?
    private(set) var accessMethod = "hotd0g"

    private let candidates = [
        "/private/var/mobile/Library/Passes/Cards",
        "/private/var/mobile/Library/Passes",
    ]

    private var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var legacyBaseDirectory: URL {
        documents.appendingPathComponent("CardFace", isDirectory: true)
    }
    private var baseDirectory: URL {
        if let root = cardsRoot {
            return URL(fileURLWithPath: root, isDirectory: true)
                .appendingPathComponent(".facet-backups", isDirectory: true)
        }
        return legacyBaseDirectory
    }
    private var backupsDirectory: URL {
        baseDirectory.appendingPathComponent("Backups", isDirectory: true)
    }
    private var indexURL: URL {
        baseDirectory.appendingPathComponent("applied.json")
    }

    private func migrateLegacyBackupsIfNeeded(to root: String) {
        let destBase = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent(".facet-backups", isDirectory: true)
        let destBackups = destBase.appendingPathComponent("Backups", isDirectory: true)
        let legacyBackups = legacyBaseDirectory.appendingPathComponent("Backups", isDirectory: true)
        if fm.fileExists(atPath: legacyBackups.path),
           let items = try? fm.contentsOfDirectory(at: legacyBackups, includingPropertiesForKeys: nil),
           !items.isEmpty {
            try? Hotd0g.ensureDirectory(destBackups.path)
            for item in items {
                let target = destBackups.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                if !fm.fileExists(atPath: target.path) {
                    try? fm.copyItem(at: item, to: target)
                }
            }
            try? fm.removeItem(at: legacyBackups)
        }
        let legacyIndex = legacyBaseDirectory.appendingPathComponent("applied.json")
        let destIndex = destBase.appendingPathComponent("applied.json")
        if fm.fileExists(atPath: legacyIndex.path) && !fm.fileExists(atPath: destIndex.path) {
            try? Hotd0g.ensureDirectory(destBase.path)
            try? fm.copyItem(at: legacyIndex, to: destIndex)
            try? fm.removeItem(at: legacyIndex)
        }
    }

    // MARK: - 租约

    @discardableResult
    func acquire() throws -> String {
        lock.lock(); defer { lock.unlock() }
        if let root = cardsRoot, fm.fileExists(atPath: root) {
            return root
        }
        var failures: [String] = []
        for candidate in candidates {
            do {
                // Same AirBeep shim the other tools use: one clean XPC client.
                try Hotd0g.grant(candidate)
            } catch {
                failures.append("\(candidate): \(error.localizedDescription)")
                continue
            }
            var root = candidate
            if candidate.hasSuffix("/Passes"),
               fm.fileExists(atPath: candidate + "/Cards") {
                root = candidate + "/Cards"
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else {
                failures.append("\(candidate): grant acquired but directory could not be opened")
                continue
            }
            cardsRoot = root
            passesRoot = (root as NSString).deletingLastPathComponent
            accessMethod = "hotd0g · AirBeep shim"
            migrateLegacyBackupsIfNeeded(to: root)
            FacetLog.shared.append("[wallet] grant \(root) via \(accessMethod)")
            return root
        }
        FacetLog.shared.append("[wallet] lease failed: " + failures.joined(separator: " | "))
        throw CardStoreError.lease(failures.joined(separator: " | "))
    }

    // MARK: - 扫描

    func scan() throws -> [WalletCard] {
        lock.lock(); defer { lock.unlock() }
        let root = try acquire()
        let names: [String]
        do {
            names = try fm.contentsOfDirectory(atPath: root)
        } catch {
            throw CardStoreError.list(error.localizedDescription)
        }
        let applied = loadAppliedIndex()
        var cards: [WalletCard] = []
        // Stage log first: if entry ever dies again, the session
        // log shows whether it got past grant / listing / decode.
        FacetLog.shared.append("[wallet] scan: listing \(names.count) entries in \(root)")
        for name in names.sorted() where name.hasSuffix(".pkpass") {
            let id = String(name.dropLast(".pkpass".count))
            guard !id.isEmpty, !id.contains("/") else { continue }
            let dir = root + "/" + name
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir),
                  isDir.boolValue else { continue }
            let meta = readPassJSON(dir)
            // Per-card fault tolerance (port of fix-all 440a8fd):
            // one card's art failing may only cost that card its
            // thumbnail — never the whole scan. Opening the page
            // runs this path, so a crash here is "dies on tap".
            // Art size is checked BEFORE reading; oversized art is
            // skipped, never loaded whole for a list thumbnail.
            //
            // Thumbnail production is the pipeline every working
            // build used (transplant through 58000058):
            // image(fromArt:) → thumbnail(fromImage:). The scan's
            // thumbnail data is the detail page's ONLY input that
            // changed in the regression builds — 58000059
            // (78ee9ae) switched production to the ImageIO
            // thumbnail path and 58000061 (ecb7c94) to
            // thumbnailPNG(fromArt:), while CardDetailView itself
            // has not changed since the transplant; tapping any
            // card started crashing in exactly those builds. So
            // production reverts to the proven pipeline. The
            // input gates stay: byte-size check before the read
            // (below) and the byte/pixel validation inside
            // image(fromArt:) with its capped PDF rendering.
            var thumb: Data?
            var hash = "-"
            autoreleasepool {
                guard let candidate = firstArtCandidate(in: dir) else {
                    FacetLog.shared.append("[wallet] scan \(id): no art file")
                    return
                }
                let kind = (candidate.name as NSString).pathExtension.lowercased()
                guard candidate.byteCount <= Self.maxArtBytes else {
                    FacetLog.shared.append("[wallet] scan \(id): skip oversized art \(candidate.name) bytes=\(candidate.byteCount) type=\(kind)")
                    return
                }
                guard let art = fm.contents(atPath: candidate.path), !art.isEmpty else {
                    FacetLog.shared.append("[wallet] scan \(id): art unreadable \(candidate.name) bytes=\(candidate.byteCount) type=\(kind)")
                    return
                }
                hash = Self.digest(art)
                let pixels = Skins.pixelSize(ofArt: art)
                let pixelText = pixels.map { "\(Int($0.width))x\(Int($0.height))" } ?? "unknown"
                thumb = Skins.image(fromArt: art).flatMap { Skins.thumbnail(fromImage: $0) }
                FacetLog.shared.append("[wallet] scan \(id): art \(candidate.name) bytes=\(candidate.byteCount) type=\(kind) pixels=\(pixelText) thumb=\(thumb == nil ? "placeholder" : "ok")")
            }
            cards.append(WalletCard(
                id: id,
                directory: dir,
                organization: meta.organization,
                title: meta.title,
                network: meta.network,
                passType: meta.passType,
                thumbnailPNG: thumb,
                appliedAt: applied[id].map { Date(timeIntervalSince1970: $0) },
                artworkHash: hash
            ))
        }
        if cards.isEmpty { throw CardStoreError.noCards }
        FacetLog.shared.append("[wallet] scan: \(cards.count) pass(es) in \(root)")
        for card in cards {
            FacetLog.shared.append("[wallet] \(card.displayName) · \(card.id.prefix(10)) · art=\(card.artworkHash.prefix(10))")
        }
        return cards
    }

    // MARK: - 写入卡面

    struct ApplyResult {
        let written: Int
        let artworkHash: String
        let backupID: String?
    }

    func apply(pngData: Data, to card: WalletCard, log: @escaping (String) -> Void) throws -> ApplyResult {
        lock.lock(); defer { lock.unlock() }
        let root = try acquire()
        let passDir = root + "/" + card.id + ".pkpass"
        guard fm.fileExists(atPath: passDir) else {
            throw CardStoreError.io("\(passDir) 不存在")
        }
        guard let image = UIImage(data: pngData) else {
            throw CardStoreError.io("图片解码失败")
        }

        let plan = Self.artPlan(in: passDir, image: image, fileManager: fm)
        guard !plan.isEmpty else {
            throw CardStoreError.io("这张卡只有 icon/logo，没有可替换的卡面文件")
        }
        var skins: [String: Data] = [:]
        for item in plan { skins[item.name] = item.data }
        FacetLog.shared.append("[wallet] apply → \(card.displayName)")
        log("按卡内现有文件生成 \(skins.count) 个卡面：\(skins.keys.sorted().joined(separator: ", "))")

        let stamp = Self.stamp()
        let backupID = "\(card.id)-\(stamp)-\(UUID().uuidString)"
        let backupDir = backupsDirectory.appendingPathComponent(backupID, isDirectory: true)
        var entries: [BackupManifest.Entry] = []
        var published = false
        // 清单发布前没有改动原卡，只清理本次未完成的备份。发布后即使写入失败也要保留。
        defer {
            if !published {
                try? fm.removeItem(at: backupDir)
            }
        }

        // 1. 备份被覆盖的文件
        try fm.createDirectory(at: backupDir.appendingPathComponent("files"),
                               withIntermediateDirectories: true)
        for (name, _) in skins.sorted(by: { $0.key < $1.key }) {
            let target = passDir + "/" + name
            let existed = fm.fileExists(atPath: target)
            if existed {
                let stored = "skin__" + name
                do {
                    try fm.copyItem(atPath: target,
                                    toPath: backupDir.appendingPathComponent("files/" + stored).path)
                } catch {
                    throw CardStoreError.io("备份 \(name) 失败：\(error.localizedDescription)")
                }
            }
            entries.append(.init(kind: "skin", target: name, existed: existed, storage: existed ? "skin__" + name : nil))
        }

        // 先备份缓存，清单落盘后才允许修改卡面，确保中途失败也能在列表找到备份。
        var cacheTargets: [URL] = []
        for ext in [".cache", ".pkcache"] {
            let cacheDir = root + "/" + card.id + ext
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: cacheDir, isDirectory: &isDir), isDir.boolValue else { continue }
            for leaf in ["FrontFace", "Preview", "PlaceHolder"] {
                let target = cacheDir + "/" + leaf
                let existed = fm.fileExists(atPath: target)
                if existed {
                    let url = URL(fileURLWithPath: target)
                    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        throw CardStoreError.io("缓存不是普通文件：\(leaf)")
                    }
                    let stored = "cache__\(ext)__\(leaf)"
                    try fm.copyItem(atPath: target,
                                    toPath: backupDir.appendingPathComponent("files/" + stored).path)
                }
                entries.append(.init(kind: "cache", target: "\(ext)|\(leaf)", existed: existed,
                                     storage: existed ? "cache__\(ext)__\(leaf)" : nil))
                cacheTargets.append(URL(fileURLWithPath: target))
            }
        }
        let manifest = BackupManifest(id: backupID, cardID: card.id, cardName: card.displayName,
                                      createdAt: Date().timeIntervalSince1970, direction: "flash",
                                      entries: entries)
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: backupDir.appendingPathComponent("manifest.json"), options: .atomic)
        published = true

        // 2. 写入皮肤
        var written = 0
        for (name, data) in skins.sorted(by: { $0.key < $1.key }) {
            let target = passDir + "/" + name
            do {
                try data.write(to: URL(fileURLWithPath: target))
                written += 1
            } catch {
                throw CardStoreError.io("写 \(name) 失败：\(error.localizedDescription)")
            }
        }
        log("已写入 \(written) 个皮肤文件")

        // 3. 失效缓存
        let corrupted = Data("corrupted".utf8)
        for target in cacheTargets {
            try corrupted.write(to: target)
        }

        // 4. 回读校验
        var verified = 0
        for (name, expected) in skins {
            let actual = try Data(contentsOf: URL(fileURLWithPath: passDir + "/" + name))
            guard actual == expected else {
                throw CardStoreError.io("回读 \(name) 内容不一致")
            }
            verified += 1
        }
        let primary = skins["cardBackgroundCombined@3x.png"]
            ?? skins["cardBackgroundCombined@2x.png"]
            ?? skins["cardBackgroundCombined.pdf"]
            ?? skins.first?.value ?? Data()
        let hash = Self.digest(primary)
        log("校验通过 \(verified)/\(skins.count) 个文件 sha256=\(hash.prefix(12))…")

        // 5. 所有卡面校验成功后才更新索引。
        var index = loadAppliedIndex()
        index[card.id] = Date().timeIntervalSince1970
        saveAppliedIndex(index)
        pruneBackups(cardID: card.id, keep: 8)

        return ApplyResult(written: written, artworkHash: hash, backupID: backupID)
    }

    // MARK: - 备份

    func backups() -> [BackupEntry] {
        lock.lock(); defer { lock.unlock() }
        _ = try? acquire()
        let basePath = backupsDirectory.path
        let names = Hotd0g.listDirectory(basePath)
        guard !names.isEmpty else {
            return []
        }
        var out: [BackupEntry] = []
        for name in names {
            let manifestPath = basePath + "/" + name + "/manifest.json"
            guard let data = (try? Hotd0g.readOptional(manifestPath)) ?? nil,
                  let manifest = try? JSONDecoder().decode(BackupManifest.self, from: data) else { continue }
            out.append(BackupEntry(id: manifest.id,
                                   cardID: manifest.cardID,
                                   cardName: manifest.cardName,
                                   createdAt: Date(timeIntervalSince1970: manifest.createdAt),
                                   fileCount: manifest.entries.filter { $0.existed }.count,
                                   direction: manifest.direction))
        }
        return out.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    func restore(backupID: String, log: @escaping (String) -> Void) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let root = try acquire()
        let dir = backupsDirectory.appendingPathComponent(backupID, isDirectory: true)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(BackupManifest.self, from: data) else {
            throw CardStoreError.io("备份清单读不出来")
        }
        let passDir = root + "/" + manifest.cardID + ".pkpass"
        guard fm.fileExists(atPath: passDir) else {
            throw CardStoreError.io("\(passDir) 不在了")
        }
        // 在修改任何卡面前读取全部原件。旧版本可能只留下清单，缺少缓存副本。
        var operations: [(target: URL, original: Data?)] = []
        guard manifest.id == backupID, !manifest.cardID.contains("/"),
              manifest.entries.contains(where: { $0.kind == "skin" }) else {
            throw CardStoreError.io("备份清单无效")
        }
        for entry in manifest.entries {
            let target: URL
            if entry.kind == "skin", !entry.target.contains("/"), Self.artKind(for: entry.target) != nil {
                target = URL(fileURLWithPath: passDir).appendingPathComponent(entry.target)
            } else if entry.kind == "cache" {
                let parts = entry.target.components(separatedBy: "|")
                guard parts.count == 2, [".cache", ".pkcache"].contains(parts[0]),
                      ["FrontFace", "Preview", "PlaceHolder"].contains(parts[1]) else {
                    throw CardStoreError.io("缓存备份清单无效")
                }
                let cacheDir = root + "/" + manifest.cardID + parts[0]
                // 系统可能已清理整个缓存目录，此时无需重建缓存。
                guard fm.fileExists(atPath: cacheDir) else {
                    continue
                }
                target = URL(fileURLWithPath: cacheDir).appendingPathComponent(parts[1])
            } else {
                throw CardStoreError.io("无法识别备份项")
            }
            if fm.fileExists(atPath: target.path) {
                guard try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CardStoreError.io("还原目标不是普通文件")
                }
            }
            if entry.existed {
                guard let storage = entry.storage, !storage.contains("/") else {
                    throw CardStoreError.io("缺少备份文件名")
                }
                let source = dir.appendingPathComponent("files/" + storage)
                let original = try StoredFile.readIfPresent(source)
                if entry.kind == "cache", original == nil {
                    log("旧备份缺少缓存 \(entry.target)，保留现有缓存")
                    continue
                }
                guard let original, entry.kind != "skin" || !original.isEmpty else {
                    throw CardStoreError.io("缺少有效卡面备份：\(entry.target)")
                }
                operations.append((target, original))
            } else {
                operations.append((target, nil))
            }
        }

        var restored = 0
        for (target, original) in operations {
            if let original {
                try original.write(to: target)
                guard try Data(contentsOf: target) == original else {
                    throw CardStoreError.io("还原校验失败：\(target.lastPathComponent)")
                }
                restored += 1
            } else if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
        }
        log("还原 \(restored) 个文件")
        var index = loadAppliedIndex()
        index.removeValue(forKey: manifest.cardID)
        saveAppliedIndex(index)
        return restored
    }

    func deleteBackup(backupID: String) {
        lock.lock(); defer { lock.unlock() }
        _ = try? acquire()
        Hotd0g.removeDirectoryRecursive(backupsDirectory.appendingPathComponent(backupID, isDirectory: true).path)
    }

    // MARK: - 诊断

    func diagnostics() -> String {
        lock.lock(); defer { lock.unlock() }
        var lines: [String] = ["signing: " + Hotd0g.signingSummary()]
        lines.append("connect: " + (Hotd0g.connect() ? "ok" : "failed"))
        lines.append("cardsRoot: \(cardsRoot ?? "-")")
        for path in candidates {
            do { try Hotd0g.grant(path); lines.append("grant(\(path)) = ok") }
            catch { lines.append("grant(\(path)) = \(error.localizedDescription)") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 小工具

    /// File size without reading the file; nil when unknown.
    private func fileSize(_ path: String) -> Int? {
        (try? fm.attributesOfItem(atPath: path))?[.size] as? Int
    }

    private func readPassJSON(_ dir: String) -> (organization: String, title: String, network: String, passType: String) {
        let path = dir + "/pass.json"
        // pass.json is a few KB; refuse absurd sizes instead of
        // loading them whole into the scan.
        if let size = fileSize(path), size <= 0 || size > 1024 * 1024 {
            return ("", "", "", "")
        }
        guard let data = fm.contents(atPath: path),
              !data.isEmpty, data.count <= 1024 * 1024,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", "", "", "")
        }
        let org = obj["organizationName"] as? String ?? ""
        let logo = obj["logoText"] as? String ?? ""
        let desc = obj["description"] as? String ?? ""
        let passType = obj["passTypeIdentifier"] as? String ?? ""
        var network = ""
        if let payment = obj["paymentInformation"] as? [String: Any] {
            network = payment["network"] as? String ?? ""
        }
        if network.isEmpty, let nfc = obj["nfc"] as? [String: Any] {
            network = nfc["message"] as? String ?? ""
        }
        var title = logo
        if title.isEmpty { title = desc }
        if title.isEmpty { title = org }
        return (org, title, network, passType)
    }

    private struct SkinFile {
        let name: String
        let data: Data
    }

    private enum ArtKind {
        case png(CGSize)
        case pdf
    }

    private static func artKind(for name: String) -> ArtKind? {
        let lower = name.lowercased()
        guard lower.hasSuffix(".png") || lower.hasSuffix(".pdf") else { return nil }
        let stems = ["cardbackgroundcombined", "background", "diffuse", "strip"]
        guard stems.contains(where: { lower.hasPrefix($0) }) else { return nil }
        if lower.hasSuffix(".pdf") { return .pdf }
        if lower.contains("@3x") { return .png(CGSize(width: 1536, height: 969)) }
        if lower.contains("@2x") { return .png(CGSize(width: 1024, height: 646)) }
        return .png(CGSize(width: 512, height: 323))
    }

    /// 卡里实际有哪些卡面文件就生成哪些，避免给 PDF-only 的八达通塞 PNG 反而没用。
    private static func artPlan(in dir: String, image: UIImage, fileManager fm: FileManager) -> [SkinFile] {
        let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        var out: [SkinFile] = []
        for name in names.sorted() {
            guard let kind = artKind(for: name) else { continue }
            switch kind {
            case .png(let size):
                if let data = Skins.png(from: image, size: size) {
                    out.append(SkinFile(name: name, data: data))
                }
            case .pdf:
                out.append(SkinFile(name: name, data: Skins.pdf(from: image)))
            }
        }
        return out
    }

    private static let artNames = [
        "cardBackgroundCombined@3x.png",
        "cardBackgroundCombined@2x.png",
        "cardBackgroundCombined.png",
        "cardBackgroundCombined.pdf",
        "strip@3x.png",
        "strip@2x.png",
        "strip.png",
        "strip.pdf",
        "background@3x.png",
        "background@2x.png",
        "background.png",
        "background.pdf",
        "diffuse@3x.png",
        "diffuse@2x.png",
        "diffuse.png",
    ]

    /// 首屏扫描允许读入的卡面资源上限；超过的一律先看大小就跳过，
    /// 不整份读入内存（真实卡面 PNG/PDF 一般远小于此）。
    private static let maxArtBytes = 16 * 1024 * 1024

    /// 找到第一份卡面资源，只查文件大小不读内容，读不读由调用方按上限决定。
    private func firstArtCandidate(in dir: String) -> (name: String, path: String, byteCount: Int)? {
        for name in Self.artNames {
            let path = dir + "/" + name
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? NSNumber, size.intValue > 0 else { continue }
            return (name, path, size.intValue)
        }
        return nil
    }

    private func loadAppliedIndex() -> [String: TimeInterval] {
        guard let data = try? Data(contentsOf: indexURL),
              let map = try? JSONDecoder().decode([String: TimeInterval].self, from: data) else { return [:] }
        return map
    }

    private func saveAppliedIndex(_ map: [String: TimeInterval]) {
        try? fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: indexURL)
        }
    }

    private func pruneBackups(cardID: String, keep: Int) {
        let all = backups().filter { $0.cardID == cardID }
        for entry in all.dropFirst(keep) {
            deleteBackup(backupID: entry.id)
        }
    }

    private static func digest(_ data: Data) -> String {
        BackupEngine.sha256Hex(of: data)
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}

struct BackupManifest: Codable {
    struct Entry: Codable {
        let kind: String      // skin / cache
        let target: String
        let existed: Bool
        let storage: String?
    }
    let id: String
    let cardID: String
    let cardName: String
    let createdAt: TimeInterval
    let direction: String
    let entries: [Entry]
}
