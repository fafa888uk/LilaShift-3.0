// SPDX-License-Identifier: GPL-3.0-only
//
//  AccessRouteState.swift
//  P-01: the process-wide single source of truth for "which
//  device-access route is in effect right now".
//
//  Before this existed, the route decision lived in at least
//  three places that each re-judged for themselves: the Swift
//  lease loop in DeviceAccessProvider (legacy worse_query vs
//  the splork D layer), GXMGTokenAccess's internal dispatch,
//  and the customization layer's route selection. Each kept
//  its own diagnostics, so one channel could retry a route
//  another channel had already proven dead in this process,
//  and the UI had no single answer to "what route are we on".
//
//  This store only aggregates outcomes — it changes no
//  acquisition algorithm. Producers record the outcome of an
//  attempt they already made; consumers (the probe page, the
//  home/status surfaces) read the aggregated state. A route
//  that failed in this process is latched: automatic attempts
//  skip it until an explicit user retry resets the latch or a
//  success is recorded (the same fail-once discipline the
//  reference implementations use, so a dead route is not
//  re-raced on every view refresh). Route transitions are
//  first-class session-log events: producers' outcomes are
//  drained into the GestaltManager session log.
//
//  The customization layer needs no second store: its
//  selected route already delegates to the GX layer's single
//  GXAccessRouteSelected() storage (verified in
//  GXCustomizationAccess.m), so the selection cannot diverge;
//  what this store adds is the outcome side (which route
//  actually worked), which neither selection storage had.

import Foundation

/// One device-access route whose outcome is tracked.
enum AccessRouteKind: String, CaseIterable, Sendable {
    /// The legacy worse_query lease loop (below iOS 27.3).
    case worseQuery = "worse_query"
    /// The splork D layer (GXMGTokenAccess): hotd0g parent
    /// grant + single-group race on 27.3+, legacy query below.
    case mgCache = "mgcache"

    /// Neutral user-facing name for the route. The rawValue is
    /// an internal identifier — route-evidence strings are parsed
    /// against it (`AccessRouteState.feed`) — so it keeps its
    /// codename values; surfaces that show the route to the user
    /// (the access probe's "effective route" line) use this
    /// display name instead.
    var displayName: String {
        switch self {
        case .worseQuery: return LilaCopy.localized("查询路线", "Query route")
        case .mgCache: return LilaCopy.localized("缓存路线", "Cache route")
        }
    }

    /// The one display mapping for internal route values, shared
    /// by every surface that renders a route value for the user.
    /// This is the same mapping `AccessProbeView`'s
    /// `displayName(forDiagnosticsValue:)` applies at display
    /// time (its three cases return exactly these names — the
    /// two route cases resolve through `displayName` above, and
    /// the combined mode literal is identical), extended with
    /// the `mgcache` rawValue itself. Values that are not route
    /// codenames pass through unchanged.
    static func displayName(forDiagnosticsValue value: String) -> String {
        switch value {
        case "splork", "mgcache":
            return AccessRouteKind.mgCache.displayName
        case "worse_query":
            return AccessRouteKind.worseQuery.displayName
        case "splork+legacy":
            return LilaCopy.localized("缓存路线+旧查询", "Cache route + legacy query")
        default:
            return value
        }
    }

    /// Sanitizes a free-form detail string for the session log:
    /// internal route values embedded inside a longer string
    /// (route-evidence strings such as
    /// "route=worse_query, …" or "via=fallback after
    /// worse_query") are replaced with their neutral display
    /// names, longest literals first so "splork+legacy" is
    /// mapped before "splork". This is display-only: the
    /// evidence string itself, its generation and its parsing
    /// (`feed`) keep the internal values untouched. The
    /// `hotd0g` / `NeoSpring` replacements follow the neutral
    /// wording already used for log lines elsewhere ("access"
    /// / "respring"); neither literal occurs in any current
    /// route-evidence string, they are covered defensively so
    /// a future evidence string cannot leak them into the log.
    static func logDisplayText(_ text: String) -> String {
        var out = text
        out = out.replacingOccurrences(
            of: "splork+legacy",
            with: displayName(forDiagnosticsValue: "splork+legacy"))
        out = out.replacingOccurrences(
            of: "worse_query",
            with: AccessRouteKind.worseQuery.displayName)
        out = out.replacingOccurrences(
            of: "splork",
            with: AccessRouteKind.mgCache.displayName)
        out = out.replacingOccurrences(
            of: "mgcache",
            with: AccessRouteKind.mgCache.displayName)
        out = out.replacingOccurrences(of: "hotd0g", with: "access")
        out = out.replacingOccurrences(of: "NeoSpring", with: "respring")
        return out
    }
}

/// The recorded outcome of the most recent attempt on a route.
struct AccessRouteOutcome: Equatable, Sendable {
    let route: AccessRouteKind
    let succeeded: Bool
    let detail: String
    let at: Date
}

final class AccessRouteState: @unchecked Sendable {
    static let shared = AccessRouteState()

    private let lock = NSLock()
    private var outcomes: [AccessRouteKind: AccessRouteOutcome] = [:]
    private var effective: AccessRouteKind?
    private var transitionLines: [String] = []
    private var pendingLogLines: [String] = []

