// SPDX-License-Identifier: GPL-3.0-only
// HomeDiagnosticsCache — one shared, cached home-diagnostics
// computation for the Tools home.
//
// Problem: every diagnostics card recomputed the same expensive
// values as a SwiftUI computed property, on EVERY body evaluation.
// The device report, backup verification (disk reads + SHA-256 of
// every backup file), the one-tap SafePatch simulation, the health
// score, the Modified Values report and the fingerprint capture were
// each computed up to three times per body evaluation — and the body
// is re-evaluated whenever ANY GestaltManager @Published property
// changes (including the session log, which appends during a read).
// That is what made the home scroll lag.
//
// Fix: this cache computes each shared value ONCE per input change,
// on a background task, and publishes the result. The cards read the
// cached value (cheap) instead of recomputing. The cache keeps the
// previous values while a refresh is in flight, so the home never
// flashes empty. A value is only published when it actually changed
// (all cached types are Equatable), so a refresh that produces the
// same values does not rebuild the home.
//
// Invalidation (what triggers a refresh, and what it means):
//   - ContentView drives `refresh(snapshot:working:backups:)` on
//     appear and whenever the snapshot data, the backup inventory or
//     the staged-change count changes. A refresh is also triggered
//     after an explicit backup/restore, via `refresh()`.
//   - Refresh domains (P0-3, 2026-12-22 optimization audit): a
//     refresh names the domains its change can affect — backup
//     verification, history + fingerprint loading, or the
//     simulation + health pass — and only those domains redo
//     their expensive work (backup disk reads + SHA-256, history
//     store loads). The remaining domains reuse the previous
//     result's values; the cheap pure derivations (report, health
//     score, diagnostics report) are rebuilt from the assembled
//     parts on every pass, so the cards can never disagree about
//     the same underlying data. The default is `.all`, so callers
//     that do not name a domain keep the old full-pass behaviour.
//   - Backup verification is incremental within its domain: a
//     backup whose file (size + modification time), record
//     (id + byte count + digest) and working-document layout
//     fingerprint all match a cached verification reuses it;
//     only new or changed backups are re-read and re-hashed.
//   - The cache never writes anything: it only reads the snapshot,
//     the working document, the backup files (read-only verification)
//     and the history stores (read-only loads). All MobileGestalt
//     writes, backups, restores and staging stay in GestaltManager.
//   - Unknown stays unknown: a value that could not be computed
//     (no snapshot, no history id, unreadable file) is published as
//     nil / empty / unknown, never fabricated.
//
// Concurrency: the cache itself is @MainActor (it owns @Published
// state). The heavy work runs in a `Task.detached` (the same pattern
// AppAppearanceViews already uses for image work): the detached task
// captures only Sendable inputs (the snapshot, working document and
// backup records are all Sendable value types) and returns a
// Sendable result; the outer Task (MainActor-isolated) applies it.
// The history stores (ChangeRecordStore, DeviceFingerprintStore) are
// Sendable structs whose `load()` does file I/O, so loading them on
// the detached task moves the disk reads off the main thread. The
// live-probe values are also read on the detached task: the live
// Gestalt query can be slow, and it must never block scrolling.
import Combine
import SwiftUI
import os

/// The result of one background diagnostics computation. Every field
/// is a Sendable value type, so the whole result can cross from the
/// detached task back to the main actor safely.
private struct HomeDiagnosticsResult: Sendable, Equatable {
    var deviceReport: LilaDeviceReport?
    var backupVerifications: [BackupVerification]
    var simulations: [SafePatchProposal: SafePatchSimulation]
    var healthScore: SystemHealthScore?
    var externalModificationCount: Int
    var records: [RecordedChange]
    var historyError: String?
    var storedFingerprint: DeviceFingerprint?
    var fingerprintError: String?
    var currentFingerprint: DeviceFingerprint?
    var liveValues: [String: ChangeValue]
    /// Feature ids staged in the working document but not yet
    /// applied (snapshot vs working diff), for the compatibility
    /// status model (Phase F). Computed here once, so every card
    /// shows the same staged set.
    var stagedFeatureIDs: Set<String>
    /// Feature ids applied but not yet verified after a restart,
    /// for the compatibility status model (Phase F).
    var pendingRestartFeatureIDs: Set<String>
    /// The unified diagnostics report (Stage 6, ADR-2-09), computed
    /// in this same background pass. The cache path has no operation
    /// events and no restore reports (both live in GestaltManager),
    /// so the input leaves them empty — the report never claims
    /// findings it did not see.
    var diagnosticsReport: DiagnosticsReport?
}

