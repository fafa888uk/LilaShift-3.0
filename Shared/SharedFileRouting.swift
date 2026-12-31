// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Type dispatch for every file that reaches LilaShift from outside:
/// the share extension, Files "open in", or a document URL.
///
/// Before this routing existed, anything that was not a wallpaper pack
/// or a network configuration fell into the MobileGestalt plist inbox,
/// so sharing an IPA, a .p12 certificate, a provisioning profile or a
/// GPX route failed with a MobileGestalt CacheExtra error. The
/// classifier is pure logic (name + declared type identifiers) so the
/// dispatch table is unit-testable without a device; the extension
/// wins over the declared type because senders routinely label files
/// with a generic type (an IPA as a zip, a GPX as XML, a .p12 as
/// public.data).
enum SharedFileKind: String, CaseIterable, Codable, Sendable {
    case mobileGestaltPlist
    case wallpaper
    case network
    case ipa
    case certificate
    case profile
    case teamKey
    case gpx
    case unknown

    /// Kinds delivered to the signing centre through the routed inbox.
    var isSigningMaterial: Bool {
        switch self {
        case .ipa, .certificate, .profile, .teamKey: true
        default: false
        }
    }

    /// Kinds that travel through the routed inbox instead of the
    /// dedicated plist / wallpaper / sealed-network queues.
    var usesRoutedInbox: Bool {
        switch self {
        case .ipa, .certificate, .profile, .teamKey, .gpx, .network: true
        case .mobileGestaltPlist, .wallpaper, .unknown: false
        }
    }

    var byteLimit: Int {
        switch self {
        // Matches the signing centre's IPA import budget
        // (SigningArchive.maxIPAFileBytes) so a package the main
        // app would accept is not refused while staging or
        // claiming it through the routed inbox.
        case .ipa: 2 << 30
        case .certificate, .profile, .teamKey: 4 * 1024 * 1024
        case .gpx: 32 * 1024 * 1024
        case .network: SharedNetworkInbox.maxBytes
        case .mobileGestaltPlist: SharedPlistInbox.maximumByteCount
        case .wallpaper: SharedPlistInbox.maximumWallpaperByteCount
        case .unknown: 0
        }
    }

    static func classify(name: String, typeIdentifiers: [String] = []) -> SharedFileKind {
        let ext = (name.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).pathExtension.lowercased()
        switch ext {
        case "plist", "xml": return .mobileGestaltPlist
        case "tendies", "tendis", "zip": return .wallpaper
        case "yaml", "yml", "json", "txt", "lilanodes", "conf": return .network
        case "ipa": return .ipa
        case "p12", "pfx", "cer": return .certificate
        case "mobileprovision", "provisionprofile": return .profile
        case "p8": return .teamKey
        case "gpx": return .gpx
        default: break
        }
        // No (or an unrecognised) extension: fall back to the declared
        // types. A generic public.data / public.item label proves
        // nothing and stays unknown, never MobileGestalt.
        let declared = typeIdentifiers.map { $0.lowercased() }
        // An item provider can advertise several representations. A generic
        // zip, XML or text representation is not a better answer than IPA,
        // GPX or a configuration declared by the sender.
        for identifier in declared {
            switch identifier {
            case "com.fafa.lilashift.ipa", "com.apple.itunes.ipa": return .ipa
            case "com.fafa.lilashift.pkcs12", "com.rsa.pkcs-12",
                 "com.fafa.lilashift.certificate", "public.x509-certificate": return .certificate
            case "com.fafa.lilashift.mobileprovision", "com.apple.mobileprovision": return .profile
            case "com.fafa.lilashift.teamkey": return .teamKey
            case "com.topografix.gpx", "com.fafa.lilashift.gpx": return .gpx
            case "com.fafa.lilashift.network-config": return .network
            case "com.fafa.lilashift.aurora.wallpaper", "com.huami.gestaltx.wallpaper": return .wallpaper
            default: continue
            }
        }
        for identifier in declared {
            switch identifier {
            case "com.apple.property-list": return .mobileGestaltPlist
            case "public.zip-archive": return .wallpaper
            case "public.yaml", "public.json", "public.plain-text": return .network
            default: continue
            }
        }
        return .unknown
    }

