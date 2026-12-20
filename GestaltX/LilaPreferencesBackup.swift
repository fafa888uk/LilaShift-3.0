// SPDX-License-Identifier: GPL-3.0-only
// Portable app preferences. Only the explicitly enumerated Aurora settings
// cross installations. No defaults-domain dump, paths, subscription records,
// credentials, device identifiers, consent or app-lock state.
import Foundation
import CoreFoundation

enum LilaPreferenceError: Error, Equatable {
    case missing, empty, oversized, unreadable, invalid, incompatible, checksum, invalidCurrent(LilaPreferenceField)
    case stale, sourceChanged, busy, notificationsUnavailable, updateInProgress, couldNotSave
    case rolledBack, externalChange, recoveryRequired, changedAfterRestore, journalCleanup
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
                // Accept any visible feature, including ones that
                // have since moved into the home common eight:
                // older backups must still restore. The home UI
                // filters common entries out of the shortcut row
                // at display time instead.
                let canonical = LilaFeatureRegistry.canonicalIDs(ids)
                let visibleIDs = Set(LilaFeatureRegistry.visible.map(\.id))
                guard canonical.allSatisfy({ visibleIDs.contains($0) })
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
    // A picked document is a validated, in-memory import. A local preview
    // also binds to the copy so a moved or replaced backup cannot be used.
    fileprivate let localCopy: LilaPreferenceFiles.LocalCopy?
    fileprivate init(before: LilaPreferenceSnapshot, archive: LilaPreferenceBackup,
                     localCopy: LilaPreferenceFiles.LocalCopy?) {
        self.before = before
        self.archive = archive
        self.localCopy = localCopy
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
    struct LocalCopy: Identifiable, Equatable, Sendable {
        let id: UUID
        let date: Date
        fileprivate let origin: URL
        fileprivate let fileNumber: UInt64
        fileprivate let modified: Date
        fileprivate let size: UInt64
    }

    // Do not hash the whole library on every refresh. Pin the exact contents
    // of the chosen row *before* presenting the destructive confirmation.
    struct PendingDeletion: Sendable {
        let copy: LocalCopy
        fileprivate let digest: String
    }

    /// A restore that was prepared (pre-restore backup saved) but
    /// never confirmed finished — the app was killed or crashed
    /// mid-restore. Surfaced on next launch instead of silently
    /// leaving preferences half-restored.
    struct PendingRestore: Sendable {
        let before: LilaPreferenceSnapshot
        let beforeData: Data
        let targetDigest: String
        let created: Date
    }

    private struct RestoreJournal: Codable {
        let before: Data
        let targetDigest: String
        let created: Int64
    }

    private let directory: URL
    private var journalURL: URL { directory.appendingPathComponent("RestoreJournal.json") }

    init(directory: URL = AppDirectories.applicationSupport.appendingPathComponent("LilaPreferences", isDirectory: true)) {
        self.directory = directory
    }

    private func location(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    private func ensureDirectory() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let flags = try manager.attributesOfItem(atPath: directory.path)
        guard flags[.type] as? FileAttributeType == .typeDirectory else {
            throw LilaPreferenceError.unreadable
        }
    }

    // Use fresh attributes; cached URL values and creation time alone can
    // survive an in-place edit or a replacement by a file provider.
    private func identify(_ id: UUID) throws -> LocalCopy {
        let attributes = try FileManager.default.attributesOfItem(atPath: location(id).path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let fileNumber = attributes[.systemFileNumber] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber
        else { throw LilaPreferenceError.unreadable }
        return LocalCopy(id: id, date: attributes[.creationDate] as? Date ?? modified,
                         origin: directory.standardizedFileURL, fileNumber: fileNumber.uint64Value,
                         modified: modified, size: size.uint64Value)
    }

    func list() throws -> [LocalCopy] {
        try ensureDirectory()
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [])
        return try urls.compactMap { url -> LocalCopy? in
            try Task.checkCancellation()
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  url.lastPathComponent == location(id).lastPathComponent else { return nil }
            do { return try identify(id) }
            catch LilaPreferenceError.unreadable { return nil } // Not a regular backup.
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return nil // Removed between enumeration and inspection.
            }
        }.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
    }

    func prepareDeletion(_ copy: LocalCopy) throws -> PendingDeletion {
        let bytes = try localBytes(copy, allowEmpty: true)
        return PendingDeletion(copy: copy, digest: BackupEngine.sha256Hex(of: bytes))
    }