/// Environment key for the shared diagnostics cache. The default is
/// `nil`: a view that renders without the cache (for example the
/// SwiftUI snapshot tests, which only provide a GestaltManager) falls
/// back to computing directly, so its rendered output is unchanged.
private struct HomeDiagnosticsCacheKey: EnvironmentKey {
    static let defaultValue: HomeDiagnosticsCache? = nil
}

extension EnvironmentValues {
    var homeDiagnosticsCache: HomeDiagnosticsCache? {
        get { self[HomeDiagnosticsCacheKey.self] }
        set { self[HomeDiagnosticsCacheKey.self] = newValue }
    }
}

/// Returns the strings with duplicates removed, keeping the first
/// occurrence of each, in order. Used to merge duplicate blocking
/// reasons and identical status lines in the home cards; the
/// underlying evaluations and evidence are still shown in full in
/// the details, so nothing is lost.
func deduplicated(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return values.filter { seen.insert($0).inserted }
}

/// Incremental backup-verification reuse (P0-3). Keyed by
/// everything a verification result depends on besides the
/// backup bytes themselves: the record identity (id, recorded
/// byte count, recorded digest), the file's current size and
/// modification time, and a fingerprint of the working
/// document's layout-relevant fields (the layout-match half of
/// the result). Any change in any of those re-verifies; an exact
/// match reuses the stored result without touching the file's
/// contents. Lock-guarded because the detached compute task is
/// the only writer and the cache outlives individual passes.
final class BackupVerificationReuseCache: @unchecked Sendable {
    struct Key: Hashable {
        let backupID: UUID
        let byteCount: Int
        let sha256: String?
        let fileSize: Int64
        let fileModified: TimeInterval
        let layoutFingerprint: String
    }

    private let lock = NSLock()
    private var entries: [Key: BackupVerification] = [:]

    func value(for key: Key) -> BackupVerification? {
        lock.lock(); defer { lock.unlock() }
        return entries[key]
    }

    func store(_ verification: BackupVerification, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        entries[key] = verification
    }

    /// Drops entries for backups that no longer exist, so the
    /// cache cannot grow with the backup inventory's history.
    func prune(keepingIDs: Set<UUID>) {
        lock.lock(); defer { lock.unlock() }
        entries = entries.filter { keepingIDs.contains($0.key.backupID) }
    }
}

@MainActor
final class HomeDiagnosticsCache: ObservableObject {
    /// The independently invalidated refresh domains (P0-3).
    /// `.backups` re-verifies backup files (incrementally);
    /// `.historyAndFingerprint` reloads the change-history and
    /// fingerprint stores; `.simulationAndHealth` reruns the
    /// SafePatch inspection and everything derived from it.
    struct RefreshDomains: OptionSet, Sendable {
        let rawValue: Int
        static let backups = RefreshDomains(rawValue: 1 << 0)
        static let historyAndFingerprint = RefreshDomains(rawValue: 1 << 1)
        static let simulationAndHealth = RefreshDomains(rawValue: 1 << 2)
        static let all: RefreshDomains = [.backups, .historyAndFingerprint, .simulationAndHealth]
    }
    // Publish one coherent refresh instead of one event per changed field.
    @Published private var result: HomeDiagnosticsResult?
    private(set) var lastBackupCheck: Date?

