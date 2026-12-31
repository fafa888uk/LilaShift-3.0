// SPDX-License-Identifier: GPL-3.0-only
//
//  CacheCleanCheckpoint.swift
//  扫描检查点恢复 (W-23): cache-scan results survive across
//  launches, carry their measurement time, refresh on demand,
//  keep scanning across page switches and backgrounding, and
//  resume from a checkpoint (written about once a second)
//  after the system kills the app.
//
//  Design reference: WQ Files by kolbicz (GPL-3.0,
//  https://github.com/kolbicz/WQFiles), whose Cache Cleaner
//  persists scan results with a measurement timestamp and
//  restores them on the next launch. No WQ Files code is
//  copied; the checkpoint format and throttled writer below
//  are LilaShift's own.
//
//  Restore discipline: a restored checkpoint restores the
//  MEASUREMENTS only. Nothing is pre-selected after a restore
//  — the selection set always starts empty, so a relaunched
//  app can never clean on the strength of a stale scan without
//  the user choosing targets again.

import Foundation

/// The persisted scan state: per-app measurements, how far
/// the scan got, and when the last measurement was written.
struct CacheCleanScanCheckpoint: Codable, Equatable, Sendable {
    struct Measurement: Codable, Equatable, Sendable {
        let caches: Int64
        let tmp: Int64
    }

    var measured: [String: Measurement]
    /// Apps the scan had reached when the checkpoint was taken.
    var scannedCount: Int
    /// Apps in the inventory at checkpoint time.
    var totalCount: Int
    /// When this checkpoint was written (= last measurement).
    var updatedAt: Date
    /// True when the scan had covered the whole inventory.
    var completed: Bool

    var isResumable: Bool { !completed && scannedCount < totalCount }
}

/// Checkpoint persistence: one JSON file in the app's
/// Documents, written atomically so a kill mid-write leaves
/// the previous checkpoint intact.
enum CacheCleanCheckpointStore {
    static let fileName = "CacheCleanScanCheckpoint.json"

    static var defaultURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    static func load(from url: URL = defaultURL) -> CacheCleanScanCheckpoint? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CacheCleanScanCheckpoint.self, from: data)
    }

    static func save(_ checkpoint: CacheCleanScanCheckpoint,
                     to url: URL = defaultURL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(checkpoint) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func clear(from url: URL = defaultURL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Throttles checkpoint writes to about one per second
/// during a scan, with a forced write whenever the caller
/// marks a boundary (batch end / scan completion).
struct CacheCleanCheckpointWriter {
    /// Target cadence: one checkpoint about every second.
    static let interval: TimeInterval = 1.0

    private var lastWrite: Date?

    /// True when a checkpoint should be written now: the
    /// first write always lands; later writes wait for the
    /// interval unless `force` is set.
    mutating func shouldWrite(now: Date, force: Bool = false) -> Bool {
        if force || lastWrite == nil {
            lastWrite = now
            return true
        }
        guard let last = lastWrite, now.timeIntervalSince(last) >= Self.interval
        else { return false }
        lastWrite = now
        return true
    }
}
