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
/// from GestaltX/Shortcuts/LilaShiftShortcuts.swift and the three
/// VPN actions from NetworkHubVPNIntents.swift.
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
            intent: ConnectVPNIntent(),
            phrases: [
                "用\(.applicationName)连接 VPN",
                "Connect VPN with \(.applicationName)",
            ],
            shortTitle: "Connect VPN",
            systemImageName: "lock.shield"
        )
        AppShortcut(
            intent: DisconnectVPNIntent(),
            phrases: [
                "用\(.applicationName)断开 VPN",
                "Disconnect VPN with \(.applicationName)",
            ],
            shortTitle: "Disconnect VPN",
            systemImageName: "lock.slash"
        )
        // SwitchVPNNodeIntent is deliberately not an AppShortcut:
        // its node parameter has no default value, which
        // AppShortcutsProvider entries require. The action still
        // appears in the Shortcuts app's action list on its own.
    }
}
