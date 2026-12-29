// SPDX-License-Identifier: GPL-3.0-only
// Plugin injection for other apps (2026-12-21): import
// dylib / deb / framework / bundle / appex plugins into a
// local library, check their Mach-O dependencies (ElleKit /
// CydiaSubstrate / Substitute and friends), and inject the
// selected ones into an imported IPA copy before the existing
// ZSign pipeline signs it, so the injected code is signed with
// the same identity as the host app.
//
// Design reference (ideas reimplemented, no code copied):
// Feather (GPL-3.0, https://github.com/khcrysalis/Feather),
// Ksign (GPL-3.0) and RyukSign (GPL-3.0) all place tweak
// dylibs under Frameworks/, add an LC_LOAD_DYLIB (or weak
// variant) to the main executable, unpack .deb payloads from
// Library/MobileSubstrate/DynamicLibraries, and warn when a
// tweak's substrate dependency is not itself injected. This
// file is an independent Swift implementation of that shape;
// see THIRD_PARTY_NOTICES.md.
//
// Honesty rules, same as the rest of LilaShift:
// - A load command is only added into existing header slack.
//   When the main executable has no room, injection fails by
//   name instead of shifting sections and risking a corrupt
//   binary.
// - A missing non-system dependency (ElleKit & co.) blocks
//   signing unless the user explicitly picks the weak-link
//   downgrade, which rewrites that dependency to
//   LC_LOAD_WEAK_DYLIB so the app can launch; the tweak then
//   usually does nothing, and the UI says so.
// - Injection is idempotent: renewing an already-injected
//   package never duplicates files or load commands.
import Foundation
#if canImport(Compression)
import Compression
#endif

// MARK: - Model

enum PluginKind: String, Codable, CaseIterable, Sendable {
    case dylib
    case deb
    case framework
    case bundle
    case appex

    var titleZH: String {
        switch self {
        case .dylib: return ArText.d("动态库")
        case .deb: return ArText.d("插件包 deb")
        case .framework: return ArText.d("框架")
        case .bundle: return ArText.d("资源包")
        case .appex: return ArText.d("扩展 appex")
        }
    }
    var titleEN: String {
        switch self {
        case .dylib: return "Dylib"
        case .deb: return "Deb package"
        case .framework: return "Framework"
        case .bundle: return "Bundle"
        case .appex: return "App extension"
        }
    }
    var symbol: String {
        switch self {
        case .dylib: return "puzzlepiece.extension"
        case .deb: return "shippingbox"
        case .framework: return "cube.box"
        case .bundle: return "folder"
        case .appex: return "app.badge"
        }
    }
    /// Kind inferred from an imported file's extension.
    static func infer(fileName: String) -> PluginKind? {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "dylib": return .dylib
        case "deb": return .deb
        case "framework": return .framework
        case "bundle": return .bundle
        case "appex": return .appex
        default: return nil
        }
    }
}

/// One LC_LOAD_DYLIB-family entry of a plugin binary.
struct PluginDependency: Codable, Equatable, Sendable {
    /// Install name exactly as written in the Mach-O.
    var installName: String
    /// True for LC_LOAD_WEAK_DYLIB: dyld tolerates its absence.
    var weak: Bool

    var baseName: String { (installName as NSString).lastPathComponent }
}

/// One library entry. The payload itself lives in the store
/// directory under `storedName`; this record is the catalog.
struct PluginRecord: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: PluginKind
    /// File or directory name inside the store root.
    var storedName: String
    var enabled: Bool
    var addedAt: Date
    var sizeBytes: Int64
    /// Dependencies of the payload binary (for a deb: the union
    /// over its contained dylibs), deduplicated by install name.
    var dependencies: [PluginDependency]
    /// Payload item names a deb carries (dylib/bundle/framework
    /// file names), or the executable name for framework/appex.
    var containedNames: [String]
    /// CFBundleIdentifier for framework/bundle/appex payloads.
    var bundleID: String?
    /// Inject with LC_LOAD_WEAK_DYLIB instead of LC_LOAD_DYLIB:
    /// the host still launches when the plugin cannot load.
    var weakLink: Bool

    init(id: UUID = UUID(), name: String, kind: PluginKind,
         storedName: String, enabled: Bool = true,
         addedAt: Date = Date(), sizeBytes: Int64 = 0,
         dependencies: [PluginDependency] = [],
         containedNames: [String] = [], bundleID: String? = nil,
         weakLink: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.storedName = storedName
        self.enabled = enabled
        self.addedAt = addedAt
        self.sizeBytes = sizeBytes
        self.dependencies = dependencies
        self.containedNames = containedNames
        self.bundleID = bundleID
        self.weakLink = weakLink
    }

    /// Names this plugin provides to other plugins' dependency
    /// checks: its own file name plus contained payload names.
    var providedNames: Set<String> {
        var names = Set(containedNames)
        names.insert(name)
        if kind == .framework {
            // Dependencies name the framework binary, e.g.
            // "@rpath/Foo.framework/Foo" or "CydiaSubstrate".
            let base = (name as NSString).deletingPathExtension
            names.insert(base)
        }
        return names
    }
}

