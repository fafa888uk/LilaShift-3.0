// SPDX-License-Identifier: GPL-3.0-only
// Portable app preferences. Only the explicitly enumerated Aurora settings
// cross installations. No defaults-domain dump, paths, subscription records,
// credentials, device identifiers, consent or app-lock state.
import Foundation
import CoreFoundation

enum LilaPreferenceError: Error, Equatable {
    case missing, empty, oversized, unreadable, invalid, incompatible, checksum, invalidCurrent(LilaPreferenceField)
    case stale, busy, notificationsUnavailable, updateInProgress, couldNotSave
    case rolledBack, externalChange, recoveryRequired
}

enum LilaPreferenceField: String, CaseIterable, Codable, Sendable {
    case favorites, recent, shortcuts, grid, professional, toolOrder, hiddenTools
    case quotaReminders, automaticUpdates, wifiOnly

    var key: String {
        switch self {
        case .favorites: return LilaUsageStore.favoritesKey
        case .recent: return LilaUsageStore.recentKey
        case .shortcuts: return LilaUsageStore.shortcutsKey
        case .grid: return LilaUsageStore.gridKey
        case .professional: return LilaUsageStore.professionalModeKey
        case .toolOrder: return LilaUsageStore.toolsOrderKey
        case .hiddenTools: return LilaUsageStore.toolsHiddenKey
        case .quotaReminders: return "LilaShift.NetworkHub.QuotaRemindersEnabled"
        case .automaticUpdates: return "ota.autoCheckEnabled"
        case .wifiOnly: return "ota.wifiOnlyDownloads"
        }
    }

    var fallback: LilaPreferenceValue {
        switch self {
        case .favorites, .recent, .toolOrder, .hiddenTools: return .ids([])
        case .shortcuts: return .ids(LilaUsageStore.decode(LilaUsageStore.recommended))
        case .grid: return .toggle(LilaUsageStore.defaultGridEnabled)
        case .automaticUpdates: return .toggle(true)
        case .professional, .quotaReminders, .wifiOnly: return .toggle(false)
        }
    }

    func validate(_ value: LilaPreferenceValue) throws {
        switch (value, fallback) {
        case (.unset, _), (.toggle, .toggle): return
        case let (.ids(ids), .ids):
            guard ids.count <= LilaFeatureRegistry.all.count,
                  Set(ids).count == ids.count,
                  ids.allSatisfy({ LilaFeatureRegistry.feature(id: $0) != nil }),
                  self != .recent || ids.count <= LilaUsageStore.maxRecentCount,
                  self != .shortcuts || ids.count <= 4 else { throw LilaPreferenceError.invalid }
            if self == .shortcuts {
                let canonical = LilaFeatureRegistry.canonicalIDs(ids)
                guard LilaUsageStore.shortcuts(LilaUsageStore.encode(canonical)).map(\.id) == canonical
                else { throw LilaPreferenceError.invalid }
            }
        default: throw LilaPreferenceError.invalid
        }
    }
}

enum LilaPreferenceValue: Codable, Equatable, Sendable {
    // An absent preference and a deliberate empty shortcut list differ.
    case unset
    case ids([String])
    case toggle(Bool)

    var migrated: Self {
        if case let .ids(ids) = self { return .ids(LilaFeatureRegistry.canonicalIDs(ids)) }
        return self
    }
}

struct LilaPreferenceSnapshot: Equatable, Sendable {
    typealias Field = LilaPreferenceField
    var values: [Field: LilaPreferenceValue] = [:]

    subscript(_ field: Field) -> LilaPreferenceValue {
        get { values[field] ?? .unset }
        set { values[field] = newValue == .unset ? nil : newValue }
    }

    func enabled(_ field: Field) -> Bool {
        if case let .toggle(enabled) = self[field] { return enabled }
        return field.fallback == .toggle(true)
    }
}

struct LilaPreferenceBackup: Codable, Sendable {
    typealias Field = LilaPreferenceField
    static let maxBytes = 128 * 1024

    struct Entry: Codable, Sendable {
        let field: Field
        let value: LilaPreferenceValue
    }