    /// Records the outcome of an attempt a producer already
    /// made. A success makes the route the effective one and
    /// clears its failure latch; a failure latches the route
    /// for automatic attempts but never revokes a route that
    /// succeeded earlier (a held lease stays held). Only an
    /// outcome *change* becomes a transition event, so repeated
    /// identical attempts do not flood the session log.
    func record(route: AccessRouteKind, succeeded: Bool, detail: String, at: Date = Date()) {
        lock.lock()
        let previous = outcomes[route]
        outcomes[route] = AccessRouteOutcome(route: route, succeeded: succeeded,
                                             detail: detail, at: at)
        if succeeded { effective = route }
        let changed = previous?.succeeded != succeeded
        if changed {
            // Session-log line: the route is named by its
            // neutral display name and the detail is sanitized
            // at this generation point only — the stored
            // outcome and the evidence string keep the internal
            // values their parsers and tests rely on.
            let line = "Access route \(route.displayName): \(succeeded ? "available" : "failed") — \(AccessRouteKind.logDisplayText(detail))"
            transitionLines.append(line)
            if transitionLines.count > 100 {
                transitionLines.removeFirst(transitionLines.count - 100)
            }
            pendingLogLines.append(line)
        }
        lock.unlock()
    }

    /// Feeds the store from DeviceAccessProvider's existing
    /// route-evidence strings, so the one place that already
    /// records every acquisition outcome also populates the
    /// shared state — no second recording site to drift.
    /// Per-group coverage failures ("lease released as fake
    /// success") are deliberately not latched: the loop is
    /// still trying other groups, and the definitive outcome
    /// is recorded by the line that ends the acquisition.
    static func feed(evidence: String) {
        let state = AccessRouteState.shared
        if evidence.hasPrefix("route=mgcache") {
            if evidence.contains("coverage=gx token-path verified") {
                state.record(route: .mgCache, succeeded: true, detail: evidence)
            } else if evidence.contains("result=failed") {
                state.record(route: .mgCache, succeeded: false, detail: evidence)
            }
        } else if evidence.hasPrefix("route=worse_query") {
            if evidence.contains("coverage=trial-read plist verified") {
                state.record(route: .worseQuery, succeeded: true, detail: evidence)
            }
        } else if evidence.hasPrefix("route=none granted") {
            state.record(route: .worseQuery, succeeded: false, detail: evidence)
            state.record(route: .mgCache, succeeded: false, detail: evidence)
        }
    }

    func lastOutcome(for route: AccessRouteKind) -> AccessRouteOutcome? {
        lock.lock(); defer { lock.unlock() }
        return outcomes[route]
    }

    /// The route that most recently succeeded in this process,
    /// if any.
    var effectiveRoute: AccessRouteKind? {
        lock.lock(); defer { lock.unlock() }
        return effective
    }

    /// The failure latch: after a recorded failure, automatic
    /// attempts must skip this route. Only an explicit retry
    /// (`resetLatch`) or a recorded success clears it.
    func automaticAttemptAllowed(for route: AccessRouteKind) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return outcomes[route].map { $0.succeeded } ?? true
    }

    /// Clears one route's failure latch for an explicit,
    /// user-initiated retry. A recorded success is never
    /// erased by this.
    func resetLatch(for route: AccessRouteKind) {
        lock.lock()
        if outcomes[route]?.succeeded == false {
            outcomes.removeValue(forKey: route)
        }
        lock.unlock()
    }

    /// Transition events not yet written to the session log.
    /// Drained by GestaltManager, which owns the log.
    func drainPendingLogLines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let lines = pendingLogLines
        pendingLogLines = []
        return lines
    }

    /// All recorded transition lines (bounded, oldest first).
    var transitions: [String] {
        lock.lock(); defer { lock.unlock() }
        return transitionLines
    }
}

/// Support verdicts the way the 27.3-era tools settled them:
/// a build string is only *syntax-checked* (never matched
/// against a whitelist of blessed builds — a legal build the
/// table does not know must still get its runtime probe), and
/// the claim "supported" is decided by the runtime probe
/// result, fail-closed. A malformed build string is rejected
/// before any probe runs.
enum AccessSupportPolicy {
    enum Verdict: String, Sendable {
        case works
        case limited
        case unavailable
        case unknown

        var title: String {
            switch self {
            case .works: return LilaCopy.localized("可用", "Works")
            case .limited: return LilaCopy.localized("受限", "Limited")
            case .unavailable: return LilaCopy.localized("不可用", "Unavailable")
            case .unknown: return LilaCopy.localized("尚未探测", "Not probed yet")
            }
        }
    }

    /// Shape of a real iOS build train string: two digits, one
    /// uppercase train letter, digits, optional lowercase
    /// suffix (24A446, 24C69, 24C101, 24C5037i). Syntax only.
    static func buildSyntaxValid(_ build: String?) -> Bool {
        guard let build, !build.isEmpty else { return false }
        return build.range(of: #"^\d{2}[A-Z]\d+[a-z]?$"#, options: .regularExpression) != nil
    }

    /// The verdict for one probed channel. Fail-closed: an
    /// invalid build string is unavailable without a probe; a
    /// timeout is limited (the channel may answer slowly), a
    /// denial is unavailable, and no probe means no claim.
    static func verdict(build: String?, probe: DeviceAccessProvider.LiveProbeOutcome?) -> Verdict {
        guard buildSyntaxValid(build) else { return .unavailable }
        switch probe {
        case .available: return .works
        case .timedOut: return .limited
        case .denied: return .unavailable
        case nil: return .unknown
        }
    }
}