enum PluginInjectError: LocalizedError, Equatable, Sendable {
    case unsupportedFile(String)
    case invalidMachO(String)
    case encryptedBinary(String)
    case noHeaderSlack(String)
    case unsupportedDebCompression(String)
    case debPayloadEmpty(String)
    case unsafeArchivePath(String)
    case importTooLarge(String)
    case missingStoredPlugin(String)
    case missingDependencies([String])
    case duplicatePayload(String)
    case invalidBundle(String)
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFile(let name):
            return LilaCopy.localized(
                "不支持的文件类型：\(name)。只支持 dylib、deb、framework、bundle、appex。",
                "Unsupported file: \(name). Only dylib, deb, framework, bundle and appex are supported.")
        case .invalidMachO(let name):
            return LilaCopy.localized(
                "\(name) 不是有效的 Mach-O 二进制，无法注入。",
                "\(name) is not a valid Mach-O binary and cannot be injected.")
        case .encryptedBinary(let name):
            return LilaCopy.localized(
                "\(name) 带有 FairPlay 加密，注入后无法重签，已拒绝。",
                "\(name) is FairPlay-encrypted and cannot be re-signed after injection; refused.")
        case .noHeaderSlack(let name):
            return LilaCopy.localized(
                "主程序 \(name) 的 Mach-O 表头没有空隙，无法安全加入插件加载命令。换一个 IPA，或减少注入插件数量后重试。",
                "The main executable \(name) has no Mach-O header slack, so a plugin load command cannot be added safely. Try another IPA or inject fewer plugins.")
        case .unsupportedDebCompression(let format):
            return LilaCopy.localized(
                "这个 deb 使用 \(format) 压缩，本机无法解包。请在电脑上解包后直接导入其中的 dylib / bundle。",
                "This deb uses \(format) compression, which cannot be unpacked on device. Unpack it on a computer and import the dylib / bundle inside.")
        case .debPayloadEmpty(let name):
            return LilaCopy.localized(
                "\(name) 里没有找到可注入的 dylib / bundle / framework（Library/MobileSubstrate/DynamicLibraries 等位置为空）。",
                "No injectable dylib / bundle / framework was found inside \(name) (Library/MobileSubstrate/DynamicLibraries and similar locations are empty).")
        case .unsafeArchivePath(let path):
            return LilaCopy.localized(
                "压缩包内含不安全路径，已拒绝：\(path)",
                "The archive contains an unsafe path and was refused: \(path)")
        case .importTooLarge(let name):
            return LilaCopy.localized(
                "\(name) 超过导入大小上限（256 MB）。",
                "\(name) exceeds the 256 MB import limit.")
        case .missingStoredPlugin(let name):
            return LilaCopy.localized(
                "插件「\(name)」已不在插件库中，无法按原配置续签。请重新导入该插件，或手动重新签名安装并重新选择插件。",
                "Plugin “\(name)” is no longer in the library, so renewal cannot reproduce the original injection. Re-import it, or sign and install manually with a new plugin selection.")
        case .missingDependencies(let names):
            return LilaCopy.localized(
                "缺少依赖：\(names.joined(separator: "、"))。请先导入并启用提供这些依赖的插件（如 ElleKit），或开启「缺依赖时弱链接降级」后重试（应用能打开，但插件多半不生效）。",
                "Missing dependencies: \(names.joined(separator: ", ")). Import and enable a plugin that provides them (such as ElleKit), or turn on the weak-link downgrade and retry (the app will launch, but the plugin will most likely do nothing).")
        case .duplicatePayload(let name):
            return LilaCopy.localized(
                "两个插件提供同名文件 \(name)，无法同时注入。请只启用其中一个。",
                "Two plugins provide a file named \(name) and cannot be injected together. Enable only one of them.")
        case .invalidBundle(let name):
            return LilaCopy.localized(
                "\(name) 不是有效的包（缺少 Info.plist 或主程序），无法注入。",
                "\(name) is not a valid bundle (missing Info.plist or executable) and cannot be injected.")
        case .storage(let detail):
            return LilaCopy.localized(
                "插件库存储失败：\(detail)",
                "Plugin library storage failed: \(detail)")
        }
    }
}

// MARK: - Mach-O inspection and load-command editing

/// Bounds-checked Mach-O reader/editor for plugin work. Only
/// 64-bit and 32-bit little-endian thin slices and fat wrappers
/// around them are handled; anything else is an error, never a
/// guess. Editing is limited to (a) appending one load command
/// into existing header slack and (b) flipping an existing
/// LC_LOAD_DYLIB to its weak form / rewriting its install name
/// in place when the replacement fits.
enum PluginMachO {
    static let lcLoadDylib: UInt32 = 0x0c
    static let lcIdDylib: UInt32 = 0x0d
    static let lcLoadWeakDylib: UInt32 = 0x18 | 0x8000_0000
    static let lcReexportDylib: UInt32 = 0x1f
    static let lcLoadUpwardDylib: UInt32 = 0x23 | 0x8000_0000
    static let lcRpath: UInt32 = 0x1c | 0x8000_0000
    static let lcEncryptionInfo: UInt32 = 0x21
    static let lcEncryptionInfo64: UInt32 = 0x2c
    static let lcSegment: UInt32 = 0x01
    static let lcSegment64: UInt32 = 0x19

    struct Slice {
        var offset: Int          // file offset of the slice
        var is64Bit: Bool
        var headerSize: Int      // 32 or 28
        var commandCount: Int
        var commandsSize: Int    // sizeofcmds
        var dependencies: [PluginDependency]
        var rpaths: [String]
        var encrypted: Bool
        /// First file offset used by section/segment data; the
        /// gap between the load commands' end and this offset
        /// (also bounded by the slice end) is usable slack.
        var firstDataOffset: Int
        var sliceSize: Int
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
    private static func u32BE(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }
    private static func u64(_ data: Data, _ offset: Int) -> UInt64? {
        guard let lo = u32(data, offset), let hi = u32(data, offset + 4) else { return nil }
        return UInt64(lo) | (UInt64(hi) << 32)
    }
    private static func putU32(_ data: inout Data, _ offset: Int, _ value: UInt32) {
        data[offset] = UInt8(value & 0xff)
        data[offset + 1] = UInt8((value >> 8) & 0xff)
        data[offset + 2] = UInt8((value >> 16) & 0xff)
        data[offset + 3] = UInt8((value >> 24) & 0xff)
    }
    private static func cString(_ data: Data, _ offset: Int, _ limit: Int) -> String? {
        guard offset >= 0, offset < data.count, limit > 0 else { return nil }
        let end = min(data.count, offset + limit)
        var index = offset
        while index < end, data[index] != 0 { index += 1 }
        guard index < end else { return nil }
        return String(bytes: data[offset..<index], encoding: .utf8)
    }

    /// Parses every slice. Throws `invalidMachO` on any
    /// structural problem.
    static func slices(of data: Data, name: String) throws -> [Slice] {
        guard data.count >= 4, let magic = u32(data, 0) else {
            throw PluginInjectError.invalidMachO(name)
        }
        // Fat: magic stored big-endian (0xCAFEBABE / 0xCAFEBABF).
        if magic == 0xBEBA_FECA || magic == 0xBFBA_FECA {
            let is64 = magic == 0xBFBA_FECA
            guard let count = u32BE(data, 4), count > 0, count <= 64 else {
                throw PluginInjectError.invalidMachO(name)
            }
            var result: [Slice] = []
            var cursor = 8
            for _ in 0..<Int(count) {
                let entrySize = is64 ? 32 : 20
                guard cursor + entrySize <= data.count else {
                    throw PluginInjectError.invalidMachO(name)
                }
                let offset: Int
                let size: Int
                if is64 {
                    guard let off = u32BE(data, cursor + 8),
                          let offHi = u32BE(data, cursor + 12),
                          let sz = u32BE(data, cursor + 20),
                          let szHi = u32BE(data, cursor + 16) else {
                        throw PluginInjectError.invalidMachO(name)
                    }
                    let off64 = (UInt64(off) << 32) | UInt64(offHi)
                    let size64 = (UInt64(szHi) << 32) | UInt64(sz)
                    guard off64 <= UInt64(Int.max), size64 <= UInt64(Int.max) else {
                        throw PluginInjectError.invalidMachO(name)
                    }
                    offset = Int(off64); size = Int(size64)
                } else {
                    guard let off = u32BE(data, cursor + 8),
                          let sz = u32BE(data, cursor + 12) else {
                        throw PluginInjectError.invalidMachO(name)
                    }
                    offset = Int(off); size = Int(sz)
                }
                guard offset >= 0, size > 0, offset + size <= data.count else {
                    throw PluginInjectError.invalidMachO(name)
                }
                result.append(try slice(of: data, at: offset, size: size, name: name))
                cursor += entrySize
            }
            return result
        }
        return [try slice(of: data, at: 0, size: data.count, name: name)]
    }

