// SPDX-License-Identifier: GPL-3.0-only
//
//  WatchGestaltWire.swift
//  Checklist 237–259: the WatchConnectivity transport between
//  the iPhone side and the watch-side helper.
//
//  Protocol rules (from the checklist):
//  - Only immediate messages may trigger a write; queued or
//    background-context transfers never execute writes.
//  - Reads are chunked and SHA-256 verified; a snapshot expires
//    120 seconds after it was taken.
//  - Writes are three-phase — begin / upload / commit — with a
//    4 MB payload cap. Commit first verifies the payload digest
//    and the "unchanged since read" expected digest, clears the
//    upload state before writing (so a crash cannot replay the
//    commit), has the watch side back up the current cache
//    first, and counts as success only when the read-back equals
//    the payload byte for byte.
//  - The follow-up request to restart the watch interface is
//    reported separately from the write result.
//
//  The watch-side helper app target does not exist yet; this
//  file is the shared protocol core both sides will link. The
//  iOS-side WCSession adapter compiles only where
//  WatchConnectivity is available and stays inert until a
//  paired helper answers.

import CryptoKit
import Foundation
#if canImport(WatchConnectivity)
import Combine
import WatchConnectivity
#endif

enum WatchWire {
    static let maxPayloadBytes = 4 * 1024 * 1024
    static let snapshotLifetime: TimeInterval = 120
    static let chunkBytes = 32 * 1024

    static func sha256Hex(_ data: Data) -> String {
        // ADR-2-08: BackupEngine owns the app's one SHA-256
        // implementation; this helper only delegates to it.
        BackupEngine.sha256Hex(of: data)
    }

    static func chunks(of data: Data) -> [Data] {
        guard !data.isEmpty else { return [Data()] }
        var result: [Data] = []
        var offset = 0
        while offset < data.count {
            result.append(data.subdata(in: offset..<min(offset + chunkBytes, data.count)))
            offset += chunkBytes
        }
        return result
    }
}

/// A verified read snapshot from the watch.
struct WatchSnapshot {
    let data: Data
    let digest: String
    let takenAt: Date

    var isExpired: Bool {
        Date().timeIntervalSince(takenAt) > WatchWire.snapshotLifetime
    }

    /// Reassembles chunked read replies and verifies the digest
    /// the watch reported for the whole payload.
    static func assemble(chunks: [Data], expectedDigest: String, takenAt: Date = Date()) -> WatchSnapshot? {
        let data = chunks.reduce(Data()) { $0 + $1 }
        guard WatchWire.sha256Hex(data) == expectedDigest else { return nil }
        return WatchSnapshot(data: data, digest: expectedDigest, takenAt: takenAt)
    }
}

/// Watch-side upload state for the three-phase write. The
/// service (watch side) owns one of these; the commit path
/// clears it BEFORE writing, per the protocol.
struct WatchUploadSession {
    let sessionID: String
    let expectedDigest: String
    /// Digest of the cache as read before staging ("unchanged
    /// since read" expectation checked again at commit).
    let baseDigest: String
    private(set) var received: [Int: Data] = [:]
    let totalChunks: Int

    mutating func receive(index: Int, chunk: Data) {
        guard index >= 0, index < totalChunks else { return }
        received[index] = chunk
    }

    var assembled: Data? {
        guard received.count == totalChunks else { return nil }
        var data = Data()
        for index in 0..<totalChunks {
            guard let chunk = received[index] else { return nil }
            data += chunk
        }
        return data
    }

    var payloadVerified: Bool {
        guard let data = assembled, data.count <= WatchWire.maxPayloadBytes else { return false }
        return WatchWire.sha256Hex(data) == expectedDigest
    }
}

enum WatchCommitOutcome: Equatable {
    case success
    case payloadDigestMismatch
    case baseChangedSinceRead
    case payloadTooLarge
    case incompleteUpload
    /// Backup or write threw — distinct from a digest/base
    /// problem, and the caller must not report it as one.
    case writeFailed
    /// The write landed but the read-back differs.
    case readBackMismatch
}