    struct Payload: Codable, Sendable {
        let format: String
        let version: Int
        let appVersion: String
        let build: String
        let created: Int64
        let entries: [Entry]
    }

    let payload: Payload
    let sha256: String

    // SHA-256 detects damage. It neither authenticates the author nor
    // encrypts the file. Use a canonical, closed schema in both directions.
    private static func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func data(for snapshot: LilaPreferenceSnapshot, now: Date = Date()) throws -> Data {
        let payload = Payload(
            format: "LilaShift.Preferences", version: 1,
            appVersion: LilaResources.marketingVersion ?? "0",
            build: LilaResources.buildNumber ?? "0",
            created: Int64(now.timeIntervalSince1970),
            entries: Field.allCases.map { Entry(field: $0, value: snapshot[$0]) }
        )
        let digest = BackupEngine.sha256Hex(of: try canonicalData(payload))
        let data = try canonicalData(Self(payload: payload, sha256: digest))
        _ = try decode(data)
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard !data.isEmpty else { throw LilaPreferenceError.empty }
        guard data.count <= maxBytes else { throw LilaPreferenceError.oversized }
        guard let archive = try? JSONDecoder().decode(Self.self, from: data),
              archive.payload.format == "LilaShift.Preferences" else { throw LilaPreferenceError.invalid }
        let payload = archive.payload
        guard payload.version == 1 else { throw LilaPreferenceError.incompatible }
        guard archive.sha256 == BackupEngine.sha256Hex(of: try canonicalData(payload))
        else { throw LilaPreferenceError.checksum }
        // Reject extra/duplicate keys and records, even where a decoder
        // would silently drop one. No field in this format is optional.
        guard try canonicalData(archive) == data, payload.entries.map(\.field) == Field.allCases,
              (0...253402300799).contains(payload.created),
              [payload.appVersion, payload.build].allSatisfy({ component in
                  (1...32).contains(component.utf8.count) &&
                  component.utf8.allSatisfy { (48...57).contains($0) || $0 == 46 }
              }) else { throw LilaPreferenceError.invalid }
        for entry in payload.entries { try entry.field.validate(entry.value) }
        return archive
    }

    var snapshot: LilaPreferenceSnapshot {
        var result = LilaPreferenceSnapshot()
        for entry in payload.entries { result[entry.field] = entry.value.migrated }
        return result
    }
}

struct LilaPreferencePreview: Sendable {
    let before: LilaPreferenceSnapshot
    let archive: LilaPreferenceBackup
    fileprivate init(before: LilaPreferenceSnapshot, archive: LilaPreferenceBackup) {
        self.before = before
        self.archive = archive
    }
    var after: LilaPreferenceSnapshot { archive.snapshot }
    var changes: [LilaPreferenceField] {
        let target = after
        return LilaPreferenceField.allCases.filter { before[$0] != target[$0] }
    }
}