    private static func slice(of data: Data, at base: Int, size: Int,
                              name: String) throws -> Slice {
        guard let magic = u32(data, base) else {
            throw PluginInjectError.invalidMachO(name)
        }
        let is64: Bool
        switch magic {
        case 0xFEED_FACF: is64 = true    // MH_MAGIC_64, little-endian
        case 0xFEED_FACE: is64 = false   // MH_MAGIC, little-endian
        default: throw PluginInjectError.invalidMachO(name)
        }
        let headerSize = is64 ? 32 : 28
        guard size >= headerSize,
              let commandCount = u32(data, base + 16),
              let commandsSize = u32(data, base + 20),
              commandCount <= 4096,
              headerSize + Int(commandsSize) <= size else {
            throw PluginInjectError.invalidMachO(name)
        }
        var dependencies: [PluginDependency] = []
        var rpaths: [String] = []
        var encrypted = false
        var firstData = size
        var cursor = base + headerSize
        let commandsEnd = cursor + Int(commandsSize)
        for _ in 0..<Int(commandCount) {
            guard cursor + 8 <= commandsEnd,
                  let cmd = u32(data, cursor),
                  let cmdSize = u32(data, cursor + 4),
                  cmdSize >= 8, cursor + Int(cmdSize) <= commandsEnd else {
                throw PluginInjectError.invalidMachO(name)
            }
            switch cmd {
            case lcLoadDylib, lcLoadWeakDylib, lcReexportDylib, lcLoadUpwardDylib:
                guard cmdSize >= 24, let nameOffset = u32(data, cursor + 8),
                      nameOffset < cmdSize,
                      let installName = cString(data, cursor + Int(nameOffset),
                                                Int(cmdSize) - Int(nameOffset)) else {
                    throw PluginInjectError.invalidMachO(name)
                }
                dependencies.append(PluginDependency(
                    installName: installName, weak: cmd == lcLoadWeakDylib))
            case lcRpath:
                if cmdSize >= 12, let pathOffset = u32(data, cursor + 8),
                   pathOffset < cmdSize,
                   let path = cString(data, cursor + Int(pathOffset),
                                      Int(cmdSize) - Int(pathOffset)) {
                    rpaths.append(path)
                }
            case lcEncryptionInfo, lcEncryptionInfo64:
                if cmdSize >= 20, let cryptID = u32(data, cursor + 16), cryptID != 0 {
                    encrypted = true
                }
            case lcSegment64:
                // fileoff at +40, filesize at +48. The __TEXT
                // segment starts at 0; its first section offset
                // is what bounds header slack, handled below.
                if cmdSize >= 72, let sectionCount = u32(data, cursor + 64) {
                    var section = cursor + 72
                    for _ in 0..<Int(sectionCount) {
                        guard section + 80 <= cursor + Int(cmdSize) else { break }
                        if let offset = u32(data, section + 48), offset > 0 {
                            firstData = min(firstData, Int(offset))
                        }
                        section += 80
                    }
                }
            case lcSegment:
                if cmdSize >= 56, let sectionCount = u32(data, cursor + 48) {
                    var section = cursor + 56
                    for _ in 0..<Int(sectionCount) {
                        guard section + 68 <= cursor + Int(cmdSize) else { break }
                        if let offset = u32(data, section + 40), offset > 0 {
                            firstData = min(firstData, Int(offset))
                        }
                        section += 68
                    }
                }
            default:
                break
            }
            cursor += Int(cmdSize)
        }
        guard cursor == commandsEnd else {
            throw PluginInjectError.invalidMachO(name)
        }
        return Slice(offset: base, is64Bit: is64, headerSize: headerSize,
                     commandCount: Int(commandCount),
                     commandsSize: Int(commandsSize),
                     dependencies: dependencies, rpaths: rpaths,
                     encrypted: encrypted,
                     firstDataOffset: firstData, sliceSize: size)
    }

    /// Union of dependencies over all slices, deduplicated by
    /// install name (a strong entry wins over a weak one).
    static func dependencies(of data: Data, name: String) throws -> [PluginDependency] {
        var byName: [String: PluginDependency] = [:]
        var order: [String] = []
        for slice in try slices(of: data, name: name) {
            for dependency in slice.dependencies {
                if let existing = byName[dependency.installName] {
                    if existing.weak && !dependency.weak {
                        byName[dependency.installName] = dependency
                    }
                } else {
                    byName[dependency.installName] = dependency
                    order.append(dependency.installName)
                }
            }
        }
        return order.compactMap { byName[$0] }
    }

    static func isEncrypted(_ data: Data, name: String) throws -> Bool {
        try slices(of: data, name: name).contains { $0.encrypted }
    }

    /// Aligned size of a dylib load command for `installName`.
    static func loadCommandSize(installName: String, is64Bit: Bool) -> Int {
        let raw = 24 + installName.utf8.count + 1
        let alignment = is64Bit ? 8 : 4
        return (raw + alignment - 1) / alignment * alignment
    }

