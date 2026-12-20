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
        guard let parsed = URL(string: url), parsed.scheme == "https" else { return nil }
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
    static func validatedSourceURL(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil else {
            throw CustomizationFailure(
                chinese: "目录源必须是 https 地址且不含账号密码，未保存。",
                english: "Catalog source must be an https URL without credentials; not saved.")
        }
        return url
    }

    static func decodeCatalog(_ data: Data) throws -> [WallpaperCatalogEntry] {
        let entries = try JSONDecoder().decode([WallpaperCatalogEntry].self, from: data)
        guard entries.count <= 500 else {
            throw CustomizationFailure(chinese: "目录条目过多（上限 500），未载入。",
                                       english: "Catalog has too many entries (max 500); not loaded.")
        }
        return entries.filter { $0.packURL != nil && !$0.name.isEmpty }
    }

    static func fetchCatalog() async throws -> [WallpaperCatalogEntry] {
        guard isEnabled else {
            throw CustomizationFailure(chinese: "壁纸目录源未开启，未联网。",
                                       english: "Wallpaper catalog source is off; no network request made.")
        }
        let url = try validatedSourceURL(sourceURLText)
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= 2 * 1024 * 1024 else {
            throw CustomizationFailure(chinese: "目录源返回异常，未载入。",
                                       english: "Catalog source returned an invalid response; not loaded.")
        }
        return try decodeCatalog(data)
    }

    /// Download one pack after an explicit tap, validate it as
    /// a .tendies package, and save it for import through the
    /// existing wallpaper flow. Returns the saved file URL and
    /// the inspection report.
    static func downloadPack(_ entry: WallpaperCatalogEntry) async throws
        -> (url: URL, report: CamloTendiesReport) {
        guard isEnabled, let packURL = entry.packURL else {
            throw CustomizationFailure(chinese: "目录源未开启或地址无效，未下载。",
                                       english: "Catalog source is off or the URL is invalid; nothing downloaded.")
        }
        let (data, response) = try await URLSession.shared.data(from: packURL)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              !data.isEmpty, data.count <= CamloTendiesInspector.sourceByteLimit else {
            throw CustomizationFailure(chinese: "壁纸包下载异常或过大，未保存。",
                                       english: "Pack download failed or is too large; not saved.")
        }
        let folder = FileManager.default.urls(for: .documentDirectory,
                                              in: .userDomainMask)[0]
            .appendingPathComponent("WallpaperCatalogDownloads", isDirectory: true)
        try FileManager.default.createDirectory(at: folder,
                                                withIntermediateDirectories: true)
        let safeName = entry.name
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let fileURL = folder.appendingPathComponent(
            (safeName.isEmpty ? "wallpaper" : safeName) + ".tendies")
        try data.write(to: fileURL, options: .atomic)
        do {
            let report = try CamloTendiesInspector.inspect(url: fileURL)
            guard !report.hasUnsafePaths else {
                try? FileManager.default.removeItem(at: fileURL)
                throw CustomizationFailure(
                    chinese: "壁纸包含不安全路径，已删除且未导入。",
                    english: "Pack contains unsafe paths; deleted and not imported.")
            }
            return (fileURL, report)
        } catch let failure as CustomizationFailure {
            throw failure
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            throw CustomizationFailure(
                chinese: "下载的文件不是有效的 .tendies 壁纸包，已删除。",
                english: "Downloaded file is not a valid .tendies pack; deleted.")
        }
    }
}