// All local snapshots stay in the app's own Application Support. Imported
// files contribute no destination, filename, defaults key or deletion path.
actor LilaPreferenceFiles {
    struct LocalCopy: Identifiable, Sendable {
        let id: UUID
        let date: Date
    }

    private let directory: URL

    init(directory: URL = AppDirectories.applicationSupport.appendingPathComponent("LilaPreferences", isDirectory: true)) {
        self.directory = directory
    }

    private func location(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    private func ensureDirectory() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let flags = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard flags.isDirectory == true, flags.isSymbolicLink != true else {
            throw LilaPreferenceError.unreadable
        }
    }

    func list() throws -> [LocalCopy] {
        try ensureDirectory()
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
        return try urls.compactMap { url -> LocalCopy? in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == location(id).lastPathComponent else { return nil }
            let date = try url.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast
            return LocalCopy(id: id, date: date)
        }.sorted { $0.date > $1.date }
    }

    func remove(_ copy: LocalCopy) throws {
        try ensureDirectory()
        let url = location(copy.id)
        let flags = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true,
              (flags.creationDate ?? .distantPast) == copy.date else { throw LilaPreferenceError.stale }
        try FileManager.default.removeItem(at: url)
    }

    // Keep JSON validation and hashing off the main actor. A canceled
    // picker/preview must not present stale data on a later appearance.
    func export(_ snapshot: LilaPreferenceSnapshot) throws -> Data {
        try Task.checkCancellation()
        return try LilaPreferenceBackup.data(for: snapshot)
    }

    func validate(_ data: Data) throws -> LilaPreferenceBackup {
        try Task.checkCancellation()
        return try LilaPreferenceBackup.decode(data)
    }

    @discardableResult
    func save(_ snapshot: LilaPreferenceSnapshot) throws -> LocalCopy {
        let bytes = try export(snapshot)
        do {
            try ensureDirectory()
            let id = UUID()
            let url = location(id)
            try bytes.write(to: url, options: [.atomic, .completeFileProtection])
            guard try read(url) == bytes else { throw LilaPreferenceError.couldNotSave }
            let date = try url.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast
            return LocalCopy(id: id, date: date)
        } catch { throw LilaPreferenceError.couldNotSave }
    }

    func data(_ copy: LocalCopy) throws -> Data {
        let bytes = try localBytes(copy)
        _ = try validate(bytes)
        return bytes
    }

    fileprivate func localBytes(_ copy: LocalCopy) throws -> Data {
        try ensureDirectory()
        let url = location(copy.id)
        do {
            let date = try url.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast
            guard date == copy.date else { throw LilaPreferenceError.stale }
            return try read(url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw LilaPreferenceError.missing
        }
    }

    func importedData(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw LilaPreferenceError.unreadable }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { return try read(url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw LilaPreferenceError.missing
        }
    }

    private func read(_ url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        // A picker can hand us the same URL after its file has changed.
        // URL resource values may still contain the previous selection's size.
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size >= 0
        else { throw LilaPreferenceError.unreadable }
        guard size > 0 else { throw LilaPreferenceError.empty }
        guard size <= LilaPreferenceBackup.maxBytes else { throw LilaPreferenceError.oversized }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while bytes.count <= size {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: size + 1 - bytes.count), !chunk.isEmpty else { break }
            bytes.append(chunk)
        }
        let after = try FileManager.default.attributesOfItem(atPath: url.path)
        guard bytes.count == size,
              after[.type] as? FileAttributeType == .typeRegular,
              (after[.size] as? NSNumber)?.intValue == size,
              (attributes[.systemFileNumber] as? NSNumber) == (after[.systemFileNumber] as? NSNumber),
              (attributes[.modificationDate] as? Date) == (after[.modificationDate] as? Date)
        else { throw LilaPreferenceError.unreadable }
        return bytes
    }
}

// Serialize changes with the @AppStorage writers on the main actor.
// Disk I/O and notification authorization checks precede the synchronous
// comparison/write/readback interval. Never request permission on import.
@MainActor
final class LilaPreferenceStore {
    typealias Field = LilaPreferenceField
    typealias Value = LilaPreferenceValue
    static let shared = LilaPreferenceStore(defaults: .standard, files: LilaPreferenceFiles())
    let files: LilaPreferenceFiles
    private let defaults: UserDefaults
    private let afterWrite: ((Field) throws -> Void)?
    private var restoring = false

    init(defaults: UserDefaults, files: LilaPreferenceFiles, afterWrite: ((Field) throws -> Void)? = nil) {
        self.defaults = defaults
        self.files = files
        self.afterWrite = afterWrite
    }

