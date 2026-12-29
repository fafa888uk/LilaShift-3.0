// SPDX-License-Identifier: GPL-3.0-only
//
//  BadgeIntents.swift
//  App Intents for the badge / SpringBoard actions, shared by the
//  main app (Shortcuts) and the LilaShiftWidgets extension
//  (Control Center controls, iOS 18+). Adapted from Facet v0.2.6
//  (GPL-3.0) Sources/App/BadgeIntents.swift; see
//  THIRD_PARTY_NOTICES.md.
//
//  The action bodies reuse the existing BadgeStore / NeoSpring
//  paths — nothing here re-implements a write path:
//  - The clear actions call BadgeStore directly. This file is
//    compiled into both the app and the widget extension together
//    with the same BadgeStore / Hotd0g sources, exactly the code
//    the in-app badge tool runs.
//  - A respring cannot run from an extension process (NeoSpring is
//    a WebKit view presented inside the app), so the respring
//    intents open the app and hand the request over through
//    RespringBridge: an in-process notification when the intent
//    already runs inside the app, plus a timestamped flag in the
//    shared App Group defaults that AuroraRootView consumes when
//    the app becomes active.
//

import AppIntents
import Foundation

extension Notification.Name {
    static let facetTriggerRespring = Notification.Name("Facet.triggerRespring")
}

enum RespringBridge {
    /// The App Group both the app and its extensions are signed
    /// with (see GestaltXShare.entitlements / LilaShiftWidgets
    /// entitlements); the only cross-process channel the respring
    /// request can take from the widget extension to the app.
    static let appGroupIdentifier = "group.com.fafa.lilashift.aurora"
    private static let pendingKey = "LilaShift.respringBridge.pending.v1"
    /// A request older than this is stale: the user opened the
    /// app for another reason long after tapping the control, and
    /// an unexpected respring then would be a bug, not a feature.
    static let maxAge: TimeInterval = 120

    static func request() {
        UserDefaults(suiteName: appGroupIdentifier)?
            .set(Date().timeIntervalSince1970, forKey: pendingKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .facetTriggerRespring, object: nil)
        }
    }

    /// App-side: returns true exactly once per fresh request.
    static func consumePending(now: Date = Date()) -> Bool {
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier) else { return false }
        let stamp = defaults.double(forKey: pendingKey)
        guard stamp > 0 else { return false }
        defaults.removeObject(forKey: pendingKey)
        return now.timeIntervalSince1970 - stamp <= maxAge
    }
}

struct BadgeAppEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "App")
    static var defaultQuery = BadgeAppEntityQuery()

    let id: String
    let displayName: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)", subtitle: "\(id)")
    }
}

struct BadgeAppEntityQuery: EntityStringQuery {
    private func loadAll() async -> [BadgeAppEntity] {
        await Task.detached(priority: .userInitiated) {
            let items = (try? BadgeStore.shared.loadBadges { _ in }) ?? []
            return items.map { BadgeAppEntity(id: $0.bundleID, displayName: $0.displayName) }
        }.value
    }

    func entities(for identifiers: [String]) async throws -> [BadgeAppEntity] {
        let all = await loadAll()
        let map = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return identifiers.map { id in
            map[id] ?? BadgeAppEntity(id: id, displayName: id.split(separator: ".").last.map(String.init) ?? id)
        }
    }

    func entities(matching string: String) async throws -> [BadgeAppEntity] {
        let all = await loadAll()
        let q = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.displayName.localizedCaseInsensitiveContains(q) ||
            $0.id.localizedCaseInsensitiveContains(q)
        }
    }

    func suggestedEntities() async throws -> [BadgeAppEntity] {
        await loadAll()
    }
}

struct RefreshSpringBoardIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh SpringBoard"
    static var description = IntentDescription("Reload the home screen to apply system changes")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        RespringBridge.request()
        return .result()
    }
}

struct ClearAllBadgesIntent: AppIntent {
    static var title: LocalizedStringResource = "Clear All App Badges"
    static var description = IntentDescription("Clears all Home Screen red notification badges.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await Task.detached(priority: .userInitiated) {
            try BadgeStore.shared.clearAllBadges { line in
                Task { @MainActor in
                    FacetLog.shared.append("[intent:badges] \(line)")
                }
            }
        }.value

        return .result(dialog: IntentDialog(stringLiteral: L("All badges cleared. Refresh SpringBoard to apply (or force-restart if they don't clear).")))
    }
}

struct ClearBadgesAndRespringIntent: AppIntent {
    static var title: LocalizedStringResource = "Clear Badges & Respring"
    static var description = IntentDescription("Clears all badges or a single app's badge, then refreshes SpringBoard.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "App", description: "Leave empty to clear all apps.")
    var app: BadgeAppEntity?

    init() {}

    init(app: BadgeAppEntity?) {
        self.app = app
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Clear badge for \(\.$app) and respring")
    }

    func perform() async throws -> some IntentResult {
        let targetID = app?.id
        try await Task.detached(priority: .userInitiated) {
            if let targetID, !targetID.isEmpty {
                try BadgeStore.shared.setBadge("", for: targetID) { line in
                    Task { @MainActor in
                        FacetLog.shared.append("[intent:badges] \(line)")
                    }
                }
            } else {
                try BadgeStore.shared.clearAllBadges { line in
                    Task { @MainActor in
                        FacetLog.shared.append("[intent:badges] \(line)")
                    }
                }
            }
        }.value

        await MainActor.run {
            RespringBridge.request()
        }
        return .result()
    }
}

#if !WIDGET_EXTENSION
struct ClearAppBadgeIntent: AppIntent {
    static var title: LocalizedStringResource = "Clear App Badge"
    static var description = IntentDescription("Clears the Home Screen red notification badge for a single app.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "App")
    var app: BadgeAppEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Clear badge for \(\.$app)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let bundleID = app.id
        try await Task.detached(priority: .userInitiated) {
            try BadgeStore.shared.setBadge("", for: bundleID) { line in
                Task { @MainActor in
                    FacetLog.shared.append("[intent:badges] \(line)")
                }
            }
        }.value

        return .result(dialog: IntentDialog(stringLiteral: L("Badge updated. Refresh SpringBoard to apply (or force-restart if it doesn't update).")))
    }
}
#endif