    /// The per-device report (profile + eligibility evaluations), or
    /// `nil` when the device has not been read yet.
    var deviceReport: LilaDeviceReport? { result?.deviceReport }
    /// Read-only verification of every stored backup (disk reads +
    /// SHA-256, computed on the background task).
    var backupVerifications: [BackupVerification] { result?.backupVerifications ?? [] }
    /// SafePatch simulations for the three proposals the home shows,
    /// keyed by proposal. The health and diagnosis cards use the
    /// one-tap simulation; the simulator card uses the selected one.
    var simulations: [SafePatchProposal: SafePatchSimulation] { result?.simulations ?? [:] }
    /// The health score, or `nil` when the device has not been read.
    var healthScore: SystemHealthScore? { result?.healthScore }
    /// Fields the Modified Values report found changed, minus the
    /// keys this app recorded.
    var externalModificationCount: Int { result?.externalModificationCount ?? 0 }
    /// Recorded changes from the history store (loaded on the
    /// background task, never on the main thread).
    var records: [RecordedChange] { result?.records ?? [] }
    /// Why the change history could not be read, if it could not.
    var historyError: String? { result?.historyError }
    /// The stored device fingerprint, or `nil` when never recorded.
    var storedFingerprint: DeviceFingerprint? { result?.storedFingerprint }
    /// Why the stored fingerprint could not be read, if it could not.
    var fingerprintError: String? { result?.fingerprintError }
    /// The fingerprint of the current snapshot, or `nil` when the
    /// device has not been read yet.
    var currentFingerprint: DeviceFingerprint? { result?.currentFingerprint }
    /// Live-probe values for the recorded CacheExtra changes, read
    /// on the background task (the live Gestalt query can be slow).
    var liveValues: [String: ChangeValue] { result?.liveValues ?? [:] }
    /// Feature ids staged in the working document but not yet
    /// applied. See `HomeDiagnosticsResult.stagedFeatureIDs`.
    var stagedFeatureIDs: Set<String> { result?.stagedFeatureIDs ?? [] }
    /// Feature ids applied but not yet verified after a restart.
    /// See `HomeDiagnosticsResult.pendingRestartFeatureIDs`.
    var pendingRestartFeatureIDs: Set<String> { result?.pendingRestartFeatureIDs ?? [] }
    /// The unified diagnostics report (Stage 6, ADR-2-09), computed
    /// in the background pass. The Diagnostics Centre runs the same
    /// engine on demand with the full input (events, restore
    /// reports); this cached report is the home's cheap copy.
    var diagnosticsReport: DiagnosticsReport? { result?.diagnosticsReport }
    /// The stored-vs-current fingerprint comparison, or `nil` when
    /// either side is missing. The Diagnostics Centre passes it
    /// into the manager's input builder.
    var fingerprintComparison: FingerprintComparison? {
        guard let stored = storedFingerprint, let current = currentFingerprint else { return nil }
        return DeviceFingerprintCapture.compare(stored: stored, current: current)
    }
    /// True while a background refresh is in flight. The previous
    /// cached values stay visible until the new ones arrive.
    @Published private(set) var isComputing = false

    private struct RefreshInputs: Sendable {
        let snapshot: DocumentSnapshot?
        let working: GestaltDocument?
        let backups: [BackupRecord]
        let monitorRows: [MGMonitorRow]
        let monitorSentinel: VersionSentinelState
        let readAt: Date?
        /// Which domains this request invalidates. A request that
        /// replaces a still-pending one inherits the pending
        /// request's domains (union), so a coalesced refresh never
        /// drops an invalidation.
        let domains: RefreshDomains
    }

    private var pending: RefreshInputs?
    private var worker: Task<HomeDiagnosticsResult?, Never>?
    private var driver: Task<Void, Never>?
    /// Domains of the refresh currently being applied, so
    /// `didFinishRefresh` only stamps `lastBackupCheck` when the
    /// backup domain actually re-verified.
    private var activeDomains: RefreshDomains = .all
    private let backupReuse = BackupVerificationReuseCache()
    private let historyContext: @MainActor () -> (deviceID: String?, directory: URL)