    /// Appends an LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB for
    /// `installName` to every slice that does not already load
    /// it (idempotent). Returns true when the data changed.
    /// Throws `noHeaderSlack` when any slice lacks room; the
    /// caller must discard the copy in that case (earlier
    /// slices may already be edited in this buffer).
    @discardableResult
    static func addLoadCommand(to data: inout Data, installName: String,
                               weak: Bool, name: String) throws -> Bool {
        var changed = false
        for slice in try slices(of: data, name: name) {
            if slice.dependencies.contains(where: { $0.installName == installName }) {
                continue
            }
            let cmdSize = loadCommandSize(installName: installName,
                                          is64Bit: slice.is64Bit)
            let commandsEnd = slice.headerSize + slice.commandsSize
            // Slack ends at the first section's data. When no
            // section offset is known, only the slice end
            // bounds it, which for a real executable still
            // leaves the header page; require the command to
            // fit before firstData either way.
            guard commandsEnd + cmdSize <= slice.firstDataOffset,
                  commandsEnd + cmdSize <= slice.sliceSize else {
                throw PluginInjectError.noHeaderSlack(name)
            }
            let at = slice.offset + commandsEnd
            // The slack must actually be zero padding; nonzero
            // bytes mean something lives there we do not model.
            guard data[at..<(at + cmdSize)].allSatisfy({ $0 == 0 }) else {
                throw PluginInjectError.noHeaderSlack(name)
            }
            for index in 0..<cmdSize { data[at + index] = 0 }
            putU32(&data, at, weak ? lcLoadWeakDylib : lcLoadDylib)
            putU32(&data, at + 4, UInt32(cmdSize))
            putU32(&data, at + 8, 24)          // name offset
            putU32(&data, at + 12, 2)          // timestamp
            putU32(&data, at + 16, 0)          // current version
            putU32(&data, at + 20, 0)          // compatibility version
            let bytes = Array(installName.utf8)
            for (index, byte) in bytes.enumerated() {
                data[at + 24 + index] = byte
            }
            putU32(&data, slice.offset + 16, UInt32(slice.commandCount + 1))
            putU32(&data, slice.offset + 20, UInt32(slice.commandsSize + cmdSize))
            changed = true
        }
        return changed
    }

    /// Appends LC_RPATH `path` to every slice missing it.
    /// Best-effort companion to `addLoadCommand`: returns false
    /// instead of throwing when there is no slack, because the
    /// injected load commands use @executable_path directly and
    /// do not depend on the rpath.
    @discardableResult
    static func addRpath(to data: inout Data, path: String, name: String) -> Bool {
        guard let all = try? slices(of: data, name: name) else { return false }
        var changed = false
        for slice in all where !slice.rpaths.contains(path) {
            let raw = 12 + path.utf8.count + 1
            let alignment = slice.is64Bit ? 8 : 4
            let cmdSize = (raw + alignment - 1) / alignment * alignment
            let commandsEnd = slice.headerSize + slice.commandsSize
            guard commandsEnd + cmdSize <= slice.firstDataOffset,
                  commandsEnd + cmdSize <= slice.sliceSize else { continue }
            let at = slice.offset + commandsEnd
            guard data[at..<(at + cmdSize)].allSatisfy({ $0 == 0 }) else { continue }
            for index in 0..<cmdSize { data[at + index] = 0 }
            putU32(&data, at, lcRpath)
            putU32(&data, at + 4, UInt32(cmdSize))
            putU32(&data, at + 8, 12)
            for (index, byte) in Array(path.utf8).enumerated() {
                data[at + 12 + index] = byte
            }
            putU32(&data, slice.offset + 16, UInt32(slice.commandCount + 1))
            putU32(&data, slice.offset + 20, UInt32(slice.commandsSize + cmdSize))
            changed = true
        }
        return changed
    }

    /// Weakens every strong load command whose install name is
    /// in `installNames` (the weak-link downgrade for missing
    /// dependencies). Returns true when anything changed.
    @discardableResult
    static func weakenLoadCommands(in data: inout Data,
                                   installNames: Set<String>,
                                   name: String) throws -> Bool {
        guard !installNames.isEmpty else { return false }
        var changed = false
        for slice in try slices(of: data, name: name) {
            var cursor = slice.offset + slice.headerSize
            let end = cursor + slice.commandsSize
            while cursor + 8 <= end {
                guard let cmd = u32(data, cursor),
                      let cmdSize = u32(data, cursor + 4), cmdSize >= 8 else {
                    throw PluginInjectError.invalidMachO(name)
                }
                if cmd == lcLoadDylib || cmd == lcReexportDylib
                    || cmd == lcLoadUpwardDylib {
                    if let nameOffset = u32(data, cursor + 8),
                       nameOffset < cmdSize,
                       let installName = cString(
                           data, cursor + Int(nameOffset),
                           Int(cmdSize) - Int(nameOffset)),
                       installNames.contains(installName) {
                        putU32(&data, cursor, lcLoadWeakDylib)
                        changed = true
                    }
                }
                cursor += Int(cmdSize)
            }
        }
        return changed
    }

    /// Rewrites install names in place where the replacement
    /// fits the existing command (used to point a plugin's
    /// substrate dependency at the injected copy under
    /// Frameworks/). Entries that do not fit are left alone and
    /// reported by the dependency check instead.
    @discardableResult
    static func rewriteInstallNames(in data: inout Data,
                                    replacements: [String: String],
                                    name: String) throws -> Bool {
        guard !replacements.isEmpty else { return false }
        var changed = false
        for slice in try slices(of: data, name: name) {
            var cursor = slice.offset + slice.headerSize
            let end = cursor + slice.commandsSize
            while cursor + 8 <= end {
                guard let cmd = u32(data, cursor),
                      let cmdSize = u32(data, cursor + 4), cmdSize >= 8 else {
                    throw PluginInjectError.invalidMachO(name)
                }
                if [lcLoadDylib, lcLoadWeakDylib, lcReexportDylib,
                    lcLoadUpwardDylib, lcIdDylib].contains(cmd),
                   let nameOffset = u32(data, cursor + 8),
                   nameOffset < cmdSize,
                   let installName = cString(
                       data, cursor + Int(nameOffset),
                       Int(cmdSize) - Int(nameOffset)),
                   let replacement = replacements[installName],
                   replacement.utf8.count + 1 <= Int(cmdSize) - Int(nameOffset) {
                    let at = cursor + Int(nameOffset)
                    let capacity = Int(cmdSize) - Int(nameOffset)
                    for index in 0..<capacity { data[at + index] = 0 }
                    for (index, byte) in Array(replacement.utf8).enumerated() {
                        data[at + index] = byte
                    }
                    changed = true
                }
                cursor += Int(cmdSize)
            }
        }
        return changed
    }
}

// MARK: - Dependency classification

enum PluginDependencyCheck {
    /// Well-known tweak-runtime dependencies and the file names
    /// that satisfy them when injected alongside.
    static let knownRuntimes: [(label: String, fileNames: Set<String>)] = [
        ("ElleKit", ["libellekit.dylib", "ellekit.dylib"]),
        ("CydiaSubstrate", ["cydiasubstrate", "libsubstrate.dylib",
                            "substrate.dylib"]),
        ("Substitute", ["libsubstitute.dylib", "substitute.dylib"]),
        ("TweakInject", ["tweakinject.dylib", "libtweakinject.dylib"]),
        ("Orion", ["orion.framework", "orion"]),
        ("Cephei", ["cephei.framework", "cephei"]),
    ]