    func remove(_ request: PendingDeletion) throws {
        try Task.checkCancellation()
        guard request.copy.origin == directory.standardizedFileURL else { throw LilaPreferenceError.stale }
        let url = location(request.copy.id)
        var coordinatorError: NSError?
        var result: Result<Void, Error> = .failure(LilaPreferenceError.unreadable)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinatorError) { current in
            result = Result {
                guard current.resolvingSymlinksInPath() == url.resolvingSymlinksInPath(),
                      try self.prepareDeletion(request.copy).digest == request.digest else {
                    throw LilaPreferenceError.stale
                }
                try Task.checkCancellation()
                try FileManager.default.removeItem(at: current)
            }
        }
        if let coordinatorError { throw coordinatorError }
        try result.get()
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
            // Publish a verified new file, never replace an existing copy.
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("LilaPreferences-\(id.uuidString).pending")
            try Task.checkCancellation()
            try bytes.write(to: staging, options: [.withoutOverwriting, .completeFileProtection])
            var published = false
            defer {
                // Cancellation can race the first read. Clean up only our
                // unchanged staging bytes, never a replacement or directory.
                if !published, (try? read(staging, checkCancellation: false)) == bytes {
                    try? FileManager.default.removeItem(at: staging)
                }
            }
            guard try read(staging) == bytes else { throw LilaPreferenceError.couldNotSave }
            try FileManager.default.moveItem(at: staging, to: url)
            published = true
            do {
                guard try read(url) == bytes else { throw LilaPreferenceError.couldNotSave }
                return try identify(id)
            } catch {
                // Never leave a listed backup whose bytes do not
                // verify: record and reality must agree. The UUID
                // name is ours alone, so removing it cannot delete
                // anyone else's file.
                try? FileManager.default.removeItem(at: url)
                throw LilaPreferenceError.couldNotSave
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch { throw LilaPreferenceError.couldNotSave }
    }

    func data(_ copy: LocalCopy) throws -> Data {
        let bytes = try localBytes(copy)
        _ = try validate(bytes)
        return bytes
    }

    func archive(_ copy: LocalCopy) throws -> LilaPreferenceBackup {
        try validate(localBytes(copy))
    }