    init(historyContext: @escaping @MainActor () -> (deviceID: String?, directory: URL) = {
        (RestoreIntelligence.installationDeviceID, RestoreIntelligence.historyDirectory)
    }) {
        self.historyContext = historyContext
    }

    deinit {
        driver?.cancel()
        worker?.cancel()
    }

    /// The one-tap simulation, or `nil` when it has not been
    /// computed yet. Convenience for the health and diagnosis cards,
    /// which always use the one-tap proposal. The lookup key uses the
    /// same native-Apple-Intelligence flag the background computation
    /// used, or the cached simulation is missed.
    var oneTapSimulation: SafePatchSimulation? {
        simulations[SafePatchProposal.oneTap(nativeAppleIntelligence: isNativeAppleIntelligence)]
    }

    /// Whether the read device natively supports Apple Intelligence,
    /// from the cached report's profile. Unknown (no report yet)
    /// reads as non-native.
    var isNativeAppleIntelligence: Bool {
        guard let profile = deviceReport?.profile else { return false }
        return SafePatchProposal.isNativeAppleIntelligence(profile: profile)
    }

    /// Recomputes all cached diagnostics for the given inputs on a
    /// background task. Safe to call often: an in-flight refresh is
    /// cancelled, and a refresh that produces unchanged values does
    /// not publish anything. Call this when the snapshot, the working
    /// document or the backup inventory changes, and after an explicit
    /// backup or restore.
    ///
    /// `monitorRows`/`monitorSentinel`/`readAt` feed the cached
    /// diagnostics report (Stage 6): the monitor rows and sentinel
    /// come from `GestaltManager.refreshMonitor`, `readAt` is the
    /// last read time. All three default to "unknown", so callers
    /// that do not have them still compile — the report then says
    /// the monitor is unknown instead of fabricating one.
    func refresh(snapshot: DocumentSnapshot?, working: GestaltDocument?, backups: [BackupRecord],
                 monitorRows: [MGMonitorRow] = [], monitorSentinel: VersionSentinelState = .unknownBuild(build: ""),
                 readAt: Date? = nil, domains: RefreshDomains = .all) {
        pending = RefreshInputs(snapshot: snapshot, working: working, backups: backups,
                                monitorRows: monitorRows, monitorSentinel: monitorSentinel, readAt: readAt,
                                domains: domains.union(pending?.domains ?? []))
        worker?.cancel()
        guard driver == nil else { return }
        driver = Task { [weak self] in
            // Replacing a request cancels the worker immediately but
            // does not start another while a synchronous read/hash is
            // still returning. Retain only the single latest request.
            while !Task.isCancelled, let worker = self?.startNextRefresh() {
                let result = await worker.value
                guard !Task.isCancelled else { return }
                self?.didFinishRefresh(result)
            }
            self?.driver = nil
            self?.isComputing = false
        }
        isComputing = true
    }

    private func startNextRefresh() -> Task<HomeDiagnosticsResult?, Never>? {
        guard let inputs = pending else { return nil }
        pending = nil
        activeDomains = inputs.domains
        let previous = result
        let backupReuse = self.backupReuse
        let (deviceID, historyDirectory) = historyContext()
        let work = Task.detached(priority: .userInitiated) {
            Self.compute(
                snapshot: inputs.snapshot, working: inputs.working, backups: inputs.backups,
                deviceID: deviceID, historyDirectory: historyDirectory,
                monitorRows: inputs.monitorRows, monitorSentinel: inputs.monitorSentinel, readAt: inputs.readAt,
                domains: inputs.domains, previous: previous, backupReuse: backupReuse)
        }
        worker = work
        return work
    }

    private func didFinishRefresh(_ next: HomeDiagnosticsResult?) {
        worker = nil
        if pending == nil, let next {
            if activeDomains.contains(.backups) { lastBackupCheck = Date() }
            if result != next { result = next }
        }
    }

