// SPDX-License-Identifier: GPL-3.0-only
//
//  WallpaperCatalogIncrement.swift
//  Placard increment: installed-wallpaper inventory plus a
//  user-configured wallpaper catalog source. Placard (frs0n,
//  GPL-3.0, checked at 7f470dd 2026-12-20; per-file check: no
//  SPDX headers, repository LICENSE is GPL v3, README states
//  incorporated code retains upstream licenses) browses
//  community catalogs, imports .tendies and lists installed
//  wallpapers. LilaShift already creates/imports/applies
//  .tendies packs (CustomizationStore); the increments here
//  are (1) a read-only inventory of what PosterBoard actually
//  holds, and (2) a catalog source that is OFF by default,
//  user-configured (HTTPS only), and only downloads a pack
//  after an explicit tap, validating it with the existing
//  CamloTendiesInspector before saving. No third-party
//  wallpaper assets are bundled; catalog content copyright
//  stays with its creators. No upstream code is copied.

import Foundation

struct InstalledWallpaperEntry: Identifiable, Equatable, Sendable {
    let provider: String
    let descriptorID: String?
    let folderName: String
    let fileCount: Int
    let byteCount: Int64
    var id: String { provider + "/" + folderName }
}

enum InstalledWallpaperInventory {
    /// Read-only walk of the PosterBoard container under lease.
    /// Throws with a plain reason when the container cannot be
    /// located/leased; never writes.
    static func list() throws -> [InstalledWallpaperEntry] {
        #if os(iOS) && !targetEnvironment(simulator)
        guard let path = GXCustomizationAccess.container(for: "com.apple.PosterBoard") else {
            throw CustomizationFailure(chinese: "无法定位 PosterBoard 容器，已装壁纸清单未获取。",
                                       english: "Could not locate the PosterBoard container; inventory unavailable.")
        }
        var outcome: Result<[InstalledWallpaperEntry], Error>!
        let root = URL(fileURLWithPath: path, isDirectory: true)
        guard GXCustomizationAccess.withLease(for: path, {
            outcome = Result { try scan(root: root) }
        }) else {
            throw CustomizationFailure(chinese: "无法取得 PosterBoard 容器访问权，已装壁纸清单未获取。",
                                       english: "Could not lease the PosterBoard container; inventory unavailable.")
        }
        return try outcome.get()
        #else
        throw CustomizationFailure(chinese: "模拟器无法读取已装壁纸清单。",
                                   english: "Installed-wallpaper inventory is unavailable in the Simulator.")
        #endif
    }

    /// Pure-ish scan over a PosterBoard container root (tests
    /// build a fixture tree). Layout:
    /// Library/Application Support/PRBPosterExtensionDataStore/
    ///   <version>/Extensions/<provider>/descriptors/<folder>/...
    static func scan(root: URL) throws -> [InstalledWallpaperEntry] {
        let fm = FileManager.default
        let store = root.appendingPathComponent(
            "Library/Application Support/PRBPosterExtensionDataStore",
            isDirectory: true)
        guard fm.fileExists(atPath: store.path) else { return [] }
        var entries: [InstalledWallpaperEntry] = []
        for version in try fm.contentsOfDirectory(atPath: store.path).sorted() {
            let extensions = store.appendingPathComponent(version)
                .appendingPathComponent("Extensions", isDirectory: true)
            guard let providers = try? fm.contentsOfDirectory(atPath: extensions.path)
            else { continue }
            for provider in providers.sorted() {
                let descriptors = extensions.appendingPathComponent(provider)
                    .appendingPathComponent("descriptors", isDirectory: true)
                guard let folders = try? fm.contentsOfDirectory(atPath: descriptors.path)
                else { continue }
                for folder in folders.sorted() {
                    let folderURL = descriptors.appendingPathComponent(folder,
                                                                        isDirectory: true)
                    var isDirectory: ObjCBool = false
                    guard fm.fileExists(atPath: folderURL.path,
                                        isDirectory: &isDirectory),
                          isDirectory.boolValue else { continue }
                    let measured = measure(folderURL)
                    let idFile = folderURL.appendingPathComponent(
                        "com.apple.posterkit.provider.descriptor.identifier")
                    let descriptorID = (try? String(contentsOf: idFile, encoding: .utf8))?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    entries.append(InstalledWallpaperEntry(
                        provider: provider,
                        descriptorID: (descriptorID?.isEmpty == false) ? descriptorID : nil,
                        folderName: folder,
                        fileCount: measured.files,
                        byteCount: measured.bytes))
                }
            }
        }
        return entries
    }