    /// True for install names dyld resolves from the system
    /// itself; they never need an injected copy.
    static func isSystem(_ installName: String) -> Bool {
        installName.hasPrefix("/System/")
            || installName.hasPrefix("/usr/lib/")
            || installName.hasPrefix("/usr/libexec/")
            || installName == "/usr/lib/libSystem.B.dylib"
    }

    /// Human label for a dependency, naming the known runtime
    /// when it is one.
    static func label(for dependency: PluginDependency) -> String {
        let base = dependency.baseName.lowercased()
        for runtime in knownRuntimes where runtime.fileNames.contains(base) {
            return "\(runtime.label)（\(dependency.baseName)）"
        }
        // Framework-style names: .../CydiaSubstrate.framework/CydiaSubstrate
        let lowered = dependency.installName.lowercased()
        for runtime in knownRuntimes
        where lowered.contains(runtime.label.lowercased() + ".framework") {
            return "\(runtime.label)（\(dependency.baseName)）"
        }
        return dependency.baseName
    }

    static func isKnownRuntime(_ dependency: PluginDependency) -> Bool {
        label(for: dependency) != dependency.baseName
    }

    /// Strong (non-weak) dependencies of `plugins` that neither
    /// the system, the selected plugins themselves, nor the
    /// host app's existing Frameworks provide. Weak entries are
    /// tolerated by dyld and never block.
    static func missing(plugins: [PluginRecord],
                        hostProvidedNames: Set<String>) -> [PluginDependency] {
        var provided = hostProvidedNames
        for plugin in plugins {
            provided.formUnion(plugin.providedNames.map { $0.lowercased() })
        }
        var result: [PluginDependency] = []
        var seen = Set<String>()
        for plugin in plugins {
            for dependency in plugin.dependencies where !dependency.weak {
                if isSystem(dependency.installName) { continue }
                let base = dependency.baseName.lowercased()
                if provided.contains(base) { continue }
                // Framework dependency satisfied by an injected
                // framework directory of the same name.
                if provided.contains(base + ".framework") { continue }
                if seen.insert(dependency.installName).inserted {
                    result.append(dependency)
                }
            }
        }
        return result
    }
}

// MARK: - deb unpacking (ar + tar)

/// Minimal, bounds-checked .deb reader. Supports data.tar,
/// data.tar.gz and data.tar.xz (via the Compression framework
/// where available); zstd/bzip2 payloads fail by name so the
/// user can unpack on a computer instead of getting a corrupt
/// import. Only the tweak payload locations are extracted.
enum PluginDeb {
    struct PayloadItem {
        /// Path relative to the payload root, e.g.
        /// "Library/MobileSubstrate/DynamicLibraries/Foo.dylib".
        var path: String
        var data: Data
        var isDirectory: Bool
    }

    static let maxPayloadBytes = 256 << 20

    /// Extracts every regular file/dir entry of the deb's data
    /// archive. Throws on unsafe paths (absolute, `..`, NUL).
    static func payloadItems(of deb: Data, name: String) throws -> [PayloadItem] {
        let members = try arMembers(of: deb, name: name)
        guard let dataMember = members.first(where: {
            $0.name.hasPrefix("data.tar")
        }) else {
            throw PluginInjectError.debPayloadEmpty(name)
        }
        let tar: Data
        switch dataMember.name {
        case "data.tar":
            tar = dataMember.data
        case "data.tar.gz":
            tar = try gunzip(dataMember.data, name: name)
        case "data.tar.xz", "data.tar.lzma":
            tar = try unxz(dataMember.data, name: name)
        case "data.tar.zst":
            throw PluginInjectError.unsupportedDebCompression("zstd")
        case "data.tar.bz2":
            throw PluginInjectError.unsupportedDebCompression("bzip2")
        default:
            throw PluginInjectError.unsupportedDebCompression(dataMember.name)
        }
        return try tarItems(of: tar, name: name)
    }

    /// The injectable items of a deb: dylibs and their support
    /// bundles/frameworks from the standard tweak locations.
    /// Returns top-level payload entries (a .bundle/.framework
    /// directory counts once, with all its files).
    static func injectableGroups(of deb: Data, name: String) throws
        -> [(itemName: String, files: [PayloadItem])] {
        let items = try payloadItems(of: deb, name: name)
        let prefixes = [
            "Library/MobileSubstrate/DynamicLibraries/",
            "var/jb/Library/MobileSubstrate/DynamicLibraries/",
            "Library/TweakInject/",
            "var/jb/Library/TweakInject/",
            "usr/lib/TweakInject/",
            "Library/Frameworks/",
            "var/jb/Library/Frameworks/",
        ]
        var groups: [String: [PayloadItem]] = [:]
        var order: [String] = []
        for item in items where !item.isDirectory {
            var relative = item.path
            if relative.hasPrefix("./") { relative = String(relative.dropFirst(2)) }
            guard let prefix = prefixes.first(where: { relative.hasPrefix($0) })
            else { continue }
            let rest = String(relative.dropFirst(prefix.count))
            let top = rest.split(separator: "/").first.map(String.init) ?? rest
            let ext = (top as NSString).pathExtension.lowercased()
            guard ["dylib", "bundle", "framework", "plist"].contains(ext)
            else { continue }
            // A lone filter .plist next to its dylib is kept
            // with the group only when it shares the dylib stem;
            // it is not injectable on its own.
            if ext == "plist" { continue }
            if groups[top] == nil { order.append(top) }
            groups[top, default: []].append(
                PayloadItem(path: rest, data: item.data, isDirectory: false))
        }
        let result: [(itemName: String, files: [PayloadItem])] =
            order.compactMap { top in
                guard let files = groups[top] else { return nil }
                return (itemName: top, files: files)
            }
        guard !result.isEmpty else {
            throw PluginInjectError.debPayloadEmpty(name)
        }
        return result
    }