    /// One background pass over the shared inputs. Pure: reads only
    /// its parameters (and the history/backup files, read-only),
    /// writes nothing, performs no UI work. Runs off the main thread
    /// (`nonisolated`), so disk reads, SHA-256 verification and the
    /// live probe never block scrolling.
    nonisolated private static func compute(
        snapshot: DocumentSnapshot?,
        working: GestaltDocument?,
        backups: [BackupRecord],
        deviceID: String?,
        historyDirectory: URL,
        monitorRows: [MGMonitorRow] = [],
        monitorSentinel: VersionSentinelState = .unknownBuild(build: ""),
        readAt: Date? = nil,
        domains: RefreshDomains = .all,
        previous: HomeDiagnosticsResult? = nil,
        backupReuse: BackupVerificationReuseCache? = nil
    ) -> HomeDiagnosticsResult? {
        guard !Task.isCancelled else { return nil }
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("HomeDiagnostics", id: trace.makeSignpostID())
        defer { trace.endInterval("HomeDiagnostics", interval) }
        // Domain split (P0-3): with no previous result every domain
        // is dirty. Otherwise only the named domains redo their
        // expensive work; the rest reuse the previous values, and
        // the pure derivations below are rebuilt from the assembled
        // parts so cross-domain consumers (health score, unified
        // report) always see one coherent input set.
        let loadHistory = previous == nil || domains.contains(.historyAndFingerprint)
        let verifyBackupDomain = previous == nil || domains.contains(.backups)
        // 1. History (disk I/O, background). A missing installation
        // id means the history stores are unavailable — never scoped
        // to a guessed id. Skipped entirely when the history domain
        // was not invalidated: the previous load is reused.
        var records: [RecordedChange] = previous?.records ?? []
        var historyError: String? = previous?.historyError
        var storedFingerprint: DeviceFingerprint? = previous?.storedFingerprint
        var fingerprintError: String? = previous?.fingerprintError
        if loadHistory, let deviceID {
            historyError = nil
            fingerprintError = nil
            let recordStore = ChangeRecordStore(directory: historyDirectory, deviceID: deviceID)
            do {
                records = try recordStore.load()
            } catch {
                records = []
                historyError = L("The change history could not be read. No system changes were made.")
            }
            let fingerprintStore = DeviceFingerprintStore(directory: historyDirectory, deviceID: deviceID)
            do {
                storedFingerprint = try fingerprintStore.load()
            } catch {
                storedFingerprint = nil
                fingerprintError = L("The device fingerprint could not be read. No system changes were made.")
            }
        } else if loadHistory {
            historyError = L("History is unavailable: no installation ID has been recorded yet.")
            fingerprintError = L("History is unavailable: no installation ID has been recorded yet.")
        }

        guard !Task.isCancelled else { return nil }
        // 2. Share profiling and eligibility across the report and all
        // three read-only simulations for this snapshot.
        guard let inspection = try? SafePatch.inspectHome(
            snapshot: snapshot, currentDocument: working, backups: backups, changeRecordCount: records.count)
        else { return nil }
        let deviceReport = inspection.report
        let simulations = inspection.simulations
        let isNative = deviceReport.map { SafePatchProposal.isNativeAppleIntelligence(profile: $0.profile) } ?? false

        // 3. Backup verifications (disk reads + SHA-256, background).
        // This is the same call the health, diagnosis and restore
        // cards used to make separately on every body evaluation.
        // Skipped when the backup domain was not invalidated, and
        // incremental when it was: only new or changed backups are
        // re-read and re-hashed (see `verifyBackupsIncrementally`).
        guard !Task.isCancelled else { return nil }
        let verifications = verifyBackupDomain
            ? verifyBackupsIncrementally(backups, against: working, reuse: backupReuse)
            : (previous?.backupVerifications ?? [])

        // 5. External modifications (Modified Values report, pure).
        let externalModificationCount: Int = {
            let recordedKeys = Set(records.map(\.key))
            return ModifiedValues.report(for: snapshot).rows
                .filter { !recordedKeys.contains($0.key) }.count
        }()

        // 6. Health score (pure computation, uses the values above).
        // Mirrors the health card: no snapshot means no score.
        let healthScore: SystemHealthScore? = {
            guard let report = deviceReport else { return nil }
            return SystemHealthScorer.score(
                profile: report.profile, snapshot: snapshot,
                backups: backups, backupVerifications: verifications,
                simulation: simulations[SafePatchProposal.oneTap(nativeAppleIntelligence: isNative)],
                recordedChanges: records,
                externalModificationCount: externalModificationCount)
        }()

        // 7. Current fingerprint (pure computation).
        let currentFingerprint: DeviceFingerprint? = {
            guard let report = deviceReport else { return nil }
            return DeviceFingerprintCapture.capture(profile: report.profile, snapshot: snapshot)
        }()

        // 8. Live-probe values for the recorded CacheExtra changes.
        // The live Gestalt query can be slow, so it runs here on the
        // background task, never on the main thread or in a body.
        // The probe is keyed by the recorded changes, so a pass
        // that did not reload the history domain reuses the
        // previous probe instead of querying the device again.
        let liveValues = !loadHistory && previous != nil
            ? previous!.liveValues
            : PostModificationAcceptance.liveValues(for: records)

        // 9. Compatibility-status inputs (Phase F): the staged set
        // (snapshot vs working diff) and the restart-pending set
        // (applied records not yet restart-verified). Pure reads of
        // the values above; no eligibility is recomputed here.
        let stagedFeatureIDs = CompatibilityStatusResolver.stagedFeatureIDs(
            snapshot: snapshot, working: working)
        let pendingRestartFeatureIDs = CompatibilityStatusResolver.pendingRestartFeatureIDs(
            records: records)

        guard !Task.isCancelled else { return nil }
        // 10. Unified diagnostics report (Stage 6, ADR-2-09): the
        // same pure engine the Diagnostics Centre runs on demand.
        // The cache path has no operation events and no restore
        // reports (both live in GestaltManager, not in this cache),
        // so the input leaves them empty and the report never
        // claims findings it did not see. With no snapshot the
        // report still runs — sentinel + backup state — so the home
        // can show "not read yet" honestly instead of nothing.
        // Only the read-state case is diagnosed; the timestamp is
        // never displayed, so the live clock stands in when no read
        // time was passed.
        let diagnosticsReport: DiagnosticsReport = {
            let snapshotValues = valuesByKey(in: snapshot?.document)
            let workingValues = working.map { valuesByKey(in: $0) } ?? snapshotValues
            let fingerprintComparison: FingerprintComparison? = {
                guard let stored = storedFingerprint, let current = currentFingerprint else { return nil }
                return DeviceFingerprintCapture.compare(stored: stored, current: current)
            }()
            let device: DiagnosticsDevice? = deviceReport.map { report in
                DiagnosticsDevice(
                    productType: report.profile.productType.value,
                    osBuild: report.profile.osBuild.value,
                    regionCode: report.profile.regionCode.value,
                    isNativeAppleIntelligence: report.profile.isNativeAppleIntelligence.value ?? false)
            }
            return DiagnosticsEngine.report(DiagnosticsInput(
                device: device,
                mgReadState: snapshot == nil
                    ? .notReadYet
                    : .live(values: snapshotValues, readAt: readAt ?? Date()),
                snapshotValues: snapshotValues,
                workingValues: workingValues,
                backups: backups,
                backupVerifications: verifications,
                monitorRows: monitorRows,
                fingerprintComparison: fingerprintComparison,
                pendingRestartFeatureIDs: pendingRestartFeatureIDs))
        }()

        return HomeDiagnosticsResult(
            deviceReport: deviceReport,
            backupVerifications: verifications,
            simulations: simulations,
            healthScore: healthScore,
            externalModificationCount: externalModificationCount,
            records: records,
            historyError: historyError,
            storedFingerprint: storedFingerprint,
            fingerprintError: fingerprintError,
            currentFingerprint: currentFingerprint,
            liveValues: liveValues,
            stagedFeatureIDs: stagedFeatureIDs,
            pendingRestartFeatureIDs: pendingRestartFeatureIDs,
            diagnosticsReport: diagnosticsReport)
    }

