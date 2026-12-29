// SPDX-License-Identifier: GPL-3.0-only
// Home Screen layout backup (5.8.0). Multi-slot snapshots of
// SpringBoard's IconState.plist (+ DesiredIconState.plist when
// present) under Library/SpringBoard/.facet-layouts/<uuid>/,
// each with a manifest.json (name, time, iOS version, icon
// count, per-file SHA-256). Same paths and token channel as
// IconThemeStore; ZIP export/import via ZIPFoundation with
// strict validation. Restoring writes both plist files,
// verifies by read-back, and first snapshots the current
// layout into an automatic slot. Widgets, empty slots and
// the large-icon (label-hiding) mode are not part of these
// files and do not come back with a restore; icons for apps
// that no longer exist are re-placed by the system; custom
// icon (WebClip) files are never deleted by a layout restore.
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

private func hlText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

// MARK: - Manifest & slot

struct HomeLayoutManifest: Codable, Equatable, Sendable {
    var formatVersion: Int = 1
    var id: UUID
    var name: String
    var createdAt: Date
    var iosVersion: String
    var iconCount: Int
    /// File name ("IconState.plist" / "DesiredIconState.plist") → SHA-256 hex.
    var sha256: [String: String]
    var automatic: Bool = false
    /// Line I1 / 2-29: page and Dock counts parsed from the
    /// IconState at capture time, so the snapshot list shows
    /// what a switch will actually restore. Optional: slots
    /// written before this field existed simply omit the counts.
    var pageCount: Int? = nil
    var dockCount: Int? = nil
}

struct HomeLayoutSlot: Identifiable, Equatable, Sendable {
    var manifest: HomeLayoutManifest
    var hasDesired: Bool
    var id: UUID { manifest.id }
}

struct HomeLayoutRestoreResult: Sendable {
    var restoredName: String
    var automaticSlotName: String
    /// True when the slot had no DesiredIconState.plist and the
    /// IconState contents were mirrored into it so a stale
    /// desired layout cannot override the restore.
    var mirroredDesired: Bool
}

// MARK: - Store

enum HomeLayoutStore {
    private static let libraryRoot = "/private/var/mobile/Library"
    private static let slotsRoot = "/private/var/mobile/Library/SpringBoard/.facet-layouts"
    private static let iconStatePath = "/private/var/mobile/Library/SpringBoard/IconState.plist"
    private static let desiredIconStatePath = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"

    private static let iconStateName = "IconState.plist"
    private static let desiredName = "DesiredIconState.plist"
    private static let manifestName = "manifest.json"
    private static let allowedEntries: Set<String> = [iconStateName, desiredName, manifestName]

    /// IconState.plist is normally well under 1 MB; anything
    /// larger is not a layout file we are willing to write back.
    static let maxPlistBytes = 8 * 1024 * 1024
    static let maxManifestBytes = 64 * 1024
    static let maxNameLength = 60

    private static func fail(_ chinese: String, _ english: String) -> FunToolsError {
        .zh(chinese, english)
    }

    private static func grantAccess() throws {
        Hotd0g.consumeSavedTokens()
        try Hotd0g.grant(libraryRoot)
    }

    private static var currentIOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: Validation