    /// Keep a specific filename over a temporary representation name.
    /// A missing extension is different from an explicit incompatible one.
    static func resolve(suggestedName: String?, fileName: String,
                        typeIdentifiers: [String]) -> (kind: SharedFileKind, name: String) {
        let suggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let actual = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = [suggested, actual].filter { !$0.isEmpty }
        let declared = classify(name: "", typeIdentifiers: typeIdentifiers)
        for name in names {
            let kind = classify(name: name)
            let ext = (name as NSString).pathExtension.lowercased()
            if kind != .unknown && !["zip", "xml", "txt"].contains(ext) { return (kind, name) }
        }
        let best = names.first ?? "shared"
        if declared == .ipa && names.contains(where: { ($0 as NSString).pathExtension.lowercased() == "zip" }) {
            return (.ipa, best)
        }
        if declared == .gpx && names.contains(where: { ($0 as NSString).pathExtension.lowercased() == "xml" }) {
            return (.gpx, best)
        }
        for name in names {
            let kind = classify(name: name)
            if kind != .unknown { return (kind, name) }
        }
        if declared == .certificate && typeIdentifiers.contains(where: {
            ["com.fafa.lilashift.certificate", "public.x509-certificate"].contains($0.lowercased())
        }) {
            return (.certificate, best + ".cer")
        }
        return (declared, best)
    }
}

/// Durable handoff for routed kinds (signing material, GPX, and
/// network files opened directly in the app, which have no sealed
/// share envelope). The share extension writes into the App Group
/// container; a direct document open writes into the app container.
/// Read the exact entry the user selected; acknowledge only after the
/// destination accepts it. A cancellation or failure leaves it available
/// for retry. Entries expire after 24 hours.
enum SharedRoutedInbox {
    static let notification = Notification.Name("LilaShift.sharedRoutedFile")
    private static let retention: TimeInterval = 24 * 3600

    struct Entry: Codable, Identifiable, Sendable {
        let id: UUID
        let kind: SharedFileKind
        let name: String
        let created: Date
        let byteCount: Int
        /// Inbox directory holding this entry; not persisted.
        var directory: URL? = nil
        private enum CodingKeys: String, CodingKey { case id, kind, name, created, byteCount }
    }

    enum InboxError: LocalizedError {
        case unsupported
        case tooLarge
        case unavailable
        var errorDescription: String? {
            switch self {
            case .unsupported:
                SharedLocalization.localized(
                    "This file type is not supported. Share a MobileGestalt plist, an IPA, a .p12 certificate, a provisioning profile, a GPX route, a network configuration, or a wallpaper pack.")
            case .tooLarge:
                SharedLocalization.localized("The shared file is too large to import.")
            case .unavailable:
                SharedLocalization.localized(
                    "Sign LilaShift and its share extension with the same App Group, then try again.")
            }
        }
    }

    /// Containers scanned for pending entries, most specific first.
    private static var roots: [URL] {
        var result = InstalledAppGroups.shareContainers
        if Bundle.main.bundleURL.pathExtension != "appex",
           let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first {
            result.append(support)
        }
        return result
    }

    private static func folder(in root: URL, kind: SharedFileKind) -> URL {
        root.appendingPathComponent("GestaltX/RoutedInbox", isDirectory: true)
            .appendingPathComponent(SharedAppGroups.hostBundleIdentifier, isDirectory: true)
            .appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    /// Copy `source` into the first writable container. The caller
    /// keeps ownership of `source`; only the copy is queued.
    @discardableResult
    static func stage(_ source: URL, kind: SharedFileKind, name: String) throws -> Entry {
        guard kind.usesRoutedInbox else { throw InboxError.unsupported }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw InboxError.unsupported
        }
        if let size = values.fileSize, size > kind.byteLimit { throw InboxError.tooLarge }
        var firstError: Error?
        for root in roots {
            do { return try publish(source, kind: kind, name: name, in: root) }
            catch { if firstError == nil { firstError = error } }
        }
        throw firstError ?? InboxError.unavailable
    }