    /// Incremental backup verification (P0-3): a backup is
    /// re-verified through the full `RestoreIntelligence` path
    /// only when its reuse key changed — record id / byte count /
    /// digest, the file's size or modification time, or the
    /// working document's layout fingerprint. Unchanged backups
    /// reuse the cached verification; the result order and values
    /// are exactly what a full verification would produce for
    /// unchanged inputs. Without a reuse cache this is a plain
    /// full verification.
    nonisolated private static func verifyBackupsIncrementally(
        _ backups: [BackupRecord], against working: GestaltDocument?,
        reuse: BackupVerificationReuseCache?
    ) -> [BackupVerification] {
        guard let reuse else { return RestoreIntelligence.verifyBackups(backups, against: working) }
        let directory = RestoreIntelligence.backupDirectory
        let layout = layoutFingerprint(of: working)
        var byID: [UUID: BackupVerification] = [:]
        var keys: [UUID: BackupVerificationReuseCache.Key] = [:]
        var misses: [BackupRecord] = []
        for record in backups {
            let url = directory.appendingPathComponent(record.filename)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (attributes[.size] as? NSNumber)?.int64Value,
                  let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970
            else { misses.append(record); continue }
            let key = BackupVerificationReuseCache.Key(
                backupID: record.id, byteCount: record.byteCount, sha256: record.sha256,
                fileSize: size, fileModified: modified, layoutFingerprint: layout)
            keys[record.id] = key
            if let cached = reuse.value(for: key) { byID[record.id] = cached }
            else { misses.append(record) }
        }
        if !misses.isEmpty {
            for verification in RestoreIntelligence.verifyBackups(misses, against: working) {
                byID[verification.record.id] = verification
                if let key = keys[verification.record.id] { reuse.store(verification, for: key) }
            }
        }
        reuse.prune(keepingIDs: Set(backups.map(\.id)))
        return backups.compactMap { byID[$0.id] }
    }

