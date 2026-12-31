// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// v1 is historical evidence, not a current setting and never a write request.
/// Keep its original defaults key intact for existing backups and older builds.
struct DuoOriginalSDK: Codable {
    let sdk: DuoSDKVersion
    let container: String
}

struct DuoSavedState: Codable {
    var forced: [String] = []
    var originals: [String: DuoOriginalSDK] = [:]

    func original(for install: DuoInstallation) -> DuoSDKVersion? {
        guard !install.container.isEmpty, let old = originals[install.id],
              old.container == install.container else { return nil }
        return old.sdk
    }
}

struct DuoInstallation: Hashable, Codable, Identifiable {
    let id: String
    let container: String
    let bundleName: String
    let signer: String
    let buildHint: String?

    init(_ app: DuoAppRecord, cachedGeneration: String? = nil) {
        id = app.bundleID
        container = app.containerUUID
        bundleName = app.bundleName
        signer = app.signer
        // Inventory generations have the form bundlePath|build|dataPath.
        // Keep no path. A cached build can invalidate a prior result, but it
        // cannot establish the current version or the layout in another app.
        let parts = (cachedGeneration ?? "").split(separator: "|", omittingEmptySubsequences: false)
        if parts.count == 3, !parts[1].isEmpty, parts[1].count <= 64,
           (String(parts[0]) as NSString).lastPathComponent == app.bundleName,
           ((String(parts[0]) as NSString).deletingLastPathComponent as NSString).lastPathComponent == app.containerUUID {
            buildHint = String(parts[1])
        } else {
            buildHint = nil
        }
    }
}

struct DuoReading: Equatable, Codable {
    let install: DuoInstallation
    let sdk: DuoSDKVersion

    init(_ app: DuoAppRecord, cachedGeneration: String? = nil) {
        install = DuoInstallation(app, cachedGeneration: cachedGeneration)
        sdk = app.sdk
    }
}

enum DuoCheckResult: String, Codable, CaseIterable {
    case pending, confirmed, unchanged, skipped, failed, rolledBack
}

struct DuoBatchResult: Equatable {
    let outcomes: [String: DuoCheckResult]

    func count(_ result: DuoCheckResult) -> Int {
        outcomes.values.filter { $0 == result }.count
    }

    func summaryNames(for result: DuoCheckResult, names: [String: String]) -> String {
        let ids = outcomes.keys.filter { outcomes[$0] == result }.sorted()
        return ids.map { names[$0] ?? $0 }.joined(separator: "、")
    }
}

/// Which SDK tag the user asks the writer to stamp, per app.
/// The recommended option stamps Douyin 27.0.0 (its own current
/// adaptation level; forcing 27.1 separated its video, overlay
/// and navigation geometry on device) and everything else
/// 27.1.0. The fixed options stamp every selected app alike so
/// the user can contrast 27.1 on Douyin; the system option
/// follows the running OS including its patch level. The page
/// shows the exact values and the write is verified by re-read.
enum DuoTargetOption: String, CaseIterable {
    case recommended, v271, v272, system

    static let douyinBundleID = "com.ss.iphone.ugc.Aweme"

    func version(for bundleID: String, systemMajor: Int,
                 systemMinor: Int, systemPatch: Int) -> DuoSDKVersion {
        switch self {
        case .recommended:
            return bundleID == Self.douyinBundleID
                ? DuoSDKVersion(major: 27, minor: 0, patch: 0)
                : DuoSDKVersion(major: 27, minor: 1, patch: 0)
        case .v271:
            return DuoSDKVersion(major: 27, minor: 1, patch: 0)
        case .v272:
            return DuoSDKVersion(major: 27, minor: 2, patch: 0)
        case .system:
            return DuoSDKVersion(major: systemMajor, minor: systemMinor, patch: systemPatch)
        }
    }

    func currentVersion(for bundleID: String) -> DuoSDKVersion {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return version(for: bundleID, systemMajor: os.majorVersion,
                       systemMinor: os.minorVersion, systemPatch: os.patchVersion)
    }
}