    private static func publish(_ source: URL, kind: SharedFileKind, name: String, in root: URL) throws -> Entry {
        let fm = FileManager.default
        let parent = folder(in: root, kind: kind)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let id = UUID()
        let staging = parent.appendingPathComponent(".\(id.uuidString).pending", isDirectory: true)
        let published = parent.appendingPathComponent(id.uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        do {
            let normalized = displayName(name, kind: kind)
            let ext = (normalized as NSString).pathExtension.lowercased()
            let payload = staging.appendingPathComponent(ext.isEmpty ? "payload" : "payload.\(ext)")
            let count = try copyLimited(source, to: payload, limit: kind.byteLimit)
            let entry = Entry(id: id, kind: kind, name: normalized,
                              created: Date(), byteCount: count, directory: published)
            let metadata = try JSONEncoder().encode(entry)
            try metadata.write(to: staging.appendingPathComponent("entry.json"),
                               options: [.atomic, .completeFileProtection])
            let saved = try SharedPlistInbox.readAttachment(at: staging.appendingPathComponent("entry.json"),
                                                           limit: metadata.count)
            let facts = try payload.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard saved == metadata, facts.fileSize == count,
                  facts.isRegularFile == true, facts.isSymbolicLink != true else { throw InboxError.unavailable }
            try fm.moveItem(at: staging, to: published)
            return entry
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    private static func copyLimited(_ source: URL, to destination: URL, limit: Int) throws -> Int {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil,
                                             attributes: [.posixPermissions: 0o600,
                                                          .protectionKey: FileProtectionType.complete]) else {
            throw InboxError.unavailable
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var total = 0
        while let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty {
            total += chunk.count
            guard total <= limit else { throw InboxError.tooLarge }
            try output.write(contentsOf: chunk)
        }
        guard total > 0 else { throw InboxError.unsupported }
        return total
    }

    /// Pending entries of the given kinds, oldest first. Expired
    /// entries are deleted while scanning.
    static func pending(kinds: [SharedFileKind], now: Date = Date()) -> [Entry] {
        (try? scan(in: roots, kinds: kinds, now: now, requireComplete: false)) ?? []
    }

    static func clearPendingNetworks() throws {
        let entries = try scan(in: roots, kinds: [.network], now: Date(), requireComplete: true)
        guard discardNetworkEntries(entries) else { throw InboxError.unavailable }
    }

    /// Normal previews can show the other readable items. For explicit
    /// erasure a failed scan must never be reported as an empty queue.
    static func scan(in containers: [URL], kinds: [SharedFileKind],
                     now: Date, requireComplete: Bool) throws -> [Entry] {
        let fm = FileManager.default
        var result: [Entry] = []
        for root in containers {
            for kind in kinds {
                let parent = folder(in: root, kind: kind)
                let children: [URL]
                do {
                    let facts = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard facts.isDirectory == true, facts.isSymbolicLink != true else { throw InboxError.unsupported }
                    children = try fm.contentsOfDirectory(
                        at: parent, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                    continue
                } catch {
                    if requireComplete { throw error }
                    continue
                }
                for child in children {
                    guard UUID(uuidString: child.lastPathComponent) != nil else { continue }
                    guard let folderInfo = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                          folderInfo.isDirectory == true, folderInfo.isSymbolicLink != true,
                          let data = try? SharedPlistInbox.readAttachment(
                            at: child.appendingPathComponent("entry.json"), limit: 16 * 1024),
                          var entry = try? JSONDecoder().decode(Entry.self, from: data),
                          entry.kind == kind, entry.id.uuidString == child.lastPathComponent
                    else {
                        if requireComplete { throw InboxError.unsupported }
                        continue
                    }
                    if !requireComplete && now.timeIntervalSince(entry.created) > retention {
                        try? fm.removeItem(at: child)
                        continue
                    }
                    entry.directory = child
                    result.append(restoringLegacySuffix(entry))
                }
            }
        }
        return result.sorted {
            $0.created == $1.created ? $0.id.uuidString < $1.id.uuidString : $0.created < $1.created
        }
    }

    /// Older builds kept only the first 200 characters of the display
    /// name but stored the file under its original suffix. Recover that
    /// suffix in memory only for an unambiguous, same-kind payload. All
    /// size, directory and symlink checks still run in payload(for:).
    static func restoringLegacySuffix(_ entry: Entry) -> Entry {
        guard entry.name.count == 200, entry.kind.usesRoutedInbox,
              (entry.name as NSString).lastPathComponent == entry.name,
              let directory = entry.directory,
              directory.lastPathComponent == entry.id.uuidString,
              directory.deletingLastPathComponent().lastPathComponent == entry.kind.rawValue,
              let items = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return entry }
        let payloads = items.filter { $0 == "payload" || $0.hasPrefix("payload.") }
        guard payloads.count == 1, let file = payloads.first,
              SharedFileKind.classify(name: file) == entry.kind else { return entry }
        let ext = (file as NSString).pathExtension.lowercased()
        guard file == "payload." + ext, (entry.name as NSString).pathExtension.lowercased() != ext
        else { return entry }
        return Entry(id: entry.id, kind: entry.kind,
                     name: displayName(entry.name + "." + ext, kind: entry.kind),
                     created: entry.created, byteCount: entry.byteCount, directory: directory)
    }

    /// Staged payloads are immutable. Passing their URL directly to the
    /// destination avoids an extra temporary copy (up to 2 GiB per IPA).
    static func payload(for entry: Entry) throws -> URL {
        guard let directory = entry.directory,
              entry.kind.usesRoutedInbox,
              directory.lastPathComponent == entry.id.uuidString,
              directory.deletingLastPathComponent().lastPathComponent == entry.kind.rawValue,
              entry.byteCount > 0, entry.byteCount <= entry.kind.byteLimit,
              (entry.name as NSString).lastPathComponent == entry.name,
              entry.name != ".", entry.name != ".." else { throw InboxError.unsupported }
        let parent = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard parent.isDirectory == true, parent.isSymbolicLink != true else { throw InboxError.unsupported }
        let ext = (entry.name as NSString).pathExtension.lowercased()
        let file = directory.appendingPathComponent(ext.isEmpty ? "payload" : "payload.\(ext)")
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              values.fileSize == entry.byteCount else { throw InboxError.unsupported }
        return file
    }

    /// Idempotent acknowledgement. A failed removal is not an import
    /// failure: callers must keep the entry visible and explain the retry.
    @discardableResult
    static func discard(_ entry: Entry) -> Bool {
        guard entry.kind.usesRoutedInbox, let directory = entry.directory,
              directory.lastPathComponent == entry.id.uuidString,
              directory.deletingLastPathComponent().lastPathComponent == entry.kind.rawValue else { return false }
        do {
            let facts = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard facts.isDirectory == true, facts.isSymbolicLink != true else { return false }
            try FileManager.default.removeItem(at: directory)
            return true
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            return true
        } catch {
            return false
        }
    }

    /// Erasing the network library includes all queued network files, not
    /// only the first visible card. Never touch signing or location entries.
    static func discardNetworkEntries(_ entries: [Entry]) -> Bool {
        var removed = true
        for entry in entries where entry.kind == .network {
            if !discard(entry) { removed = false }
        }
        return removed
    }

    /// File providers may omit a suffix or supply hundreds of multibyte
    /// characters. Bound the *stem* in UTF-8, never the recognized suffix.
    static func displayName(_ name: String, kind: SharedFileKind) -> String {
        let leaf = (name as NSString).lastPathComponent
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ext: String
        if SharedFileKind.classify(name: leaf) == kind, kind.usesRoutedInbox {
            ext = (leaf as NSString).pathExtension.lowercased()
        } else {
            switch kind {
            case .ipa: ext = "ipa"
            case .certificate: ext = "p12"
            case .profile: ext = "mobileprovision"
            case .teamKey: ext = "p8"
            case .gpx: ext = "gpx"
            case .network: ext = "yaml"
            default: return "shared"
            }
        }
        let base = (leaf as NSString).deletingPathExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        var stem = ""
        var remaining = 200 - ext.utf8.count - 1
        for c in base {
            remaining -= String(c).utf8.count
            if remaining < 0 { break }
            stem.append(c)
        }
        return (stem.isEmpty ? "shared" : stem) + "." + ext
    }
}
