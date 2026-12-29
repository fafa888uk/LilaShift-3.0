// SPDX-License-Identifier: GPL-3.0-only
// Facet shortcut actions (line I2): clear badges (all / one app),
// clear badges + respring, and refresh SpringBoard — four App
// Intents reusing BadgeStore and the NeoSpring presentation path.
// The respring itself is a WebKit view technique, so that intent
// opens the app and posts a request the Facet host consumes.
import AppIntents
import Foundation

enum FacetShortcutCore {
    static func clearAllBadges() -> String {
        do {
            try BadgeStore.shared.clearAllBadges { _ in }
            return LilaCopy.localized("已清除全部应用角标。", "Cleared all app badges.")
        } catch {
            return LilaCopy.localized("清除角标失败：", "Failed to clear badges: ") + error.localizedDescription
        }
    }

    static func clearBadge(bundleID: String) -> String {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            return LilaCopy.localized("没有给出应用标识。", "No app bundle identifier given.")
        }
        do {
            // An empty value deletes the badge entry (BadgeStore
            // treats "" / "0" as clear, verified by read-back).
            try BadgeStore.shared.setBadge("", for: id) { _ in }
            return LilaCopy.localized("已清除该应用角标。", "Cleared that app's badge.")
        } catch {
            return LilaCopy.localized("清除角标失败：", "Failed to clear badge: ") + error.localizedDescription
        }
    }
}

/// File-class shortcut gate (line I2, reserved): the read/write
/// switches line G1's W-24 governance set references. Both default
/// off; file-class shortcut actions themselves are not in this line.
enum FileShortcutGate {
    static let readKey = "lila.shortcuts.fileReadEnabled"
    static let writeKey = "lila.shortcuts.fileWriteEnabled"
    static var readEnabled: Bool { UserDefaults.standard.bool(forKey: readKey) }
    static var writeEnabled: Bool { UserDefaults.standard.bool(forKey: writeKey) }
}

struct RefreshSpringBoardRequest {
    static let key = "LilaShift.Shortcuts.RespringRequest"
}

struct ClearAllAppBadgesIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear All App Badges"
    static let description = IntentDescription("Clear every app badge through the badge store, verified by read-back.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = FacetShortcutCore.clearAllBadges()
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct ClearAppBadgeIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear App Badge"
    static let description = IntentDescription("Clear the badge of one app, by bundle identifier, verified by read-back.")
    static let openAppWhenRun = false

    @Parameter(title: "Bundle Identifier")
    var bundleID: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = FacetShortcutCore.clearBadge(bundleID: bundleID)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct RefreshSpringBoardIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh SpringBoard"
    static let description = IntentDescription("Open LilaShift and refresh SpringBoard (NeoSpring).")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(UUID().uuidString, forKey: RefreshSpringBoardRequest.key)
        return .result()
    }
}

struct ClearBadgesAndRespringIntent: AppIntent {
    static let title: LocalizedStringResource = "Clear Badges & Respring"
    static let description = IntentDescription("Clear every app badge, then open LilaShift and refresh SpringBoard (NeoSpring).")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = FacetShortcutCore.clearAllBadges()
        UserDefaults.standard.set(UUID().uuidString, forKey: RefreshSpringBoardRequest.key)
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
