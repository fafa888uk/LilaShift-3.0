// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Snapshot format stays compatible with old versions: [] means absent, [value]
/// means present. No entry means the tool has no authority to reset this key.
/// Owner names are app-local metadata and never become preference keys.
struct PreferenceBackup {
    enum Owner: String { case systemAdjust, switches, springBoard, glass, r2Tools, keyCatalog }
    private(set) var originals: [String: [Any]]
    private(set) var owners: [String: String]

    init(read: () throws -> Data?, owners: [String: String] = [:]) throws {
        // Only an explicitly missing file is an empty snapshot.
        guard let data = try read() else {
            self.originals = [:]
            self.owners = [:]
            return
        }
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let saved = plist as? [String: [Any]], !saved.isEmpty,
              saved.values.allSatisfy({ $0.count <= 1 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.originals = saved
        self.owners = owners.filter { saved[$0.key] != nil }
    }

    func encoded() throws -> Data? {
        guard !originals.isEmpty else { return nil }
        return try PropertyListSerialization.data(fromPropertyList: originals, format: .binary, options: 0)
    }

    /// Legacy Facet recorded names only. Keep that removal-only history
    /// with its original tool, not with new pages sharing its domain.
    mutating func includeLegacyKeys(_ keys: [String]) {
        for key in keys where originals[key] == nil {
            originals[key] = []
            owners[key] = Owner.springBoard.rawValue
        }
    }

    private func permits(_ key: String, owner: Owner) -> Bool {
        // Pre-ownership backups can still be restored by an explicit catalog key.
        owners[key] == nil || owners[key] == owner.rawValue
    }

    func scoped(_ keys: Set<String>, owner: Owner) -> [String: [Any]] {
        originals.filter { keys.contains($0.key) && permits($0.key, owner: owner) }
    }

    mutating func capture(_ keys: Set<String>, current: [String: Any], owner: Owner) throws {
        // Check the entire batch before changing anything, including companions.
        guard keys.allSatisfy({ permits($0, owner: owner) }) else {
            throw Conflict()
        }
        for key in keys {
            if originals[key] == nil { originals[key] = current[key].map { [$0] } ?? [] }
            owners[key] = owner.rawValue
        }
    }

    struct Conflict: Error {}

    /// Consume records only after the caller has successfully applied and
    /// verified the changes. mapValues preserves explicit removals.
    mutating func restore(_ keys: Set<String>, owner: Owner,
                          apply: ([String: Any?]) throws -> Void) throws -> Bool {
        let selected = scoped(keys, owner: owner)
        guard !selected.isEmpty else { return false }
        try apply(selected.mapValues { $0.first })
        for key in selected.keys {
            originals.removeValue(forKey: key)
            owners.removeValue(forKey: key)
        }
        return true
    }
}