/// The watch-side commit logic, kept transport-free so it can
/// be exercised without a session: verify, clear, back up,
/// write, read back.
enum WatchCommitPerformer {
    static func commit(
        session: inout WatchUploadSession?,
        currentCacheDigest: String,
        makeBackup: () throws -> Void,
        write: (Data) throws -> Void,
        readBack: () throws -> Data
    ) -> WatchCommitOutcome {
        guard let upload = session else { return .incompleteUpload }
        guard let payload = upload.assembled else { return .incompleteUpload }
        guard payload.count <= WatchWire.maxPayloadBytes else { return .payloadTooLarge }
        guard upload.payloadVerified else { return .payloadDigestMismatch }
        guard currentCacheDigest == upload.baseDigest else { return .baseChangedSinceRead }
        // Clear the upload state BEFORE writing: a crash or a
        // duplicate commit message must never replay this write.
        session = nil
        do {
            try makeBackup()
            try write(payload)
        } catch {
            return .writeFailed
        }
        do {
            let verify = try readBack()
            return verify == payload ? .success : .readBackMismatch
        } catch {
            return .readBackMismatch
        }
    }
}

/// Message kinds exchanged over the immediate-message channel.
/// Only `.beginWrite`, `.uploadChunk` and `.commitWrite`
/// arriving as immediate messages may act; the same payloads
/// arriving through queued/background transfer are ignored by
/// the watch side.
enum WatchWireMessage: Equatable {
    case requestSnapshot
    case snapshotChunk(index: Int, total: Int, data: Data, digest: String)
    case beginWrite(sessionID: String, totalChunks: Int, payloadDigest: String, baseDigest: String)
    case uploadChunk(sessionID: String, index: Int, data: Data)
    case commitWrite(sessionID: String)
    case writeResult(sessionID: String, outcome: String)
    case requestInterfaceRestart
    case restartResult(ok: Bool)

    var isWriteTrigger: Bool {
        switch self {
        case .beginWrite, .uploadChunk, .commitWrite: return true
        default: return false
        }
    }
}

#if canImport(WatchConnectivity)
/// Publishing a pairing result before activation can report an unpaired
/// watch during a switch. Health and the Watch page share this owner.
enum WatchLinkStatus: Equatable {
    case unavailable, checking, unpaired, paired, failed

    var paired: Bool? {
        switch self {
        case .paired: return true
        case .unpaired: return false
        case .checking, .failed, .unavailable: return nil
        }
    }

    var canImportFace: Bool { paired == true }

    static func read(supported: Bool, active: Bool, paired: @autoclosure () -> Bool) -> Self {
        guard supported else { return .unavailable }
        guard active else { return .checking }
        return paired() ? .paired : .unpaired
    }
}

final class WatchGestaltTransport: NSObject, WCSessionDelegate, ObservableObject {
    static let shared = WatchGestaltTransport()
    @Published private(set) var status: WatchLinkStatus = .checking
    private var attempt: UUID?
    private(set) var lastWriteOutcome: String?
    private(set) var lastRestartOutcome: Bool?

    @MainActor func activate() {
        guard WCSession.isSupported() else { status = .unavailable; return }
        let session = WCSession.default
        if session.delegate == nil { session.delegate = self }
        if session.activationState == .activated {
            updateStatus()
            return
        }
        guard attempt == nil else { return }
        status = .checking
        let request = UUID()
        attempt = request
        session.activate()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, self.attempt == request else { return }
            self.updateStatus()
            if self.status == .checking { self.status = .failed }
        }
    }

    @MainActor private func updateStatus() {
        attempt = nil
        guard WCSession.isSupported() else { status = .unavailable; return }
        let session = WCSession.default
        status = .read(supported: true, active: session.activationState == .activated,
                       paired: session.isPaired)
    }

    var counterpartReachable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
            && WCSession.default.isReachable
    }

    /// Sends one write-phase message as an immediate message —
    /// the only channel allowed to trigger writes.
    func sendImmediate(_ payload: [String: Any], completion: @escaping (Bool) -> Void) {
        guard counterpartReachable else { completion(false); return }
        WCSession.default.sendMessage(payload, replyHandler: { _ in completion(true) },
                                      errorHandler: { _ in completion(false) })
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let failed = error != nil
        Task { @MainActor in
            self.updateStatus()
            if failed && self.status == .checking { self.status = .failed }
        }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateStatus() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.updateStatus() }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            self.attempt = nil
            self.activate()
        }
    }
}
#endif