    // Keep source verification and the pre-write backup in one file-actor
    // turn. A second window cannot delete the source between these checks.
    func prepareRestore(_ plan: LilaPreferencePreview) throws {
        // An existing journal is the only record of an interrupted
        // restore: a new restore must not silently overwrite it
        // (a corrupt one included — pendingRestore throws). Two
        // continuations may replace it: resuming the same restore
        // (same target, same pre-restore state), and restoring back
        // to the interrupted restore's pre-state, which is exactly
        // what the pending section offers.
        if let pending = try pendingRestore() {
            let resumesSame = pending.targetDigest == plan.archive.sha256
                && pending.before == plan.before
            let returnsToPendingBefore = plan.after == pending.before
            guard resumesSame || returnsToPendingBefore else {
                throw LilaPreferenceError.recoveryRequired
            }
        }
        if let copy = plan.localCopy {
            do {
                guard try archive(copy).sha256 == plan.archive.sha256 else { throw LilaPreferenceError.sourceChanged }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw LilaPreferenceError.sourceChanged
            }
        }
        try save(plan.before)
        // Journal the in-flight restore before any preference is
        // written. If the app dies mid-restore, the next launch can
        // show exactly what was interrupted and offer the
        // pre-restore state; a journal that cannot be written stops
        // the restore here, before anything changes.
        let journal = RestoreJournal(before: try export(plan.before),
                                     targetDigest: plan.archive.sha256,
                                     created: Int64(Date().timeIntervalSince1970))
        do {
            try ensureDirectory()
            let bytes = try JSONEncoder().encode(journal)
            try bytes.write(to: journalURL, options: [.atomic, .completeFileProtection])
            guard try Data(contentsOf: journalURL) == bytes else {
                throw LilaPreferenceError.couldNotSave
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch { throw LilaPreferenceError.couldNotSave }
    }

    func pendingRestore() throws -> PendingRestore? {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return nil }
        // A corrupt journal is surfaced, never silently dropped: it
        // is the only record that a restore was interrupted.
        let bytes: Data
        do { bytes = try Data(contentsOf: journalURL) }
        catch { throw LilaPreferenceError.unreadable }
        guard let journal = try? JSONDecoder().decode(RestoreJournal.self, from: bytes),
              let archive = try? validate(journal.before) else {
            throw LilaPreferenceError.unreadable
        }
        return PendingRestore(before: archive.snapshot, beforeData: journal.before,
                              targetDigest: journal.targetDigest,
                              created: Date(timeIntervalSince1970: TimeInterval(journal.created)))
    }

    /// Clear the journal after a verified finish (or a verified
    /// rollback). A journal for a different restore is left alone.
    func finishRestore(targetDigest: String) throws {
        guard let pending = try pendingRestore() else { return }
        guard pending.targetDigest == targetDigest else { throw LilaPreferenceError.stale }
        try FileManager.default.removeItem(at: journalURL)
        guard !FileManager.default.fileExists(atPath: journalURL.path) else {
            throw LilaPreferenceError.journalCleanup
        }
    }

    /// The user confirmed the current preferences are intended;
    /// drop the interrupted-restore record without changing them.
    func dismissPendingRestore() throws {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        try FileManager.default.removeItem(at: journalURL)
        guard !FileManager.default.fileExists(atPath: journalURL.path) else {
            throw LilaPreferenceError.journalCleanup
        }
    }

    private func localBytes(_ copy: LocalCopy, allowEmpty: Bool = false) throws -> Data {
        try Task.checkCancellation()
        guard copy.origin == directory.standardizedFileURL else { throw LilaPreferenceError.stale }
        try ensureDirectory()
        let url = location(copy.id)
        do {
            guard try identify(copy.id) == copy else { throw LilaPreferenceError.stale }
            let bytes = try read(url, allowEmpty: allowEmpty)
            guard try identify(copy.id) == copy else { throw LilaPreferenceError.stale }
            return bytes
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw LilaPreferenceError.missing
        }
    }

    func verifyExport(_ url: URL, expected: Data) throws {
        let bytes = try importedData(url)
        guard bytes == expected else { throw LilaPreferenceError.checksum }
        _ = try validate(bytes)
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

    private func read(_ url: URL, allowEmpty: Bool = false, checkCancellation: Bool = true) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        // A picker can hand us the same URL after its file has changed.
        // URL resource values may still contain the previous selection's size.
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size >= 0
        else { throw LilaPreferenceError.unreadable }
        guard size > 0 || allowEmpty else { throw LilaPreferenceError.empty }
        guard size <= LilaPreferenceBackup.maxBytes else { throw LilaPreferenceError.oversized }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while bytes.count <= size {
            if checkCancellation { try Task.checkCancellation() }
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
        let archive = try await files.archive(copy)
        try Task.checkCancellation()
        return LilaPreferencePreview(before: try snapshot(), archive: archive, localCopy: copy)
    }

    func preview(_ data: Data) async throws -> LilaPreferencePreview {
        let archive = try await files.validate(data)
        try Task.checkCancellation()
        return LilaPreferencePreview(before: try snapshot(), archive: archive, localCopy: nil)
    }

    // Retry only with the immutable archive validated for the previous preview.
    // No picker URL or unvalidated file contents survive the validation step.
    func recheck(_ previous: LilaPreferencePreview) throws -> LilaPreferencePreview {
        LilaPreferencePreview(before: try snapshot(), archive: previous.archive, localCopy: previous.localCopy)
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

    /// Returns true when preferences were actually written and
    /// verified; false for a truthful no-op (already matching the
    /// backup, including a duplicate restore of the same preview).
    @discardableResult
    func restore(_ preview: LilaPreferencePreview) async throws -> Bool {
        guard !restoring else { throw LilaPreferenceError.busy }
        restoring = true
        defer { restoring = false }
        let before = preview.before
        let target = preview.after
        let changes = preview.changes
        let currentSnapshot = try snapshot()
        if currentSnapshot == target {
            // Also closes the journal of an interrupted restore that
            // had in fact finished writing before the interruption.
            try? await files.finishRestore(targetDigest: preview.archive.sha256)
            return false
        }
        guard currentSnapshot == before else { throw LilaPreferenceError.stale }
        guard !changes.isEmpty else { return false }
        let remindersChanged = before.enabled(.quotaReminders) != target.enabled(.quotaReminders)
        let live = defaults === UserDefaults.standard
        if live, remindersChanged, target.enabled(.quotaReminders) {
            guard await NetworkHubQuotaReminders.available() else {
                throw LilaPreferenceError.notificationsUnavailable
            }
        }
        // The download gate is checked before the journal exists:
        // refusing here must not leave an "unfinished restore"
        // record for a restore that never wrote anything.
        if live, before.enabled(.wifiOnly) != target.enabled(.wifiOnly) {
            let center = OTAUpdateCenter.shared
            guard !center.isDownloading, center.transferPhase.allowsStart || center.transferPhase == .completed else {
                throw LilaPreferenceError.updateInProgress
            }
        }
        try Task.checkCancellation()
        guard try snapshot() == before else { throw LilaPreferenceError.stale }
        try await files.prepareRestore(preview)
        do {
            try Task.checkCancellation()
        } catch {
            // Cancelled before any write, preferences still exactly
            // at the pre-restore state: the journal would only
            // report an interruption that never happened.
            if (try? snapshot()) == before {
                try? await files.finishRestore(targetDigest: preview.archive.sha256)
            }
            throw error
        }
        guard try snapshot() == before else { throw LilaPreferenceError.stale }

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
            guard !failed, let recovered = try? snapshot() else { throw LilaPreferenceError.recoveryRequired }
            if recovered != before { throw LilaPreferenceError.externalChange }
            // Verified rollback finishes the journal too; if clearing
            // it fails, the pending record is shown next launch and
            // can be dismissed after review.
            try? await files.finishRestore(targetDigest: preview.archive.sha256)
            throw LilaPreferenceError.rolledBack
        }
        if live, remindersChanged, !target.enabled(.quotaReminders) {
            await NetworkHubQuotaReminders.disable()
            // An observer can edit preferences during the notification await.
            // The transaction already committed; do not revert the new edit.
            guard (try? snapshot()) == target else { throw LilaPreferenceError.changedAfterRestore }
        }
        // Written and read back: close the journal. Its failure is
        // distinct from a failed restore — preferences are restored,
        // only the interrupted-restore record could not be cleared.
        do { try await files.finishRestore(targetDigest: preview.archive.sha256) }
        catch { throw LilaPreferenceError.journalCleanup }
        return true
    }

    func pendingRestore() async throws -> LilaPreferenceFiles.PendingRestore? {
        try await files.pendingRestore()
    }
}
