// SPDX-License-Identifier: GPL-3.0-only
import CoreText
import CryptoKit
import Foundation

struct FontFaceInfo: Identifiable, Codable, Equatable, Sendable {
    let postScriptName: String
    let familyName: String
    let styleName: String
    var id: String { postScriptName }
}

struct FontInstallRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let fileName: String
    let faces: [FontFaceInfo]
    let importedAt: Date
    // Keep the old index readable. Neither a v1 flag nor an installed family
    // with a matching name is evidence about the current file.
    let persistentInstalled: Bool
    let lastAttemptMessage: String
    var fingerprint: Data?
    var originalName: String?

    var fileType: String { (fileName as NSString).pathExtension.lowercased() }
    var isCollection: Bool { fileType == "ttc" }
    var title: String { faces.first?.familyName ?? originalName ?? fileName }
    var subtitle: String {
        originalName ?? (fileName.hasPrefix(id.uuidString + "-") ? String(fileName.dropFirst(37)) : fileName)
    }
}

enum FontLibraryIssue: LocalizedError, Equatable {
    case fileType, archive, invalid, size, changed, badIndex, unsafe, collection, duplicate, tooMany
    var errorDescription: String? {
        switch self {
        case .fileType: return LilaCopy.localized("请选择 TTF、OTF 或 TTC 字体。", "Choose a TTF, OTF or TTC font.")
        case .archive: return LilaCopy.localized("请先在「文件」中解压，再选择其中的字体。", "Extract the archive in Files, then select a font inside it.")
        case .invalid: return LilaCopy.localized("字体内容或格式不正确，请重新选取原文件。", "Invalid font or format. Select the original file.")
        case .size: return LilaCopy.localized("请选择非空、大小不超过 64 MB 的字体文件。", "Choose a nonempty font up to 64 MB.")
        case .changed: return LilaCopy.localized("本地副本已变更或缺失，请重新导入。", "The local copy changed or is missing. Import it again.")
        case .badIndex: return LilaCopy.localized("字体记录读取异常，已保留旧记录。请先备份「文件」中的 ImportedFonts 文件夹。", "The font index could not be read and was preserved. Back up ImportedFonts in Files first.")
        case .unsafe: return LilaCopy.localized("请选择普通字体文件，勿使用文件夹或链接。", "Select a regular font file, not a folder or link.")
        case .collection: return LilaCopy.localized("合集仅支持预览。如需安装，请向字体作者获取单个 TTF 或 OTF。", "Collections support preview only. Get an individual TTF or OTF from the font provider to install it.")
        case .duplicate: return LilaCopy.localized("此字体已在本地字库中。", "That file is already in your library.")
        case .tooMany: return LilaCopy.localized("字库已满，请先移除不需要的副本。", "The library is full. Remove unused copies first.")
        }
    }
}

/// Only the local, validated document-font encoder may produce this type.
/// Neither an imported configuration profile nor an arbitrary file can be
/// handed to the loopback responder.
struct DocumentFontProfile: Sendable {
    let data: Data
    fileprivate init(_ data: Data) { self.data = data }
}

enum DocumentFont {
    static let maximum = 64 * 1024 * 1024
    static let extensions: Set<String> = ["ttf", "otf", "ttc"]

    static func url(for record: FontInstallRecord, root: URL) throws -> URL {
        let name = record.fileName
        let id = record.id.uuidString
        guard extensions.contains(record.fileType), name.utf8.count <= 255,
              (name.hasPrefix(id + "-") || name == id + "." + record.fileType),
              !name.contains("/"), !name.contains("\\"), !name.utf8.contains(0) else {
            throw FontLibraryIssue.unsafe
        }
        let value = root.appendingPathComponent(name, isDirectory: false)
        guard value.lastPathComponent == name,
              value.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else {
            throw FontLibraryIssue.unsafe
        }
        return value
    }

    static func read(_ url: URL, limit: Int = maximum) throws -> Data {
        guard url.isFileURL else { throw FontLibraryIssue.unsafe }
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard meta.isRegularFile == true, meta.isSymbolicLink != true else { throw FontLibraryIssue.unsafe }
        let bound = min(maximum, limit)
        guard bound > 0, let count = meta.fileSize, count > 0, count <= bound else { throw FontLibraryIssue.size }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        data.reserveCapacity(count)
        // Do not trust file-provider estimates: handle partial reads, growth and cancellation.
        while true {
            try Task.checkCancellation()
            guard let part = try file.read(upToCount: min(512 * 1024, count - data.count + 1)),
                  !part.isEmpty else { break }
            guard part.count <= count - data.count else { throw FontLibraryIssue.changed }
            data.append(part)
        }
        guard data.count == count else { throw FontLibraryIssue.changed }
        return data
    }