    // ar archive: "!<arch>\n" then 60-byte member headers.
    private static func arMembers(of data: Data, name: String) throws
        -> [(name: String, data: Data)] {
        let magic = Array("!<arch>\n".utf8)
        guard data.count > magic.count,
              Array(data[0..<magic.count]) == magic else {
            throw PluginInjectError.invalidBundle(name)
        }
        var members: [(name: String, data: Data)] = []
        var cursor = magic.count
        while cursor + 60 <= data.count {
            let header = Data(data[cursor..<(cursor + 60)])
            guard header[58] == 0x60, header[59] == 0x0a else {
                throw PluginInjectError.invalidBundle(name)
            }
            func field(_ range: Range<Int>) -> String {
                String(bytes: header[range], encoding: .ascii)?
                    .trimmingCharacters(in: .whitespaces) ?? ""
            }
            var memberName = field(0..<16)
            if memberName.hasSuffix("/") { memberName = String(memberName.dropLast()) }
            guard let size = Int(field(48..<58)), size >= 0,
                  size <= maxPayloadBytes else {
                throw PluginInjectError.importTooLarge(name)
            }
            let bodyStart = cursor + 60
            guard bodyStart + size <= data.count else {
                throw PluginInjectError.invalidBundle(name)
            }
            // BSD-style long names "#1/<len>" prefix the body.
            var body = data[bodyStart..<(bodyStart + size)]
            if memberName.hasPrefix("#1/"),
               let nameLength = Int(memberName.dropFirst(3)),
               nameLength >= 0, nameLength <= body.count {
                memberName = String(bytes: body.prefix(nameLength),
                                    encoding: .utf8) ?? memberName
                body = body.dropFirst(nameLength)
            }
            members.append((name: memberName, data: Data(body)))
            cursor = bodyStart + size + (size % 2)
        }
        return members
    }

    // tar: 512-byte headers, ustar prefix, GNU longname 'L',
    // pax path override 'x' (path= record).
    private static func tarItems(of data: Data, name: String) throws -> [PayloadItem] {
        var items: [PayloadItem] = []
        var cursor = 0
        var total = 0
        var longName: String?
        var paxPath: String?
        func field(_ offset: Int, _ length: Int) -> String {
            let slice = data[offset..<min(data.count, offset + length)]
            let bytes = slice.prefix(while: { $0 != 0 })
            return String(bytes: bytes, encoding: .utf8) ?? ""
        }
        while cursor + 512 <= data.count {
            let header = Data(data[cursor..<(cursor + 512)])
            if header.allSatisfy({ $0 == 0 }) { break }
            var path = field(cursor, 100)
            let prefix = field(cursor + 345, 155)
            if !prefix.isEmpty { path = prefix + "/" + path }
            let sizeText = field(cursor + 124, 12)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            // Base-256 sizes (high bit set) are not expected in
            // a tweak deb; refuse rather than misread.
            guard data[cursor + 124] & 0x80 == 0,
                  let size = Int(sizeText, radix: 8), size >= 0,
                  size <= maxPayloadBytes else {
                throw PluginInjectError.importTooLarge(name)
            }
            let type = data[cursor + 156]
            let bodyStart = cursor + 512
            guard bodyStart + size <= data.count else {
                throw PluginInjectError.invalidBundle(name)
            }
            let body = Data(data[bodyStart..<(bodyStart + size)])
            cursor = bodyStart + ((size + 511) / 512) * 512
            switch type {
            case 0x4c: // 'L' GNU longname
                longName = String(bytes: body.prefix(while: { $0 != 0 }),
                                  encoding: .utf8)
                continue
            case 0x78: // 'x' pax extended header
                if let text = String(bytes: body, encoding: .utf8) {
                    for record in text.split(separator: "\n") {
                        if let range = record.range(of: " path=") {
                            paxPath = String(record[range.upperBound...])
                        }
                    }
                }
                continue
            case 0x67: // 'g' global pax header: ignore
                continue
            default:
                break
            }
            if let longName { path = longName }
            if let paxPath { path = paxPath }
            longName = nil
            paxPath = nil
            try validateRelativePath(path)
            total += size
            guard total <= maxPayloadBytes, items.count <= 20_000 else {
                throw PluginInjectError.importTooLarge(name)
            }
            let isDirectory = type == 0x35 || path.hasSuffix("/") // '5'
            // Regular files ('0' or NUL) and directories only;
            // symlinks/hardlinks/devices are skipped, never
            // materialized.
            guard type == 0x30 || type == 0 || isDirectory else { continue }
            items.append(PayloadItem(path: path, data: body,
                                     isDirectory: isDirectory))
        }
        return items
    }

    static func validateRelativePath(_ path: String) throws {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !path.utf8.contains(0), path.utf8.count <= 900,
              pieces.allSatisfy({ $0 != ".." }) else {
            throw PluginInjectError.unsafeArchivePath(path)
        }
    }

    private static func gunzip(_ data: Data, name: String) throws -> Data {
        // Strip the gzip wrapper (10-byte header + optional
        // fields, 8-byte trailer) and inflate the raw deflate
        // stream with the Compression framework.
        guard data.count > 18, data[0] == 0x1f, data[1] == 0x8b,
              data[2] == 0x08 else {
            throw PluginInjectError.invalidBundle(name)
        }
        let flags = data[3]
        var cursor = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard cursor + 2 <= data.count else {
                throw PluginInjectError.invalidBundle(name)
            }
            let extra = Int(data[cursor]) | (Int(data[cursor + 1]) << 8)
            cursor += 2 + extra
        }
        if flags & 0x08 != 0 { // FNAME
            while cursor < data.count, data[cursor] != 0 { cursor += 1 }
            cursor += 1
        }
        if flags & 0x10 != 0 { // FCOMMENT
            while cursor < data.count, data[cursor] != 0 { cursor += 1 }
            cursor += 1
        }
        if flags & 0x02 != 0 { cursor += 2 } // FHCRC
        guard cursor < data.count - 8 else {
            throw PluginInjectError.invalidBundle(name)
        }
        return try inflate(Data(data[cursor..<(data.count - 8)]),
                           algorithm: .zlib, name: name)
    }

    private static func unxz(_ data: Data, name: String) throws -> Data {
        #if canImport(Compression)
        return try inflate(data, algorithm: .lzma, name: name)
        #else
        throw PluginInjectError.unsupportedDebCompression("xz")
        #endif
    }

    private enum InflateAlgorithm { case zlib, lzma }

    private static func inflate(_ data: Data, algorithm: InflateAlgorithm,
                                name: String) throws -> Data {
        #if canImport(Compression)
        let compressionAlgorithm: compression_algorithm
        switch algorithm {
        case .zlib: compressionAlgorithm = COMPRESSION_ZLIB
        case .lzma: compressionAlgorithm = COMPRESSION_LZMA
        }
        var output = Data()
        let chunkSize = 1 << 16
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
            dst_size: 0, src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE,
                                      compressionAlgorithm) == COMPRESSION_STATUS_OK
        else { throw PluginInjectError.invalidBundle(name) }
        defer { compression_stream_destroy(&stream) }
        var status = COMPRESSION_STATUS_OK
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else {
                throw PluginInjectError.invalidBundle(name)
            }
            stream.src_ptr = base.assumingMemoryBound(to: UInt8.self)
            stream.src_size = data.count
            var buffer = [UInt8](repeating: 0, count: chunkSize)
            repeat {
                let produced: Int = buffer.withUnsafeMutableBufferPointer { out in
                    stream.dst_ptr = out.baseAddress!
                    stream.dst_size = chunkSize
                    status = compression_stream_process(
                        &stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    return chunkSize - stream.dst_size
                }
                output.append(buffer, count: produced)
                guard output.count <= maxPayloadBytes else {
                    throw PluginInjectError.importTooLarge(name)
                }
            } while status == COMPRESSION_STATUS_OK
        }
        guard status == COMPRESSION_STATUS_END else {
            throw PluginInjectError.invalidBundle(name)
        }
        return output
        #else
        throw PluginInjectError.unsupportedDebCompression("gzip/xz")
        #endif
    }
}

