// SPDX-License-Identifier: GPL-3.0-only
import AppIntents
import Foundation

struct OpenLilaShiftNetworkHub: AppIntent {
    static let title: LocalizedStringResource = "Open Network Hub"
    static let openAppWhenRun = true
    static let requestKey = "LilaShift.NetworkHub.ShortcutRoute"

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(UUID().uuidString, forKey: Self.requestKey)
        return .result()
    }
}

struct LilaShiftNetworkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenLilaShiftNetworkHub(),
            phrases: ["Open Network Hub in \(.applicationName)"],
            shortTitle: "Network Hub",
            systemImageName: "network"
        )
    }
}
