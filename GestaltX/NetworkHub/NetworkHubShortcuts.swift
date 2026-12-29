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

/// The app's single AppShortcutsProvider (iOS allows one):
/// the Network Hub entry plus the four 快捷指令动作集 actions
/// from GestaltX/Shortcuts/LilaShiftShortcuts.swift, plus the
/// four badge / SpringBoard actions from
/// GestaltX/Facet/App/BadgeIntents.swift (the same intents the
/// Control Center controls in the LilaShiftWidgets extension
/// run). Nine entries, under the ten-shortcut system limit.
struct LilaShiftNetworkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenLilaShiftNetworkHub(),
            phrases: ["Open Network Hub in \(.applicationName)"],
            shortTitle: "Network Hub",
            systemImageName: "network"
        )
        AppShortcut(
            intent: SetVirtualLocationIntent(),
            phrases: [
                "用\(.applicationName)设定虚拟定位",
                "Set virtual location with \(.applicationName)",
            ],
            shortTitle: "Set Virtual Location",
            systemImageName: "mappin.circle.fill"
        )
        AppShortcut(
            intent: StopVirtualLocationIntent(),
            phrases: [
                "用\(.applicationName)停止虚拟定位",
                "Stop virtual location with \(.applicationName)",
            ],
            shortTitle: "Stop Virtual Location",
            systemImageName: "location.slash.fill"
        )
        AppShortcut(
            intent: RefreshSideloadedAppsIntent(),
            phrases: [
                "用\(.applicationName)刷新全部侧载应用",
                "Refresh all sideloaded apps with \(.applicationName)",
            ],
            shortTitle: "Refresh All Sideloaded Apps",
            systemImageName: "arrow.clockwise.circle.fill"
        )
        AppShortcut(
            intent: SideloadExpiryIntent(),
            phrases: [
                "用\(.applicationName)查询侧载到期",
                "Check sideload expiry with \(.applicationName)",
            ],
            shortTitle: "Sideload Expiry Check",
            systemImageName: "calendar.badge.clock"
        )
        AppShortcut(
            intent: ClearBadgesAndRespringIntent(),
            phrases: [
                "Clear badges and respring in \(.applicationName)"
            ],
            shortTitle: "Clear Badges & Respring",
            systemImageName: "bell.slash.circle"
        )
        AppShortcut(
            intent: ClearAllBadgesIntent(),
            phrases: [
                "Clear all app badges in \(.applicationName)",
                "Clear badges with \(.applicationName)"
            ],
            shortTitle: "Clear All App Badges",
            systemImageName: "bell.slash"
        )
        AppShortcut(
            intent: ClearAppBadgeIntent(),
            phrases: [
                "Clear app badge in \(.applicationName)"
            ],
            shortTitle: "Clear App Badge",
            systemImageName: "app.badge"
        )
        AppShortcut(
            intent: RefreshSpringBoardIntent(),
            phrases: [
                "Refresh SpringBoard in \(.applicationName)",
                "Respring with \(.applicationName)"
            ],
            shortTitle: "Refresh SpringBoard",
            systemImageName: "arrow.triangle.2.circlepath"
        )
    }
}