    static func validateHeader(_ data: Data, fileType: String) throws {
        guard extensions.contains(fileType), data.count >= 12, data.count <= maximum else {
            throw FontLibraryIssue.invalid
        }
        let header = Array(data.prefix(4))
        if fileType == "ttc" {
            guard header == Array("ttcf".utf8) else { throw FontLibraryIssue.invalid }
            let count = data.dropFirst(8).prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard (1...256).contains(count), 12 + 4 * count <= data.count else { throw FontLibraryIssue.invalid }
        } else {
            guard header == [0, 1, 0, 0] || header == Array("OTTO".utf8) || header == Array("true".utf8) else {
                throw FontLibraryIssue.invalid
            }
        }
    }

    struct Face {
        let info: FontFaceInfo
        let descriptor: CTFontDescriptor
    }

    static func faces(_ data: Data, fileType: String) throws -> [Face] {
        try validateHeader(data, fileType: fileType)
        try Task.checkCancellation()
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              !descriptors.isEmpty, descriptors.count <= 256 else { throw FontLibraryIssue.invalid }
        var names = Set<String>()
        var result: [Face] = []
        for descriptor in descriptors {
            try Task.checkCancellation()
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
                  !name.isEmpty, name.utf8.count <= 255,
                  name.rangeOfCharacter(from: .controlCharacters) == nil,
                  names.insert(name).inserted else { continue }
            let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String ?? name
            let style = CTFontDescriptorCopyAttribute(descriptor, kCTFontStyleNameAttribute) as? String ?? ""
            let info = FontFaceInfo(postScriptName: name, familyName: String(family.prefix(128)),
                                    styleName: String(style.prefix(128)))
            result.append(Face(info: info, descriptor: descriptor))
        }
        guard !result.isEmpty else { throw FontLibraryIssue.invalid }
        return result
    }

    // One local, removable profile with one font payload, nothing else.
    // Identifiers are stable for repeat exports of a record; the filename,
    // metadata and identifiers of external profiles are never copied.
    static func profile(data: Data, fileType: String, recordID: UUID) throws -> DocumentFontProfile {
        guard fileType != "ttc" else { throw FontLibraryIssue.collection }
        let parsed = try faces(data, fileType: fileType)
        guard let face = parsed.first else { throw FontLibraryIssue.invalid }
        let name = face.info.postScriptName
        let base = "app.lilashift.documentfont." + recordID.uuidString.lowercased()
        let payload: [String: Any] = [
            "PayloadType": "com.apple.font", "PayloadVersion": 1,
            "PayloadIdentifier": base + ".font", "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": name, "Name": name, "Font": data
        ]
        let root: [String: Any] = [
            "PayloadType": "Configuration", "PayloadVersion": 1,
            "PayloadIdentifier": base, "PayloadUUID": recordID.uuidString,
            "PayloadDisplayName": "LilaShift · " + name,
            "PayloadRemovalDisallowed": false, "PayloadContent": [payload]
        ]
        try Task.checkCancellation()
        let profile = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        try Task.checkCancellation()
        return DocumentFontProfile(profile)
    }
}

// Core Text returns immutable CTFont instances. Only a selected preview face
// crosses to the main actor. Never register user-selected files as app fonts.
struct DocumentFontPreview: @unchecked Sendable {
    let font: CTFont
}