    private func current(_ field: Field) throws -> Value {
        guard let raw = defaults.object(forKey: field.key) else { return .unset }
        let value: Value
        if let string = raw as? String {
            let ids = LilaUsageStore.decode(string)
            guard LilaUsageStore.encode(ids) == string else { throw LilaPreferenceError.invalidCurrent(field) }
            value = .ids(ids)
        } else if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            value = .toggle(number.boolValue)
        } else {
            throw LilaPreferenceError.invalidCurrent(field)
        }
        do { try field.validate(value) } catch { throw LilaPreferenceError.invalidCurrent(field) }
        return value
    }

    func snapshot() throws -> LilaPreferenceSnapshot {
        var state = LilaPreferenceSnapshot()
        for field in Field.allCases { state[field] = try current(field) }
        return state
    }

    func preview(_ copy: LilaPreferenceFiles.LocalCopy) async throws -> LilaPreferencePreview {
        let bytes = try await files.localBytes(copy)
        return try await preview(bytes)
    }

    func preview(_ data: Data) async throws -> LilaPreferencePreview {
        let archive = try await files.validate(data)
        try Task.checkCancellation()
        return try recheck(archive)
    }

    // Retry only with the immutable archive validated for the previous preview.
    // No picker URL or unvalidated file contents survive the validation step.
    private func recheck(_ archive: LilaPreferenceBackup) throws -> LilaPreferencePreview {
        LilaPreferencePreview(before: try snapshot(), archive: archive)
    }

    func recheck(_ previous: LilaPreferencePreview) throws -> LilaPreferencePreview {
        try recheck(previous.archive)
    }

    private func write(_ value: Value, to field: Field) {
        // Respect the existing OTA scheduler and download policy. Isolated
        // suites (tests) never touch the real notification or update APIs.
        if defaults === UserDefaults.standard, field == .automaticUpdates || field == .wifiOnly {
            let center = OTAUpdateCenter.shared
            let enabled = value == .unset ? field.fallback == .toggle(true) : value == .toggle(true)
            let previous = field == .automaticUpdates ? center.store.autoCheckEnabled : center.store.wifiOnlyDownloads
            if previous != enabled {
                if field == .automaticUpdates { center.setAutomaticChecks(enabled) }
                else { center.setWiFiOnly(enabled) }
                // A policy setter can notify observers synchronously. Only
                // remove an explicit fallback that the setter just wrote.
                guard value == .unset, (try? current(field)) == field.fallback else { return }
            }
        }
        switch value {
        case .unset: defaults.removeObject(forKey: field.key)
        case .ids(let ids): defaults.set(LilaUsageStore.encode(ids), forKey: field.key)
        case .toggle(let enabled): defaults.set(enabled, forKey: field.key)
        }
    }

    func restore(_ preview: LilaPreferencePreview) async throws {
        guard !restoring else { throw LilaPreferenceError.busy }
        restoring = true
        defer { restoring = false }
        let before = preview.before
        let target = preview.after
        let changes = preview.changes
        guard try snapshot() == before else { throw LilaPreferenceError.stale }
        guard !changes.isEmpty else { return }
        let remindersChanged = before.enabled(.quotaReminders) != target.enabled(.quotaReminders)
        let live = defaults === UserDefaults.standard
        if live, remindersChanged, target.enabled(.quotaReminders) {
            guard await NetworkHubQuotaReminders.available() else {
                throw LilaPreferenceError.notificationsUnavailable
            }
        }
        try Task.checkCancellation()
        try await files.save(before)
        try Task.checkCancellation()
        guard try snapshot() == before else { throw LilaPreferenceError.stale }
        if live, before.enabled(.wifiOnly) != target.enabled(.wifiOnly) {
            let center = OTAUpdateCenter.shared
            guard !center.isDownloading, center.transferPhase.allowsStart || center.transferPhase == .completed else {
                throw LilaPreferenceError.updateInProgress
            }
        }

        // No suspension while updating preferences. On failure, only undo
        // writes whose value still belongs to this restore. Every attempt
        // retains its own verified snapshot, including failed rollbacks.
        var written: [Field] = []
        do {
            for field in changes {
                guard try current(field) == before[field] else { throw LilaPreferenceError.stale }
                write(target[field], to: field)
                written.append(field)
                try afterWrite?(field)
                guard try current(field) == target[field] else { throw LilaPreferenceError.stale }
            }
            guard try snapshot() == target else { throw LilaPreferenceError.stale }
        } catch {
            var failed = false
            for field in written.reversed() {
                guard let actual = try? current(field) else { failed = true; continue }
                if actual == before[field] { continue }
                guard actual == target[field] else { continue }
                write(before[field], to: field)
                if (try? current(field)) != before[field] { failed = true }
            }
            if failed { throw LilaPreferenceError.recoveryRequired }
            if (try? snapshot()) != before { throw LilaPreferenceError.externalChange }
            throw LilaPreferenceError.rolledBack
        }
        if live, remindersChanged, !target.enabled(.quotaReminders) {
            await NetworkHubQuotaReminders.disable()
        }
    }
}
