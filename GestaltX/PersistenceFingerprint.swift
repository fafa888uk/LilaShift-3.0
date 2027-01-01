// SPDX-License-Identifier: GPL-3.0-only
//
//  PersistenceFingerprint.swift
//  Line-E persistence self-check (2026-12-29): the field report
//  behind this line is "edits revert after a reboot". Until now
//  nothing could tell a system-side revert apart from a write
//  that never landed: the write path verifies its own readback
//  at write time, and after that the app never looks again.
//
//  This store closes that gap with one narrow mechanism:
//  - `GestaltFileStore.commit` — the ONE unified entry every
//    MobileGestalt cache write passes through — records a
//    fingerprint after its verified readback: target path, the
//    changed CacheExtra keys with a SHA-256 of each written
//    value, and the time. No per-feature code records anything.
//  - The P-02 access probe compares the fingerprints against
//    the cache as it reads NOW (on page open for the read-only
//    compare, and inside a probe run). A key whose current hash
//    differs — or that is gone — is listed as "suspected
//    reverted by the system" and written to the session log.
//
//  Fingerprints live in the App Group defaults of a really
//  granted group route (falling back to standard defaults where
//  no group route is granted), keyed by target path, newest
//  write wins per key. Recording
//  never fails a write: it runs after verification, and every
//  failure here is swallowed by design — a self-check must not
//  become a new way to break the write path it watches.

import Foundation

enum PersistenceFingerprint {
    struct Record: Codable, Equatable {
        var path: String
        /// CacheExtra key -> SHA-256 hex of the written value's
        /// canonical binary-plist encoding.
        var keyHashes: [String: String]
        var recordedAt: Date
    }

    struct Mismatch: Equatable {
        let key: String
        /// The value is back at its pre-write state or changed
        /// by someone else — either way it is not what the
        /// verified write left behind.
        let currentHash: String?
    }

    private static let defaultsKey = "Persistence.fingerprints.v1"
    /// Name of the source-declared group suite the original
    /// store resolved (`GestaltKeys.group`). Referenced ONLY by
    /// the one-time migration read in `load()`; the live store
    /// below never resolves it.
    private static let legacyDeclaredGroupSuiteName = GestaltKeys.group
    /// Written once into the current store the first time it is
    /// read empty after the suite change, when there was no
    /// migratable legacy value: an explicit "history was reset by
    /// the store move" marker, so an empty store is a recorded
    /// reset — never silently mistaken for "writes happened but
    /// no fingerprint was ever recorded".
    private static let suiteResetMarkerKey = "Persistence.fingerprints.v1.suiteResetAt"

    /// The fingerprint store: the App Group defaults of the
    /// really granted share route, resolved through
    /// `InstalledAppGroups` (host ∩ share-extension granted-group
    /// intersection). The source-declared group name
    /// (`GestaltKeys.group`) is never used as the live store:
    /// neither re-signing line grants it as a group route. (An
    /// ungranted suite still exists as a private, persistent
    /// defaults domain of the calling process — which is exactly
    /// where the shipped pre-move history lives, and why `load()`
    /// migration-reads that suite exactly once; see there.) With
    /// no granted route the store degrades to standard defaults —
    /// a real, readable store, just not shared — exactly the
    /// fallback this file has always documented; it never
    /// pretends a group write landed. The first empty read of
    /// this store runs the one-time legacy migration /
    /// suite-reset marking in `load()`.
    private static var defaults: UserDefaults {
        InstalledAppGroups.defaults(for: .share).first ?? .standard
    }

    static func hashValue(_ value: Any) -> String {
        if let data = try? PropertyListSerialization.data(
            fromPropertyList: ["v": value], format: .binary, options: 0) {
            return BackupEngine.sha256Hex(of: data)
        }
        return BackupEngine.sha256Hex(of: Data(String(describing: value).utf8))
    }

    // MARK: - Recording (called from the unified write entry)

    /// Records the keys `edited` changed relative to `original`
    /// for the device cache file. Called by
    /// `GestaltFileStore.commitImpl` only after the write's fresh
    /// readback verified, so a fingerprint always describes a
    /// write that provably landed.
    static func recordMGCacheWrite(edited: GestaltDocument, original: GestaltDocument) {
        let changed = SecurityEngine.changedKeys(from: original.extra, to: edited.extra)
        guard !changed.isEmpty else { return }
        var hashes: [String: String] = [:]
        for key in changed {
            if let value = edited.extra[key] {
                hashes[key] = hashValue(value)
            }
        }
        record(path: GestaltKeys.devicePath, keyHashes: hashes)
    }