    private static func measure(_ folder: URL) -> (files: Int, bytes: Int64) {
        let fm = FileManager.default
        guard let iterator = fm.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]) else { return (0, 0) }
        var files = 0
        var bytes: Int64 = 0
        for case let url as URL in iterator {
            guard let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            files += 1
            bytes += Int64(values.fileSize ?? 0)
            if files >= 4000 { break }
        }
        return (files, bytes)
    }
}

/// One entry of a user-configured catalog. Documented format:
/// a JSON array of {"name": "...", "url": "https://.../x.tendies",
/// "author": "..."} objects. Only HTTPS pack URLs are accepted.
struct WallpaperCatalogEntry: Codable, Identifiable, Equatable, Sendable {
    let name: String
    let url: String
    var author: String?
    var id: String { url }

    var packURL: URL? {
        guard let parsed = URL(string: url), parsed.scheme == "https", parsed.host != nil,
              parsed.user == nil, parsed.password == nil else { return nil }
        return parsed
    }
}

enum WallpaperCatalogSource {
    static let enabledKey = "phase2.wallpaperCatalog.enabled"
    static let urlKey = "phase2.wallpaperCatalog.url"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    static var sourceURLText: String {
        get { UserDefaults.standard.string(forKey: urlKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: urlKey) }
    }