    /// A layout dict must carry `iconLists` as an array of pages
    /// (each page an array of bundle-id strings / folder or
    /// widget dictionaries); `buttonBar`, when present, must be
    /// an array of the same item shapes.
    @discardableResult
    static func validateLayout(_ data: Data, fileName: String) throws -> [String: Any] {
        guard !data.isEmpty, data.count <= maxPlistBytes else {
            throw fail("\(fileName) 大小异常（\(data.count) 字节，上限 \(maxPlistBytes)），未处理。",
                       "\(fileName) has an abnormal size (\(data.count) bytes, limit \(maxPlistBytes)); not processed.")
        }
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw fail("\(fileName) 不是可解析的 plist：\(error.localizedDescription)",
                       "\(fileName) is not a parseable plist: \(error.localizedDescription)")
        }
        guard let dict = object as? [String: Any] else {
            throw fail("\(fileName) 顶层不是字典，不是桌面布局文件。",
                       "\(fileName) top level is not a dictionary; not a Home Screen layout file.")
        }
        guard let iconLists = dict["iconLists"] as? [Any] else {
            throw fail("\(fileName) 缺少 iconLists 数组，不是桌面布局文件。",
                       "\(fileName) has no iconLists array; not a Home Screen layout file.")
        }
        for page in iconLists {
            guard let items = page as? [Any] else {
                throw fail("\(fileName) 的 iconLists 中有非数组的页面，已拒绝。",
                           "\(fileName) iconLists contains a non-array page; rejected.")
            }
            for item in items where !(item is String) && !(item is [String: Any]) {
                throw fail("\(fileName) 的 iconLists 中有未知类型的条目，已拒绝。",
                           "\(fileName) iconLists contains an item of unknown type; rejected.")
            }
        }
        if let buttonBar = dict["buttonBar"] {
            guard let items = buttonBar as? [Any] else {
                throw fail("\(fileName) 的 buttonBar 不是数组，已拒绝。",
                           "\(fileName) buttonBar is not an array; rejected.")
            }
            for item in items where !(item is String) && !(item is [String: Any]) {
                throw fail("\(fileName) 的 buttonBar 中有未知类型的条目，已拒绝。",
                           "\(fileName) buttonBar contains an item of unknown type; rejected.")
            }
        }
        return dict
    }

    /// Counts icon identifier strings under buttonBar + iconLists,
    /// descending into folder dictionaries.
    /// Line I1 / 2-29: page / Dock counts from an IconState
    /// dictionary ("iconLists" pages, "buttonBar" Dock).
    /// Non-throwing: unknown shapes yield nil counts.
    static func layoutCounts(iconData: Data) -> (pages: Int?, dock: Int?) {
        guard let object = try? PropertyListSerialization.propertyList(
                from: iconData, options: [], format: nil),
              let dict = object as? [String: Any] else { return (nil, nil) }
        return ((dict["iconLists"] as? [Any])?.count,
                (dict["buttonBar"] as? [Any])?.count)
    }

    /// Line I1 / 2-29: true when the slot's stored IconState is
    /// byte-identical to the live one — i.e. this snapshot is
    /// the layout currently in use, so switching to it is a
    /// no-op and the list marks it instead of offering it.
    static func isCurrentLayout(_ slot: HomeLayoutSlot) -> Bool {
        guard let stored = slot.manifest.sha256[iconStateName],
              let live = try? Hotd0g.readOptional(iconStatePath),
              let liveData = live else { return false }
        return BackupEngine.sha256Hex(of: liveData) == stored
    }

    static func iconCount(in dict: [String: Any]) -> Int {
        func count(_ value: Any?) -> Int {
            if value is String { return 1 }
            if let array = value as? [Any] {
                return array.reduce(0) { $0 + count($1) }
            }
            if let nested = value as? [String: Any], let sub = nested["iconLists"] {
                return count(sub)
            }
            return 0
        }
        return count(dict["buttonBar"]) + count(dict["iconLists"])
    }

    private static func cleanName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw fail("备份名称不能为空。", "Backup name must not be empty.")
        }
        guard name.count <= maxNameLength, !name.contains("/"), !name.contains("\0") else {
            throw fail("备份名称过长或含非法字符（上限 \(maxNameLength) 字）。",
                       "Backup name is too long or contains illegal characters (limit \(maxNameLength)).")
        }
        return name
    }

    private static func slotDir(_ id: UUID) -> String {
        slotsRoot + "/" + id.uuidString
    }

    private static func encodeManifest(_ manifest: HomeLayoutManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(manifest)
    }

    private static func decodeManifest(_ data: Data) throws -> HomeLayoutManifest {
        guard data.count <= maxManifestBytes else {
            throw fail("manifest.json 过大，已拒绝。", "manifest.json is too large; rejected.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(HomeLayoutManifest.self, from: data)
    }

    // MARK: List

    /// All readable slots, newest first. Directories whose
    /// manifest cannot be read are skipped, never guessed.
    static func listSlots() throws -> [HomeLayoutSlot] {
        try grantAccess()
        var slots: [HomeLayoutSlot] = []
        for entry in Hotd0g.listDirectory(slotsRoot) {
            guard let id = UUID(uuidString: entry) else { continue }
            let dir = slotDir(id)
            guard let manifestData = (try? Hotd0g.readOptional(dir + "/" + manifestName)) ?? nil,
                  let manifest = try? decodeManifest(manifestData),
                  manifest.id == id,
                  Hotd0g.fileExists(dir + "/" + iconStateName) else { continue }
            slots.append(HomeLayoutSlot(
                manifest: manifest,
                hasDesired: Hotd0g.fileExists(dir + "/" + desiredName)))
        }
        return slots.sorted { $0.manifest.createdAt > $1.manifest.createdAt }
    }

    // MARK: Create

    static func createBackup(name rawName: String, automatic: Bool = false) throws -> HomeLayoutSlot {
        let name = try cleanName(rawName)
        try grantAccess()
        guard let iconData = try Hotd0g.readOptional(iconStatePath) else {
            throw fail("读不到当前 IconState.plist（通道不可用或文件不存在），未备份。",
                       "Could not read the current IconState.plist (channel unavailable or file missing); nothing backed up.")
        }
        let dict = try validateLayout(iconData, fileName: iconStateName)
        let desiredData = try Hotd0g.readOptional(desiredIconStatePath)
        if let desiredData {
            try validateLayout(desiredData, fileName: desiredName)
        }
        return try writeSlot(name: name, automatic: automatic,
                             iconData: iconData, desiredData: desiredData,
                             iconCount: iconCount(in: dict),
                             iosVersion: currentIOSVersion, createdAt: Date())
    }

    private static func writeSlot(name: String, automatic: Bool,
                                  iconData: Data, desiredData: Data?,
                                  iconCount: Int, iosVersion: String,
                                  createdAt: Date) throws -> HomeLayoutSlot {
        let id = UUID()
        let dir = slotDir(id)
        var hashes = [iconStateName: BackupEngine.sha256Hex(of: iconData)]
        if let desiredData {
            hashes[desiredName] = BackupEngine.sha256Hex(of: desiredData)
        }
        let counts = layoutCounts(iconData: iconData)
        let manifest = HomeLayoutManifest(
            id: id, name: name, createdAt: createdAt,
            iosVersion: iosVersion, iconCount: iconCount,
            sha256: hashes, automatic: automatic,
            pageCount: counts.pages, dockCount: counts.dock)
        do {
            try Hotd0g.ensureDirectory(dir)
            try Hotd0g.writeCreating(dir + "/" + iconStateName, iconData)
            if let desiredData {
                try Hotd0g.writeCreating(dir + "/" + desiredName, desiredData)
            }
            // Manifest last: a slot without it is invisible to
            // listSlots, so a half-written slot never shows up.
            try Hotd0g.writeCreating(dir + "/" + manifestName, try encodeManifest(manifest))
            // Read-back verification of what landed.
            guard let back = try Hotd0g.readOptional(dir + "/" + iconStateName),
                  BackupEngine.sha256Hex(of: back) == hashes[iconStateName] else {
                throw fail("备份写入后回读校验失败，已清理该槽位。",
                           "Backup read-back verification failed; the slot was cleaned up.")
            }
            if let desiredData {
                guard let back = try Hotd0g.readOptional(dir + "/" + desiredName),
                      BackupEngine.sha256Hex(of: back) == BackupEngine.sha256Hex(of: desiredData) else {
                    throw fail("备份写入后回读校验失败，已清理该槽位。",
                               "Backup read-back verification failed; the slot was cleaned up.")
                }
            }
        } catch {
            Hotd0g.removeDirectoryRecursive(dir)
            throw error
        }
        return HomeLayoutSlot(manifest: manifest, hasDesired: desiredData != nil)
    }

    // MARK: Rename / delete

    static func rename(_ slot: HomeLayoutSlot, to rawName: String) throws -> HomeLayoutSlot {
        let name = try cleanName(rawName)
        try grantAccess()
        let dir = slotDir(slot.id)
        guard let data = try Hotd0g.readOptional(dir + "/" + manifestName) else {
            throw fail("该槽位已不存在，无法重命名。", "That slot no longer exists; cannot rename.")
        }
        var manifest = try decodeManifest(data)
        guard manifest.id == slot.id else {
            throw fail("该槽位清单与目录不一致，已拒绝重命名。",
                       "That slot's manifest does not match its folder; rename refused.")
        }
        manifest.name = name
        try Hotd0g.writeCreating(dir + "/" + manifestName, try encodeManifest(manifest))
        return HomeLayoutSlot(manifest: manifest, hasDesired: slot.hasDesired)
    }

    static func delete(_ slot: HomeLayoutSlot) throws {
        try grantAccess()
        let dir = slotDir(slot.id)
        Hotd0g.removeDirectoryRecursive(dir)
        guard !Hotd0g.fileExists(dir) else {
            throw fail("删除槽位失败，目录仍在。", "Deleting the slot failed; its folder is still there.")
        }
    }

    // MARK: Restore

    private static func readSlotFiles(_ slot: HomeLayoutSlot) throws -> (icon: Data, desired: Data?) {
        let dir = slotDir(slot.id)
        guard let manifestData = try Hotd0g.readOptional(dir + "/" + manifestName) else {
            throw fail("该槽位已不存在。", "That slot no longer exists.")
        }
        let manifest = try decodeManifest(manifestData)
        guard manifest.id == slot.id else {
            throw fail("该槽位清单与目录不一致，已拒绝恢复。",
                       "That slot's manifest does not match its folder; restore refused.")
        }
        guard let iconData = try Hotd0g.readOptional(dir + "/" + iconStateName) else {
            throw fail("槽位缺少 IconState.plist，已拒绝恢复。",
                       "The slot is missing IconState.plist; restore refused.")
        }
        try validateLayout(iconData, fileName: iconStateName)
        if let expected = manifest.sha256[iconStateName],
           BackupEngine.sha256Hex(of: iconData) != expected {
            throw fail("槽位 IconState.plist 的 SHA-256 与清单不一致，已拒绝恢复。",
                       "The slot's IconState.plist SHA-256 does not match its manifest; restore refused.")
        }
        var desiredData: Data?
        if let data = try Hotd0g.readOptional(dir + "/" + desiredName) {
            try validateLayout(data, fileName: desiredName)
            if let expected = manifest.sha256[desiredName],
               BackupEngine.sha256Hex(of: data) != expected {
                throw fail("槽位 DesiredIconState.plist 的 SHA-256 与清单不一致，已拒绝恢复。",
                           "The slot's DesiredIconState.plist SHA-256 does not match its manifest; restore refused.")
            }
            desiredData = data
        }
        return (iconData, desiredData)
    }

    /// Snapshots the current layout into an automatic slot, then
    /// writes IconState + DesiredIconState together (mirroring
    /// IconState into Desired when the slot has none, so a stale
    /// desired layout cannot override the restore), verifies by
    /// read-back, and rolls back to the automatic slot on failure.
    static func restore(_ slot: HomeLayoutSlot) throws -> HomeLayoutRestoreResult {
        try grantAccess()
        let files = try readSlotFiles(slot)
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        let automatic = try createBackup(
            name: hlText("恢复前自动备份 \(stamp)", "Auto backup before restore \(stamp)"),
            automatic: true)
        let desiredToWrite = files.desired ?? files.icon
        do {
            try Hotd0g.writeCreating(iconStatePath, files.icon)
            try Hotd0g.writeCreating(desiredIconStatePath, desiredToWrite)
            guard let backIcon = try Hotd0g.readOptional(iconStatePath),
                  BackupEngine.sha256Hex(of: backIcon) == BackupEngine.sha256Hex(of: files.icon),
                  let backDesired = try Hotd0g.readOptional(desiredIconStatePath),
                  BackupEngine.sha256Hex(of: backDesired) == BackupEngine.sha256Hex(of: desiredToWrite) else {
                throw fail("恢复写入后回读校验失败。",
                           "Restore read-back verification failed.")
            }
        } catch {
            // Best-effort rollback to the automatic snapshot.
            if let original = try? readSlotFiles(automatic) {
                try? Hotd0g.writeCreating(iconStatePath, original.icon)
                try? Hotd0g.writeCreating(desiredIconStatePath, original.desired ?? original.icon)
            }
            throw fail("恢复失败，已尝试回滚到恢复前自动备份「\(automatic.manifest.name)」。原因：\(error.localizedDescription)",
                       "Restore failed; rolled back toward the pre-restore auto backup \"\(automatic.manifest.name)\". Reason: \(error.localizedDescription)")
        }
        return HomeLayoutRestoreResult(
            restoredName: slot.manifest.name,
            automaticSlotName: automatic.manifest.name,
            mirroredDesired: files.desired == nil)
    }

    // MARK: Export / import ZIP

    private static func addData(_ archive: Archive, name: String, data: Data) throws {
        try archive.addEntry(with: name, type: .file,
                             uncompressedSize: Int64(data.count),
                             compressionMethod: .deflate) { position, size in
            let start = Int(position)
            let end = min(start + size, data.count)
            guard start < end else { return Data() }
            return data.subdata(in: start..<end)
        }
    }

    static func exportZip(_ slot: HomeLayoutSlot) throws -> URL {
        try grantAccess()
        let files = try readSlotFiles(slot)
        let dir = slotDir(slot.id)
        guard let manifestData = try Hotd0g.readOptional(dir + "/" + manifestName) else {
            throw fail("该槽位已不存在。", "That slot no longer exists.")
        }
        let folder = FunToolsPaths.documents
            .appendingPathComponent("HomeLayoutBackups", isDirectory: true)
        try FunToolsPaths.ensure(folder)
        let safeName = slot.manifest.name
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent("\(safeName)-\(stamp).zip")
        do {
            let archive = try Archive(url: url, accessMode: .create)
            try addData(archive, name: manifestName, data: manifestData)
            try addData(archive, name: iconStateName, data: files.icon)
            if let desired = files.desired {
                try addData(archive, name: desiredName, data: desired)
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        // Verify the archive we just wrote before offering it.
        let check = try Archive(url: url, accessMode: .read)
        guard check[iconStateName] != nil, check[manifestName] != nil else {
            try? FileManager.default.removeItem(at: url)
            throw fail("导出包校验失败，已删除。", "Export archive verification failed; deleted.")
        }
        return url
    }

    /// Strict import: only the three known entries, no
    /// duplicates, per-entry size limits, CRC + size checked on
    /// extraction, plist structure validated, and SHA-256
    /// checked against the manifest when one is present.
    static func importZip(_ pickedURL: URL) throws -> HomeLayoutSlot {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer { if scoped { pickedURL.stopAccessingSecurityScopedResource() } }
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("home-layout-\(UUID().uuidString).zip")
        do {
            try FileManager.default.copyItem(at: pickedURL, to: local)
        } catch {
            throw FunToolsError.message(PickedFileFeedback.describe(error))
        }
        defer { try? FileManager.default.removeItem(at: local) }

        let archive: Archive
        do {
            archive = try Archive(url: local, accessMode: .read)
        } catch {
            throw fail("导入包不是可读的 ZIP 文件（\(PickedFileFeedback.describe(error))），已拒绝。",
                       "The import file is not a readable ZIP (\(PickedFileFeedback.describe(error))); rejected.")
        }
        var seen = Set<String>()
        var payloads: [String: Data] = [:]
        for entry in archive {
            guard allowedEntries.contains(entry.path), entry.type == .file else {
                throw fail("导入包包含不允许的条目：\(entry.path)，已拒绝。",
                           "Import archive contains a disallowed entry: \(entry.path); rejected.")
            }
            guard seen.insert(entry.path).inserted else {
                throw fail("导入包包含重复条目：\(entry.path)，已拒绝。",
                           "Import archive contains a duplicate entry: \(entry.path); rejected.")
            }
            let limit = entry.path == manifestName ? maxManifestBytes : maxPlistBytes
            guard entry.uncompressedSize <= UInt64(limit) else {
                throw fail("导入包条目 \(entry.path) 过大，已拒绝。",
                           "Import archive entry \(entry.path) is too large; rejected.")
            }
            var data = Data()
            let crc = try archive.extract(entry, bufferSize: 64 * 1024) { chunk in
                data.append(chunk)
                guard data.count <= limit else {
                    throw fail("导入包条目 \(entry.path) 过大，已拒绝。",
                               "Import archive entry \(entry.path) is too large; rejected.")
                }
            }
            guard crc == entry.checksum, UInt64(data.count) == entry.uncompressedSize else {
                throw fail("导入包条目 \(entry.path) 校验失败，已拒绝。",
                           "Import archive entry \(entry.path) failed its checksum; rejected.")
            }
            payloads[entry.path] = data
        }
        guard let iconData = payloads[iconStateName] else {
            throw fail("导入包缺少 IconState.plist，已拒绝。",
                       "Import archive is missing IconState.plist; rejected.")
        }
        let dict = try validateLayout(iconData, fileName: iconStateName)
        let desiredData = payloads[desiredName]
        if let desiredData {
            try validateLayout(desiredData, fileName: desiredName)
        }
        var name = pickedURL.deletingPathExtension().lastPathComponent
        var iosVersion = hlText("未知", "unknown")
        var createdAt = Date()
        if let manifestData = payloads[manifestName] {
            let manifest: HomeLayoutManifest
            do {
                manifest = try decodeManifest(manifestData)
            } catch {
                throw fail("导入包 manifest.json 损坏，已拒绝。原因：\(error.localizedDescription)",
                           "Import archive manifest.json is corrupt; rejected. Reason: \(error.localizedDescription)")
            }
            for (fileName, data) in [(iconStateName, iconData), (desiredName, desiredData)] {
                guard let data else { continue }
                if let expected = manifest.sha256[fileName],
                   BackupEngine.sha256Hex(of: data) != expected {
                    throw fail("导入包 \(fileName) 的 SHA-256 与清单不一致，已拒绝。",
                               "Import archive \(fileName) SHA-256 does not match its manifest; rejected.")
                }
            }
            name = manifest.name
            iosVersion = manifest.iosVersion
            createdAt = manifest.createdAt
        }
        try grantAccess()
        return try writeSlot(name: try cleanName(name), automatic: false,
                             iconData: iconData, desiredData: desiredData,
                             iconCount: iconCount(in: dict),
                             iosVersion: iosVersion, createdAt: createdAt)
    }
}

// MARK: - View

@MainActor
/// Line I1 / 2-29: one refresh pass result — the slot list
/// plus which of them is the layout currently in use.
private struct LayoutSlotListing: Sendable {
    let slots: [HomeLayoutSlot]
    let currentIDs: Set<UUID>
}

private final class HomeLayoutRunner: ObservableObject {
    @Published var busy = false
    @Published var status: String?
    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                          done: @escaping @MainActor (T) -> Void) {
        guard !busy else {
            status = LilaCopy.localized("上一项还在处理中，请等它完成后再试，本次操作未执行。",
                                        "The previous item is still processing; wait for it to finish. This action was not run.")
            return
        }
        busy = true
        Task {
            let result: Result<T, Error> = await Task.detached(priority: .userInitiated) {
                do { return .success(try work()) } catch { return .failure(error) }
            }.value
            busy = false
            switch result {
            case .success(let value): done(value)
            case .failure(let error): status = PickedFileFeedback.describe(error)
            }
        }
    }
}

struct FunHomeLayoutView: View {
    @StateObject private var runner = HomeLayoutRunner()
    @State private var slots: [HomeLayoutSlot] = []
    @State private var newName = ""
    @State private var pickingZip = false
    @State private var pendingRestore: HomeLayoutSlot?
    @State private var pendingDelete: HomeLayoutSlot?
    @State private var renaming: HomeLayoutSlot?
    @State private var renameDraft = ""
    @State private var exportURL: URL?
    @State private var offerRespring = false
    /// Line I1 / 2-29: slots whose IconState is byte-identical
    /// to the live layout (the one-tap switch list marks them
    /// "In use" and does not offer a no-op switch).
    @State private var currentSlotIDs: Set<UUID> = []

    var body: some View {
        List {
            Section {
                Text(hlText("把当前桌面布局（IconState.plist，有 DesiredIconState.plist 一并存）备份为多个槽位，可恢复、重命名、删除、导出 zip 分享或导入 zip。需要 令牌通道。恢复前自动把当前布局存为自动槽位，两份文件同写并回读校验，之后刷新 SpringBoard 生效。",
                            "Backs up the current Home Screen layout (IconState.plist, plus DesiredIconState.plist when present) into multiple slots you can restore, rename, delete, export as zip, or import from zip. Needs the token channel. Restore first snapshots the current layout into an automatic slot, writes both files together, verifies by read-back, then needs a SpringBoard refresh."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(hlText("注意：小组件、空位与大图标（隐藏标签）模式不随布局备份恢复；备份里已卸载/不存在的 App 图标会被系统重新摆放；恢复布局不会删除自定义图标文件。",
                            "Note: widgets, empty slots and large-icon (hidden-label) mode do not come back with a layout restore; icons for apps that no longer exist are re-placed by the system; restoring a layout never deletes custom icon files."))
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }

            Section(hlText("新建备份", "New backup")) {
                TextField(hlText("备份名称（如：日常布局）", "Backup name (e.g. Everyday)"),
                          text: $newName)
                Button {
                    let name = newName
                    runner.run({ try HomeLayoutStore.createBackup(name: name) }) { slot in
                        newName = ""
                        runner.status = hlText("已备份「\(slot.manifest.name)」：\(slot.manifest.iconCount) 个图标，iOS \(slot.manifest.iosVersion)，回读校验通过。",
                                               "Backed up \"\(slot.manifest.name)\": \(slot.manifest.iconCount) icons, iOS \(slot.manifest.iosVersion), read-back verified.")
                        refresh()
                    }
                } label: {
                    Label(hlText("备份当前桌面布局", "Back up current layout"),
                          systemImage: "square.grid.3x3")
                }
                .disabled(runner.busy || newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { pickingZip = true } label: {
                    Label(hlText("导入布局 zip", "Import layout zip"),
                          systemImage: "arrow.down.doc")
                }
                .disabled(runner.busy)
                Button { refresh() } label: {
                    Label(hlText("刷新槽位列表", "Refresh slots"), systemImage: "arrow.clockwise")
                }
                .disabled(runner.busy)
                if runner.busy { ProgressView() }
            }

            if let exportURL {
                Section {
                    ShareLink(item: exportURL) {
                        Label(hlText("分享导出的布局 zip", "Share exported layout zip"),
                              systemImage: "square.and.arrow.up")
                    }
                }
            }

            if offerRespring {
                Section {
                    Button {
                        offerRespring = false
                        FacetModuleModel.shared.respring()
                    } label: {
                        Label(L("Refresh SpringBoard"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }

            Section(hlText("布局槽位（\(slots.count)）", "Layout slots (\(slots.count))")) {
                if slots.isEmpty && !runner.busy {
                    Text(hlText("暂无槽位。先备份当前布局，或导入一个布局 zip。",
                                "No slots yet. Back up the current layout, or import a layout zip."))
                        .foregroundStyle(.secondary)
                }
                ForEach(slots) { slot in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(slot.manifest.name).font(.headline)
                            if slot.manifest.automatic {
                                Text(hlText("自动", "Auto"))
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.2), in: Capsule())
                            }
                            if currentSlotIDs.contains(slot.id) {
                                Text(hlText("使用中", "In use"))
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.green.opacity(0.25), in: Capsule())
                            }
                        }
                        Text(hlText("\(slot.manifest.createdAt.formatted(date: .abbreviated, time: .shortened)) · iOS \(slot.manifest.iosVersion) · \(slot.manifest.iconCount) 个图标\(slot.manifest.pageCount.map { " · \($0) 页" } ?? "")\(slot.manifest.dockCount.map { " · Dock \($0)" } ?? "")\(slot.hasDesired ? "" : " · 无 Desired 文件")",
                                    "\(slot.manifest.createdAt.formatted(date: .abbreviated, time: .shortened)) · iOS \(slot.manifest.iosVersion) · \(slot.manifest.iconCount) icons\(slot.manifest.pageCount.map { " · \($0) pages" } ?? "")\(slot.manifest.dockCount.map { " · Dock \($0)" } ?? "")\(slot.hasDesired ? "" : " · no Desired file")"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            Button(hlText("切换到此布局", "Switch to this layout")) { pendingRestore = slot }
                                .disabled(currentSlotIDs.contains(slot.id))
                            Button(hlText("导出", "Export")) {
                                runner.run({ try HomeLayoutStore.exportZip(slot) }) { url in
                                    exportURL = url
                                    runner.status = hlText("已导出「\(slot.manifest.name)」并校验，可用上方分享按钮发送。",
                                                           "Exported \"\(slot.manifest.name)\" and verified; use the share button above.")
                                }
                            }
                            Button(hlText("重命名", "Rename")) {
                                renaming = slot
                                renameDraft = slot.manifest.name
                            }
                            Button(hlText("删除", "Delete"), role: .destructive) {
                                pendingDelete = slot
                            }
                        }
                        .font(.subheadline)
                        .disabled(runner.busy)
                    }
                    .padding(.vertical, 2)
                }
            }

            if let status = runner.status, !status.isEmpty {
                Section { Text(status).font(.subheadline) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hlText("桌面布局备份", "Home Layout Backup"))
        .navigationBarTitleDisplayMode(.inline)
        .task { refresh() }
        .fileImporter(isPresented: $pickingZip, allowedContentTypes: [.zip]) { result in
            let url: URL
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择布局备份包", englishAction: "Picking a layout backup") {
                    runner.status = message
                }
                return
            case .success(let picked):
                if let message = PickedFileFeedback.validate(
                    picked, chineseAction: "导入桌面布局", englishAction: "Home layout import",
                    allowedExtensions: ["zip"]) {
                    runner.status = message
                    return
                }
                url = picked
            }
            runner.run({ try HomeLayoutStore.importZip(url) }) { slot in
                runner.status = hlText("已导入槽位「\(slot.manifest.name)」：\(slot.manifest.iconCount) 个图标，校验通过。恢复前请确认来源可信。",
                                       "Imported slot \"\(slot.manifest.name)\": \(slot.manifest.iconCount) icons, verified. Make sure the source is trusted before restoring.")
                refresh()
            }
        }
        .confirmationDialog(hlText("恢复这个布局？", "Restore this layout?"),
                            isPresented: Binding(get: { pendingRestore != nil },
                                                 set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            if let slot = pendingRestore {
                Button(hlText("确认恢复（先自动备份当前）", "Restore (auto-backup current first)"),
                       role: .destructive) {
                    pendingRestore = nil
                    runner.run({ try HomeLayoutStore.restore(slot) }) { result in
                        offerRespring = true
                        runner.status = hlText("已恢复「\(result.restoredName)」，两份布局文件已写入并回读校验；当前布局已存为「\(result.automaticSlotName)」。\(result.mirroredDesired ? "该槽位无 Desired 文件，已用 IconState 内容同步写入 Desired，避免旧布局覆盖。" : "")点上方「刷新 SpringBoard」生效。小组件/空位/大图标模式不随恢复，缺失 App 会被系统重新摆放。",
                                               "Restored \"\(result.restoredName)\"; both layout files written and read-back verified. The previous layout is saved as \"\(result.automaticSlotName)\".\(result.mirroredDesired ? " The slot had no Desired file, so IconState was mirrored into it to stop a stale layout overriding the restore." : "") Tap Refresh SpringBoard above to apply. Widgets/empty slots/large-icon mode do not come back; missing apps are re-placed by the system.")
                        refresh()
                    }
                }
            }
            Button(hlText("取消", "Cancel"), role: .cancel) { pendingRestore = nil }
        } message: {
            Text(hlText("将覆盖当前桌面布局。恢复前自动备份当前布局为自动槽位，失败自动回滚。自定义图标文件不会被删除。",
                        "The current layout will be overwritten. It is auto-backed-up first, with rollback on failure. Custom icon files are not deleted."))
        }
        .confirmationDialog(hlText("删除这个槽位？", "Delete this slot?"),
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            if let slot = pendingDelete {
                Button(hlText("确认删除", "Delete"), role: .destructive) {
                    pendingDelete = nil
                    runner.run({ try HomeLayoutStore.delete(slot); return slot.manifest.name }) { (name: String) in
                        runner.status = hlText("已删除槽位「\(name)」。",
                                               "Deleted slot \"\(name)\".")
                        refresh()
                    }
                }
            }
            Button(hlText("取消", "Cancel"), role: .cancel) { pendingDelete = nil }
        } message: {
            Text(hlText("只删除该备份槽位，不影响当前桌面布局。删除不可恢复。",
                        "Only this backup slot is deleted; the current layout is untouched. Deletion is permanent."))
        }
        .alert(hlText("重命名槽位", "Rename slot"), isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField(hlText("新名称", "New name"), text: $renameDraft)
            Button(hlText("保存", "Save")) {
                guard let slot = renaming else { return }
                let draft = renameDraft
                renaming = nil
                runner.run({ try HomeLayoutStore.rename(slot, to: draft) }) { updated in
                    runner.status = hlText("已重命名为「\(updated.manifest.name)」。",
                                           "Renamed to \"\(updated.manifest.name)\".")
                    refresh()
                }
            }
            Button(hlText("取消", "Cancel"), role: .cancel) { renaming = nil }
        }
    }

    private func refresh() {
        runner.run({ () throws -> LayoutSlotListing in
            let listed = try HomeLayoutStore.listSlots()
            let current = Set(listed.filter { HomeLayoutStore.isCurrentLayout($0) }.map(\.id))
            return LayoutSlotListing(slots: listed, currentIDs: current)
        }) { result in
            slots = result.slots
            currentSlotIDs = result.currentIDs
        }
    }
}