    static func record(path: String, keyHashes: [String: String]) {
        guard !keyHashes.isEmpty else { return }
        var all = load()
        var merged = all[path]?.keyHashes ?? [:]
        for (key, hash) in keyHashes { merged[key] = hash }
        all[path] = Record(path: path, keyHashes: merged, recordedAt: Date())
        save(all)
    }

    // MARK: - Comparison (called by the P-02 probe)

    static func records() -> [Record] {
        load().values.sorted { $0.path < $1.path }
    }

    /// Compares the recorded fingerprints for the device cache
    /// against the cache file as it reads now. An unreadable or
    /// unparseable cache yields no mismatches (the probe's own
    /// cache-read check reports that separately); a recorded key
    /// that is absent now, or whose hash differs, is a mismatch.
    static func mismatchesAgainstCurrentCache() -> [Mismatch] {
        guard let record = load()[GestaltKeys.devicePath],
              let data = try? Data(contentsOf: URL(fileURLWithPath: GestaltKeys.devicePath)),
              let current = try? GestaltDocument(data: data) else { return [] }
        return mismatches(record: record, currentExtra: current.extra)
    }

    static func mismatches(record: Record, currentExtra: [String: Any]) -> [Mismatch] {
        var out: [Mismatch] = []
        for (key, expected) in record.keyHashes.sorted(by: { $0.key < $1.key }) {
            guard let value = currentExtra[key] else {
                out.append(Mismatch(key: key, currentHash: nil))
                continue
            }
            let current = hashValue(value)
            if current != expected {
                out.append(Mismatch(key: key, currentHash: current))
            }
        }
        return out
    }

    // MARK: - Storage

    /// When the explicit suite-reset marker was recorded in the
    /// current store, if it was. Nil while the store carries real
    /// (or migrated) history, or before the first load.
    static var suiteResetMarkedAt: Date? {
        defaults.object(forKey: suiteResetMarkerKey) as? Date
    }

    private static func load() -> [String: Record] {
        let store = defaults
        if let data = store.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            return decoded
        }
        // One-time suite migration: the store moved to the
        // granted share-route suite. On the first read that finds
        // the new store empty, the legacy sources below are tried
        // in order; the first non-empty value is carried into the
        // new store and its old key removed, so the pre-move
        // history keeps its readback comparison. These reads are
        // migration-only — the live store above never resolves
        // either legacy source, and nothing writes back to them.
        //
        // First source: the source-declared group suite. The
        // original store was the suite named by GestaltKeys.group
        // with a standard-defaults fallback, and a suite does not
        // need the group entitlement to exist: ungranted, it
        // degrades to a private-but-persistent defaults domain of
        // the calling process (only containerURL resolution is
        // entitlement-gated). Every fingerprint write and read
        // happens in the main app process, so the history shipped
        // in 6.3–6.4.10 actually lives in this suite even on lines
        // that never granted the group — it is the primary
        // historical landing point, which is why it is tried
        // before standard defaults.
        if let legacySuite = UserDefaults(suiteName: legacyDeclaredGroupSuiteName),
           let legacy = legacySuite.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: legacy),
           !decoded.isEmpty {
            if let data = try? JSONEncoder().encode(decoded) {
                store.set(data, forKey: defaultsKey)
            }
            legacySuite.removeObject(forKey: defaultsKey)
            return decoded
        }
        // Second source: standard defaults (the documented
        // no-route fallback store of the previous shape — the
        // suite-init-nil fallback and unreleased intermediate
        // builds only, hence second).
        if store !== UserDefaults.standard,
           let legacy = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: legacy),
           !decoded.isEmpty {
            if let data = try? JSONEncoder().encode(decoded) {
                store.set(data, forKey: defaultsKey)
            }
            UserDefaults.standard.removeObject(forKey: defaultsKey)
            return decoded
        }
        // No migratable legacy value: leave the explicit reset
        // marker (once) instead of a bare empty store, so the
        // empty read is on record as a suite-change reset.
        if store.object(forKey: suiteResetMarkerKey) == nil {
            store.set(Date(), forKey: suiteResetMarkerKey)
        }
        return [:]
    }

    private static func save(_ all: [String: Record]) {
        guard let data = try? JSONEncoder().encode(all) else { return }
        let store = defaults
        store.set(data, forKey: defaultsKey)
        // Real history now exists in this store; the reset marker
        // has served its purpose and must not outlive it.
        store.removeObject(forKey: suiteResetMarkerKey)
    }
}