    /// Validate a catalog source URL: HTTPS only, no credentials.
    /// Empty text and malformed text are distinct failures so the
    /// UI never blames the wrong thing.
    static func validatedSourceURL(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CustomizationFailure(
                chinese: "目录地址还没填。请先填入 https 目录地址，再点载入。",
                english: "No catalog URL entered yet. Enter an https catalog URL first, then load.")
        }
        guard let url = URL(string: trimmed), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil else {
            throw CustomizationFailure(
                chinese: "目录地址格式不对：必须是 https 地址且不含账号密码，请检查后重试。",
                english: "Catalog URL is malformed: it must be an https URL without credentials. Check it and try again.")
        }
        return url
    }

    /// Persist the settings-card draft (toggle + URL) in one
    /// step. When enabling, the URL is validated first, so a bad
    /// draft never lands in defaults half-saved; when disabling,
    /// the text is stored as-is for later editing. Load uses this
    /// so it always acts on what the user sees on screen, not on
    /// a stale saved state.
    static func commitDraft(enabled: Bool, urlText: String) throws {
        if enabled {
            _ = try validatedSourceURL(urlText)
        }
        sourceURLText = urlText
        setEnabled(enabled)
    }

    static func decodeCatalog(_ data: Data) throws -> [WallpaperCatalogEntry] {
        let entries = try JSONDecoder().decode([WallpaperCatalogEntry].self, from: data)
        guard entries.count <= 500 else {
            throw CustomizationFailure(chinese: "目录条目过多（上限 500），未载入。",
                                       english: "Catalog has too many entries (max 500); not loaded.")
        }
        var seen = Set<String>()
        return entries.filter { $0.packURL != nil && !$0.name.isEmpty && seen.insert($0.id).inserted }
    }

    static func fetchCatalog() async throws -> [WallpaperCatalogEntry] {
        guard isEnabled else {
            throw CustomizationFailure(chinese: "目录源未开启。请先打开“开启目录源”开关，再点载入。",
                                       english: "Catalog source is off. Turn on the catalog source switch first, then load.")
        }
        let url = try validatedSourceURL(sourceURLText)
        let data: Data
        do {
            let temp = try await BoundedDownloader.shared.download(url, maximum: 2*1024*1024,
                budget: .sizeBased(maximum: 2*1024*1024)) {
                    $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil
                }
            defer { try? FileManager.default.removeItem(at: temp) }
            try Task.checkCancellation()
            data = try Data(contentsOf: temp)
        } catch BoundedDownloadError.httpStatus(let http) {
            throw CustomizationFailure(chinese: "目录源返回 HTTP \(http.statusCode)，未载入。请确认地址可用。",
                                       english: "Catalog returned HTTP \(http.statusCode).")
        } catch BoundedDownloadError.tooLarge {
            throw CustomizationFailure(chinese: "目录文件过大或为空。", english: "Catalog is too large or empty.")
        } catch {
            throw CustomizationFailure(
                chinese: "联网失败：\(error.localizedDescription)",
                english: "Network request failed: \(error.localizedDescription)")
        }
        guard data.count <= 2 * 1024 * 1024 else {
            throw CustomizationFailure(chinese: "目录文件过大（超过 2 MB），未载入。",
                                       english: "Catalog file is too large (over 2 MB); not loaded.")
        }
        do {
            return try decodeCatalog(data)
        } catch let failure as CustomizationFailure {
            throw failure
        } catch {
            throw CustomizationFailure(
                chinese: "目录内容解析失败：不是约定的 JSON 数组格式（每项含 name/url/author）。",
                english: "Catalog could not be parsed: expected a JSON array of name/url/author entries.")
        }
    }

    /// Download one pack after an explicit tap, validate it as
    /// a .tendies package, and save it for import through the
    /// existing wallpaper flow. Returns the saved file URL and
    /// the inspection report.
    static func downloadPack(_ entry: WallpaperCatalogEntry) async throws
        -> (url: URL, report: CamloTendiesReport) {
        guard isEnabled else {
            throw CustomizationFailure(chinese: "目录源已关闭，未下载。请先开启目录源。",
                                       english: "Catalog source is off; nothing downloaded. Enable it first.")
        }
        guard let packURL = entry.packURL else {
            throw CustomizationFailure(chinese: "该条目的壁纸地址无效（须为 https），未下载。",
                                       english: "This entry's pack URL is invalid (https required); nothing downloaded.")
        }
        let maxBytes = Int64(CamloTendiesInspector.sourceByteLimit)
        let temp = try await BoundedDownloader.shared.download(packURL, maximum: maxBytes,
            budget: .sizeBased(maximum: maxBytes)) {
                $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil
            }
        defer { try? FileManager.default.removeItem(at: temp) }
        try Task.checkCancellation()
        let folder = FileManager.default.urls(for: .documentDirectory,
                                              in: .userDomainMask)[0]
            .appendingPathComponent("WallpaperCatalogDownloads", isDirectory: true)
        try FileManager.default.createDirectory(at: folder,
                                                withIntermediateDirectories: true)
        let safeName = entry.name
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let fileURL = folder.appendingPathComponent(
            String((safeName.isEmpty ? "wallpaper" : safeName).prefix(42)) + "-" + UUID().uuidString + ".tendies")
        try FileManager.default.copyItem(at: temp, to: fileURL)
        do {
            let report = try CamloTendiesInspector.inspect(url: fileURL)
            guard !report.hasUnsafePaths else {
                try? FileManager.default.removeItem(at: fileURL)
                throw CustomizationFailure(
                    chinese: "壁纸包含不安全路径，已删除且未导入。",
                    english: "Pack contains unsafe paths; deleted and not imported.")
            }
            try Task.checkCancellation()
            return (fileURL, report)
        } catch let failure as CustomizationFailure {
            try? FileManager.default.removeItem(at: fileURL)
            throw failure
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            throw CustomizationFailure(
                chinese: "下载的文件不是有效的 .tendies 壁纸包，已删除。",
                english: "Downloaded file is not a valid .tendies pack; deleted.")
        }
    }
}