extension DuoAdaptationEngine {
    /// Compare two independent reads by installation. No database write or
    /// string parsing. "rolledBack" requires an observed *transition* back
    /// to an original value, not merely a stale item in the old forced set.
    /// With `expected`, an app counts as confirmed only when the re-read
    /// SDK equals the value the writer was asked to stamp.
    static func verifyConfigurations(
        requests: [String: DuoReading], observed: [String: DuoReading]?,
        confirmed: [String: DuoReading], originals: [String: DuoSDKVersion] = [:],
        expected: [String: DuoSDKVersion] = [:]
    ) -> DuoBatchResult {
        var outcomes = [String: DuoCheckResult]()
        for (id, before) in requests {
            guard let observed else {
                outcomes[id] = .failed
                continue
            }
            guard let now = observed[id], before.install.id == id,
                  !before.install.container.isEmpty, before.install == now.install else {
                outcomes[id] = .skipped
                continue
            }
            if let target = expected[id] {
                if now.sdk != target {
                    outcomes[id] = .failed
                } else {
                    outcomes[id] = before.sdk == now.sdk ? .unchanged : .confirmed
                }
            } else if let expected = originals[id] {
                if now.sdk != expected {
                    outcomes[id] = .failed
                } else {
                    outcomes[id] = before.sdk == now.sdk ? .unchanged : .rolledBack
                }
            } else if now.sdk != before.sdk {
                outcomes[id] = .failed
            } else {
                outcomes[id] = confirmed[id] == now ? .unchanged : .confirmed
            }
        }
        return DuoBatchResult(outcomes: outcomes)
    }
}

enum DuoSurface: String, CaseIterable, Codable {
    case outer, landscape, portrait
}

enum DuoObservation: String, CaseIterable, Codable {
    case untested, normal, windowed, narrow, content, navigation, touch, incompatible
}

/// Findings are entered by the user, never inferred from this app's own
/// geometry. Switching one surface must not change another surface.
struct DuoFindings: Equatable, Codable {
    var outer = DuoObservation.untested
    var landscape = DuoObservation.untested
    var portrait = DuoObservation.untested

    subscript(surface: DuoSurface) -> DuoObservation {
        get {
            switch surface {
            case .outer: return outer
            case .landscape: return landscape
            case .portrait: return portrait
            }
        }
        set {
            switch surface {
            case .outer: outer = newValue
            case .landscape: landscape = newValue
            case .portrait: portrait = newValue
            }
        }
    }

    var innerUntested: Bool { landscape == .untested && portrait == .untested }
}

struct DuoReview: Equatable, Codable {
    let reading: DuoReading
    var findings = DuoFindings()
    var restartChecked = false
}

/// Effects are scoped to one foreground session: v1 has no app build, and
/// even an exact cache match is not proof that an app did not update. Keep
/// older user notes as history rather than reasserting them as current.
struct DuoSession {
    private(set) var readings = [String: DuoReading]()
    private(set) var confirmed = [String: DuoReading]()
    private(set) var outcomes = [String: DuoCheckResult]()
    private(set) var pending = Set<String>()
    private(set) var reviews = [String: DuoReview]()

    mutating func reconcile(_ next: [String: DuoReading]) {
        let same = Set(next.keys.filter { next[$0] == readings[$0] })
        pending.formIntersection(same)
        confirmed = confirmed.filter { same.contains($0.key) }
        outcomes = outcomes.filter { same.contains($0.key) }
        reviews = reviews.filter { same.contains($0.key) }
        readings = next
    }

    mutating func invalidate() {
        confirmed.removeAll()
        outcomes.removeAll()
        reviews.removeAll()
    }

    // A choice refers to a concrete target, not a blanket consent for future targets.
    mutating func resetSelection() { pending.removeAll() }

    mutating func setPending(_ reading: DuoReading, _ selected: Bool) {
        let id = reading.install.id
        guard readings[id] == reading else { return }
        if selected { pending.insert(id) } else { pending.remove(id) }
    }

    mutating func accept(_ batch: DuoBatchResult, requests: [String: DuoReading],
                         observed: [String: DuoReading]?) {
        if let observed { reconcile(observed) }
        for (id, result) in batch.outcomes {
            guard let request = requests[id], let current = readings[id],
                  request.install == current.install else { continue }
            outcomes[id] = result
            switch result {
            case .confirmed, .unchanged, .rolledBack:
                guard observed?[id] == current else { continue }
                confirmed[id] = current
                pending.remove(id)
            case .failed, .skipped:
                confirmed[id] = nil
            case .pending: break
            }
        }
    }

    mutating func record(_ review: DuoReview) {
        let id = review.reading.install.id
        guard readings[id] == review.reading else { return }
        reviews[id] = review
    }
}