actor DocumentFontLibrary {
    static let shared = DocumentFontLibrary()
    static let recordsKey = "FunTools.fontInstallRecords.v1"
    private let folder: URL
    private let defaults: UserDefaults

    init(folder: URL = FunToolsPaths.documents.appendingPathComponent("ImportedFonts", isDirectory: true),
         suite: String? = nil) {
        self.folder = folder
        defaults = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    private func ensureFolder() throws {
        try FunToolsPaths.ensure(folder)
        let kind = try FileManager.default.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType
        guard kind == .typeDirectory else { throw FontLibraryIssue.unsafe }
    }

    func records() throws -> [FontInstallRecord] {
        guard let raw = defaults.object(forKey: Self.recordsKey) else { return [] }
        guard let data = raw as? Data,
              let saved = try? JSONDecoder().decode([FontInstallRecord].self, from: data),
              Set(saved.map(\.id)).count == saved.count else { throw FontLibraryIssue.badIndex }
        return saved.sorted { $0.importedAt > $1.importedAt }
    }

    func add(_ url: URL) throws -> [FontInstallRecord] {
        guard url.isFileURL else { throw FontLibraryIssue.unsafe }
        let ext = url.pathExtension.lowercased()
        guard DocumentFont.extensions.contains(ext) else {
            throw ["zip", "rar", "7z"].contains(ext) ? FontLibraryIssue.archive : FontLibraryIssue.fileType
        }
        var items = try records()
        guard items.count < 256 else { throw FontLibraryIssue.tooMany }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try DocumentFont.read(url)
        let digest = Data(BackupEngine.sha256Digest(of: data))
        try ensureFolder()
        // A missing copy should be repairable by reimporting the same file.
        for prior in items where prior.fingerprint == digest {
            guard let old = try? DocumentFont.url(for: prior, root: folder),
                  let bytes = try? DocumentFont.read(old) else { continue }
            if bytes == data { throw FontLibraryIssue.duplicate }
        }
        let faces = try DocumentFont.faces(data, fileType: ext)
        let id = UUID()
        let record = FontInstallRecord(id: id, fileName: id.uuidString + "." + ext,
            faces: faces.map(\.info), importedAt: Date(), persistentInstalled: false,
            lastAttemptMessage: "", fingerprint: digest, originalName: String(url.lastPathComponent.prefix(180)))
        let target = try DocumentFont.url(for: record, root: folder)
        items.insert(record, at: 0)
        let encoded = try JSONEncoder().encode(items)
        try Task.checkCancellation()
        try data.write(to: target, options: [.atomic, .completeFileProtection])
        defaults.set(encoded, forKey: Self.recordsKey)
        return items
    }

    private func checkedData(_ item: FontInstallRecord) throws -> Data {
        guard try records().contains(item) else { throw FontLibraryIssue.changed }
        try ensureFolder()
        let source = try DocumentFont.url(for: item, root: folder)
        guard FileManager.default.fileExists(atPath: source.path) else { throw FontLibraryIssue.changed }
        let data = try DocumentFont.read(source)
        if let fingerprint = item.fingerprint {
            guard Data(BackupEngine.sha256Digest(of: data)) == fingerprint else { throw FontLibraryIssue.changed }
        } else {
            let actual = try DocumentFont.faces(data, fileType: item.fileType)
            guard actual.map(\.info.postScriptName) == item.faces.map(\.postScriptName) else {
                throw FontLibraryIssue.changed
            }
        }
        return data
    }

    func preview(_ item: FontInstallRecord, faceID: String) throws -> DocumentFontPreview {
        let data = try checkedData(item)
        let faces = try DocumentFont.faces(data, fileType: item.fileType)
        guard let face = faces.first(where: { $0.info.id == faceID }) else { throw FontLibraryIssue.changed }
        let font = CTFontCreateWithFontDescriptor(face.descriptor, 28, nil)
        guard (CTFontCopyPostScriptName(font) as String) == faceID else { throw FontLibraryIssue.invalid }
        return DocumentFontPreview(font: font)
    }

    func profile(_ item: FontInstallRecord) throws -> DocumentFontProfile {
        guard !item.isCollection else { throw FontLibraryIssue.collection }
        return try DocumentFont.profile(data: checkedData(item), fileType: item.fileType, recordID: item.id)
    }

    func remove(_ item: FontInstallRecord) throws -> [FontInstallRecord] {
        var items = try records()
        guard let index = items.firstIndex(of: item) else { throw FontLibraryIssue.changed }
        items.remove(at: index)
        let encoded = try JSONEncoder().encode(items)
        try ensureFolder()
        // Drop an invalid legacy index entry without touching its path.
        if let file = try? DocumentFont.url(for: item, root: folder),
           FileManager.default.fileExists(atPath: file.path) {
            let kind = try FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
            guard kind == .typeRegular else { throw FontLibraryIssue.unsafe }
            try FileManager.default.removeItem(at: file)
        }
        defaults.set(encoded, forKey: Self.recordsKey)
        return items
    }
}
