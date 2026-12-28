// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The user's standing intent for the Network Hub tunnel, persisted
/// outside process memory.
///
/// Before this record existed, "the user wants to stay connected"
/// lived only in the controller's in-memory state (the publication
/// and its generation token). When the system killed the app, a
/// relaunch could see the tunnel up with on-demand lost and had no
/// trustworthy way to know re-arming was wanted: the re-arm guard
/// required the in-memory generation, which was gone. The intent
/// is now a small record in the shared App Group container (with a
/// UserDefaults mirror for installs whose signing carries no usable
/// container), written when the user connects and cleared when the
/// user disconnects. On-demand arming — at connect time and when a
/// relaunch finds the tunnel already up — is decided from this
/// record, never from process memory alone.
///
/// The record carries no configuration, node, credential or address
/// data: only the wanted/stopped state, a monotonically increasing
/// generation counter (each write supersedes every earlier write,
/// whichever store it landed in), the persisted-configuration
/// generation token of the connection it belongs to, and a
/// timestamp.
public struct HubConnectionIntent: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case wanted
        case stopped
    }

    public var state: State
    /// Write counter: strictly increasing across writes, so the
    /// newest record wins when several stores hold a copy.
    public var generation: Int
    /// The saved profile's persisted-configuration generation this
    /// intent belongs to (the container publication generation, or
    /// a per-connect token for profile-only configurations). Nil
    /// for a stop, which belongs to no connection.
    public var profileGeneration: String?
    public var updatedAt: TimeInterval

    public init(state: State, generation: Int, profileGeneration: String?, updatedAt: TimeInterval) {
        self.state = state
        self.generation = generation
        self.profileGeneration = profileGeneration
        self.updatedAt = updatedAt
    }

    /// The record a fresh connect writes when nothing was stored.
    public static func initial(wanted: Bool, profileGeneration: String?, now: TimeInterval) -> HubConnectionIntent {
        HubConnectionIntent(
            state: wanted ? .wanted : .stopped, generation: 1,
            profileGeneration: wanted ? profileGeneration : nil, updatedAt: now)
    }

    /// The next write after this one: the generation advances, so
    /// the new record supersedes this one in every store.
    public func advancing(to state: State, profileGeneration: String?, now: TimeInterval) -> HubConnectionIntent {
        HubConnectionIntent(
            state: state, generation: generation + 1,
            profileGeneration: state == .wanted ? profileGeneration : nil, updatedAt: now)
    }

    /// Whether on-demand auto-reconnect may be armed (or re-armed)
    /// from the persisted intent. Every condition is required:
    /// the user must currently want the connection, the profile
    /// must be a Network Hub one (the unlock wizard's temporary
    /// profile never arms, audit P2-6), the tunnel must actually
    /// be up, and on-demand must not already be on.
    public static func shouldArmOnDemand(
        intent: HubConnectionIntent?, isWizardOrigin: Bool,
        tunnelActive: Bool, onDemandEnabled: Bool
    ) -> Bool {
        guard !isWizardOrigin, tunnelActive, !onDemandEnabled else { return false }
        return intent?.state == .wanted
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    public static func decoded(from data: Data?) -> HubConnectionIntent? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(HubConnectionIntent.self, from: data)
    }
}

/// Persistence for the connection intent: one JSON file per App
/// Group candidate container, mirrored into UserDefaults. Reads
/// scan every store and take the highest generation, so a write
/// that landed in only one store (a container that refused, a kill
/// mid-save) never lets an older record shadow a newer one. Writes
/// land in UserDefaults unconditionally and in the first container
/// that accepts a write + read-back verify; the write reports
/// success when at least one store took it.
public enum HubConnectionIntentStore {
    public static let fileName = "lilashift-tunnel-intent.json"
    public static let defaultsKey = "LilaShift.NetworkHub.ConnectionIntent.v1"

    public static func load(directories: [URL], defaults: UserDefaults) -> HubConnectionIntent? {
        var best: HubConnectionIntent?
        func consider(_ candidate: HubConnectionIntent?) {
            guard let candidate else { return }
            if let current = best {
                let newer = candidate.generation > current.generation
                    || (candidate.generation == current.generation
                        && candidate.updatedAt > current.updatedAt)
                if !newer { return }
            }
            best = candidate
        }
        for directory in directories {
            consider(HubConnectionIntent.decoded(
                from: try? Data(contentsOf: directory.appendingPathComponent(fileName))))
        }
        consider(HubConnectionIntent.decoded(from: defaults.data(forKey: defaultsKey)))
        return best
    }

    @discardableResult
    public static func save(_ intent: HubConnectionIntent, directories: [URL], defaults: UserDefaults) -> Bool {
        guard let data = intent.encoded() else { return false }
        // The defaults mirror is unconditional (UserDefaults writes
        // do not report failure), so the record always lands in at
        // least one store; containers are attempted best-effort for
        // the copy the extension-side tooling can also read.
        defaults.set(data, forKey: defaultsKey)
        for directory in directories {
            let url = directory.appendingPathComponent(fileName)
            do {
                try data.write(to: url, options: [.atomic])
                if (try? Data(contentsOf: url)) == data { break }
            } catch {
                continue
            }
        }
        return true
    }

    /// Load the current record, advance it to the given state and
    /// persist the result. Returns the record that was written.
    @discardableResult
    public static func record(
        wanted: Bool, profileGeneration: String?,
        directories: [URL], defaults: UserDefaults, now: TimeInterval
    ) -> HubConnectionIntent {
        let current = load(directories: directories, defaults: defaults)
        let next = current?.advancing(
            to: wanted ? .wanted : .stopped, profileGeneration: profileGeneration, now: now)
            ?? HubConnectionIntent.initial(
                wanted: wanted, profileGeneration: profileGeneration, now: now)
        save(next, directories: directories, defaults: defaults)
        return next
    }
}