// MARK: - Injection into an extracted .app copy

/// Applies selected plugins to a disposable extracted app
/// bundle (the signing worker's staging copy) before signing.
/// The library payloads are copied, never moved, so the same
/// selection can be re-applied on renewal.
enum PluginInjector {
    struct Outcome: Sendable {
        /// Payload file names placed into the bundle.
        var injectedNames: [String] = []
        /// Dependencies weakened by the downgrade, by label.
        var weakenedDependencies: [String] = []
        /// Appex identifiers rewritten under the host app.
        var renamedExtensions: [RenamedExtension] = []

        struct RenamedExtension: Sendable, Equatable {
            var from: String
            var to: String
        }
    }

    /// - Parameters:
    ///   - app: extracted .app directory (disposable copy).
    ///   - plugins: selected records, in injection order.
    ///   - storeRoot: plugin library root holding payloads.
    ///   - weakDowngradeMissing: weaken missing-dependency load
    ///     commands inside injected binaries instead of failing.
    static func inject(into app: URL, plugins: [PluginRecord],
                       storeRoot: URL,
                       weakDowngradeMissing: Bool) throws -> Outcome {
        let fm = FileManager.default
        guard !plugins.isEmpty else { return Outcome() }
        let info = try bundleInfo(at: app, name: app.lastPathComponent)
        guard let executableName = info["CFBundleExecutable"] as? String,
              let hostID = info["CFBundleIdentifier"] as? String else {
            throw PluginInjectError.invalidBundle(app.lastPathComponent)
        }
        let frameworks = app.appendingPathComponent("Frameworks", isDirectory: true)
        let plugIns = app.appendingPathComponent("PlugIns", isDirectory: true)

        // Names the host already ships satisfy dependencies and
        // must not be overwritten by a plugin payload.
        var hostProvided = Set<String>()
        if let existing = try? fm.contentsOfDirectory(atPath: frameworks.path) {
            for entry in existing {
                hostProvided.insert(entry.lowercased())
                let base = (entry as NSString).deletingPathExtension
                hostProvided.insert(base.lowercased())
            }
        }

        let missing = PluginDependencyCheck.missing(
            plugins: plugins, hostProvidedNames: hostProvided)
        if !missing.isEmpty && !weakDowngradeMissing {
            throw PluginInjectError.missingDependencies(
                missing.map { PluginDependencyCheck.label(for: $0) })
        }
        let missingNames = Set(missing.map(\.installName))

        var outcome = Outcome()
        if !missing.isEmpty {
            outcome.weakenedDependencies = missing.map {
                PluginDependencyCheck.label(for: $0)
            }
        }

        // Plan payload placement first; a duplicate name aborts
        // before anything is copied.
        struct Placement {
            var source: URL          // file or directory in store
            var destination: URL     // inside the app bundle
            var loadInstallName: String?  // LC to add to main exe
            var weakLink: Bool
            var record: PluginRecord
        }
        var placements: [Placement] = []
        var claimed = Set<String>()
        func claim(_ destination: URL) throws {
            let key = destination.path.lowercased()
            guard claimed.insert(key).inserted else {
                throw PluginInjectError.duplicatePayload(
                    destination.lastPathComponent)
            }
        }
        for plugin in plugins {
            let stored = storeRoot.appendingPathComponent(plugin.storedName)
            guard fm.fileExists(atPath: stored.path) else {
                throw PluginInjectError.missingStoredPlugin(plugin.name)
            }
            switch plugin.kind {
            case .dylib:
                let destination = frameworks.appendingPathComponent(plugin.name)
                try claim(destination)
                placements.append(Placement(
                    source: stored, destination: destination,
                    loadInstallName: "@executable_path/Frameworks/\(plugin.name)",
                    weakLink: plugin.weakLink, record: plugin))
            case .framework:
                let destination = frameworks.appendingPathComponent(plugin.name)
                try claim(destination)
                let binary = plugin.containedNames.first
                    ?? (plugin.name as NSString).deletingPathExtension
                placements.append(Placement(
                    source: stored, destination: destination,
                    loadInstallName:
                        "@executable_path/Frameworks/\(plugin.name)/\(binary)",
                    weakLink: plugin.weakLink, record: plugin))
            case .bundle:
                // Resource bundles sit at the app root, where
                // tweak code looks for them via the main bundle.
                let destination = app.appendingPathComponent(plugin.name)
                try claim(destination)
                placements.append(Placement(
                    source: stored, destination: destination,
                    loadInstallName: nil, weakLink: false, record: plugin))
            case .appex:
                let destination = plugIns.appendingPathComponent(plugin.name)
                try claim(destination)
                placements.append(Placement(
                    source: stored, destination: destination,
                    loadInstallName: nil, weakLink: false, record: plugin))
            case .deb:
                // The store keeps the unpacked payload directory;
                // each contained item is placed by its own kind.
                for itemName in plugin.containedNames {
                    let source = stored.appendingPathComponent(itemName)
                    guard fm.fileExists(atPath: source.path) else {
                        throw PluginInjectError.missingStoredPlugin(plugin.name)
                    }
                    let ext = (itemName as NSString).pathExtension.lowercased()
                    switch ext {
                    case "dylib":
                        let destination = frameworks.appendingPathComponent(itemName)
                        try claim(destination)
                        placements.append(Placement(
                            source: source, destination: destination,
                            loadInstallName:
                                "@executable_path/Frameworks/\(itemName)",
                            weakLink: plugin.weakLink, record: plugin))
                    case "framework":
                        let destination = frameworks.appendingPathComponent(itemName)
                        try claim(destination)
                        // The framework binary need not share the
                        // framework's name; read it from the
                        // payload's own Info.plist when present.
                        var binary = (itemName as NSString)
                            .deletingPathExtension
                        if let info = try? PluginInjector.bundleInfo(
                            at: source, name: itemName),
                           let executable =
                               info["CFBundleExecutable"] as? String {
                            binary = executable
                        }
                        placements.append(Placement(
                            source: source, destination: destination,
                            loadInstallName:
                                "@executable_path/Frameworks/\(itemName)/\(binary)",
                            weakLink: plugin.weakLink, record: plugin))
                    case "bundle":
                        let destination = app.appendingPathComponent(itemName)
                        try claim(destination)
                        placements.append(Placement(
                            source: source, destination: destination,
                            loadInstallName: nil, weakLink: false,
                            record: plugin))
                    default:
                        break
                    }
                }
            }
        }

        // Copy payloads (idempotent: an identical destination
        // from a previous injection of the same package is
        // replaced, which is what renewal of a renamed,
        // already-injected cache needs).
        for placement in placements {
            try fm.createDirectory(
                at: placement.destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            if fm.fileExists(atPath: placement.destination.path) {
                try fm.removeItem(at: placement.destination)
            }
            try fm.copyItem(at: placement.source, to: placement.destination)
            outcome.injectedNames.append(placement.destination.lastPathComponent)
            try preparePayload(at: placement.destination,
                               record: placement.record,
                               missingNames: missingNames,
                               weakDowngradeMissing: weakDowngradeMissing,
                               hostID: hostID,
                               outcome: &outcome)
        }

        // Load commands on the main executable, one per dylib /
        // framework payload, plus the Frameworks rpath so
        // @rpath dependencies of injected code resolve.
        let loads = placements.compactMap { placement in
            placement.loadInstallName.map {
                (installName: $0, weak: placement.weakLink)
            }
        }
        if !loads.isEmpty {
            let executable = app.appendingPathComponent(executableName)
            var data = try Data(contentsOf: executable)
            // Rpath first while slack accounting is simplest;
            // it is best-effort and never blocks the loads.
            PluginMachO.addRpath(to: &data,
                                 path: "@executable_path/Frameworks",
                                 name: executableName)
            for load in loads {
                try PluginMachO.addLoadCommand(
                    to: &data, installName: load.installName,
                    weak: load.weak, name: executableName)
            }
            try data.write(to: executable, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o755],
                                 ofItemAtPath: executable.path)
        }
        return outcome
    }