    /// The working-document fields a backup verification's
    /// layout-match result depends on (the same inputs
    /// `GestaltFileStore.validateRestoreLayout` and
    /// `GestaltDocument.matchesIdentity` read): cache UUID,
    /// cache version, CacheData length, product type and the two
    /// device-identity values. Any change re-verifies.
    nonisolated private static func layoutFingerprint(of document: GestaltDocument?) -> String {
        guard let document else { return "none" }
        let version = document.root["CacheVersion"].map { String(describing: $0) } ?? ""
        let identity = ["re6Zb+zwFKJNlkQTUeT+/w", "VasUgeSzVyHdB27g2XpN0g"]
            .map { document.extra[$0] as? String ?? "" }
        return ([document.cacheUUID ?? "", version, String(document.cacheData?.count ?? -1),
                 document.extra[GestaltKeys.productType] as? String ?? ""] + identity)
            .joined(separator: "|")
    }

    /// Values by MG key from a document's CacheExtra (same read as
    /// `GestaltManager.value(of:in:)`). Keys absent from the
    /// document are absent from the map — never a placeholder.
    nonisolated private static func valuesByKey(in document: GestaltDocument?) -> [String: MGValue] {
        guard let document else { return [:] }
        return Dictionary(
            MGDatabase.all.compactMap { record in
                let raw = document.extra[record.obfuscatedName]
                    ?? (record.readableName != record.obfuscatedName
                        ? document.extra[record.readableName] : nil)
                return raw.flatMap(MGValue.fromPlistValue).map { (record.obfuscatedName, $0) }
            },
            uniquingKeysWith: { first, _ in first })
    }
}
