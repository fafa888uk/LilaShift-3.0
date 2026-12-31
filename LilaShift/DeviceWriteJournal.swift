// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct DeviceWriteJournal: Codable, Sendable {
    enum Stage: String, Codable, Sendable {
        case prepared, verified, originalObserved, intendedObserved, requiresReview
    }

    let id: UUID
    let backupID: UUID
    let backupFile: String
    let originalSHA256: String
    let intendedSHA256: String
    var stage: Stage
    var synchronizationVerified: Bool

    init(backupID: UUID, original: Data, intended: Data) {
        id = UUID()
        self.backupID = backupID
        backupFile = backupID.uuidString + ".plist"
        originalSHA256 = BackupEngine.sha256Hex(of: original)
        intendedSHA256 = BackupEngine.sha256Hex(of: intended)
        stage = .prepared
        synchronizationVerified = false
    }

    var needsInspection: Bool { stage == .prepared || stage == .requiresReview }

    /// Observation after a restart cannot prove whether synchronization
    /// completed or whether the writer performed a rollback.
    mutating func observe(_ current: Data) {
        let digest = BackupEngine.sha256Hex(of: current)
        if digest == originalSHA256 {
            stage = .originalObserved
        } else if digest == intendedSHA256 {
            stage = .intendedObserved
        } else {
            stage = .requiresReview
        }
    }

    static func load(from url: URL) throws -> Self? {
        do {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