    /// Per-payload fixups after copying: executable bits,
    /// dependency rewriting toward injected copies, the
    /// weak-link downgrade, and appex identifier rewriting.
    private static func preparePayload(
        at destination: URL, record: PluginRecord,
        missingNames: Set<String>, weakDowngradeMissing: Bool,
        hostID: String, outcome: inout Outcome) throws {
        let fm = FileManager.default
        let ext = destination.pathExtension.lowercased()
        if ext == "appex" {
            // Signing requires extension identifiers under the
            // host identifier; rewrite and report. The profile
            // must still cover the rewritten identifier, which
            // the signing preflight checks by name.
            let info = try bundleInfo(at: destination,
                                      name: destination.lastPathComponent)
            guard let originalID = info["CFBundleIdentifier"] as? String else {
                throw PluginInjectError.invalidBundle(destination.lastPathComponent)
            }
            if !originalID.hasPrefix(hostID + ".") {
                let suffix = originalID.split(separator: ".").last.map(String.init)
                    ?? "extension"
                let sanitized = suffix.unicodeScalars.filter {
                    CharacterSet.alphanumerics.contains($0) || $0 == "-"
                }
                let tail = String(String.UnicodeScalarView(sanitized))
                let rewritten = hostID + "." + (tail.isEmpty ? "extension" : tail)
                var mutable = info
                mutable["CFBundleIdentifier"] = rewritten
                let plist = try PropertyListSerialization.data(
                    fromPropertyList: mutable, format: .binary, options: 0)
                try plist.write(
                    to: destination.appendingPathComponent("Info.plist"),
                    options: .atomic)
                outcome.renamedExtensions.append(
                    Outcome.RenamedExtension(from: originalID, to: rewritten))
            }
        }
        // Every Mach-O inside the payload: executable bit,
        // substrate-path rewrite, missing-dependency weakening.
        let binaries = machOBinaries(in: destination)
        for binary in binaries {
            var data = try Data(contentsOf: binary)
            var changed = false
            // Point jailbreak-path substrate references at the
            // copy injected under Frameworks/ when the
            // replacement fits the existing command.
            var replacements: [String: String] = [:]
            for dependency in record.dependencies {
                let base = dependency.baseName
                if dependency.installName.hasPrefix("/Library/")
                    || dependency.installName.hasPrefix("/var/jb/")
                    || dependency.installName.hasPrefix("/usr/lib/libsubstrate")
                    || dependency.installName.hasPrefix("/usr/lib/libellekit") {
                    replacements[dependency.installName] =
                        "@executable_path/Frameworks/\(base)"
                }
            }
            if try PluginMachO.rewriteInstallNames(
                in: &data, replacements: replacements,
                name: binary.lastPathComponent) {
                changed = true
            }
            if weakDowngradeMissing,
               try PluginMachO.weakenLoadCommands(
                   in: &data, installNames: missingNames,
                   name: binary.lastPathComponent) {
                changed = true
            }
            if changed {
                try data.write(to: binary, options: .atomic)
            }
            try fm.setAttributes([.posixPermissions: 0o755],
                                 ofItemAtPath: binary.path)
        }
    }

    /// Mach-O files inside a payload (the file itself for a
    /// dylib; bundle executables and nested dylibs otherwise).
    static func machOBinaries(in url: URL) -> [URL] {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return []
        }
        if !isDirectory.boolValue {
            return isMachOFile(url) ? [url] : []
        }
        var result: [URL] = []
        if let info = try? bundleInfo(at: url, name: url.lastPathComponent),
           let executable = info["CFBundleExecutable"] as? String {
            let candidate = url.appendingPathComponent(executable)
            if isMachOFile(candidate) { result.append(candidate) }
        }
        if let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let file as URL in enumerator
            where file.pathExtension.lowercased() == "dylib" {
                if isMachOFile(file), !result.contains(file) {
                    result.append(file)
                }
            }
        }
        return result
    }

    static func isMachOFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else {
            return false
        }
        let magic = UInt32(head[0]) | (UInt32(head[1]) << 8)
            | (UInt32(head[2]) << 16) | (UInt32(head[3]) << 24)
        return [0xFEED_FACE, 0xFEED_FACF, 0xBEBA_FECA, 0xBFBA_FECA]
            .contains(magic)
    }

    static func bundleInfo(at url: URL, name: String) throws -> [String: Any] {
        let plistURL = url.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(
                  from: data, format: nil) as? [String: Any] else {
            throw PluginInjectError.invalidBundle(name)
        }
        return info
    }
}
