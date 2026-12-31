// SPDX-License-Identifier: GPL-3.0-only
// Tunnel-jump selector for virtual location (2026-12-22).
//
// The loopback tunnel does not have to be LocalDevVPN: any
// proxy/VPN app that routes 10.7.0.1/32 back to this device
// works (Shadowrocket Include Route, Surge, Stash, Egern,
// sing-box, ...). This mirrors WrapPin's tunnel-app picker:
// eight apps plus manual and LilaShift built-in. Opening an
// app is never treated as connected; DVTVPNProbe's direct TCP
// probe to 10.7.0.1:49152 decides on return.
import Foundation
import UIKit
import NetworkExtension

/// The OS owns the tunnel; the endpoint and the pairing handshake are separate
/// observations. A route alone never proves service readiness or a valid pairing.
enum DVTChannelEvidence: Equatable {
    case off, changing, needsService, needsPairing, ready

    static func status(system: NEVPNStatus?, service: Bool, verified: Bool) -> Self {
        if let system {
            switch system {
            case .connecting, .reasserting, .disconnecting: return .changing
            case .connected: break
            default: return .off
            }
        }
        guard service else { return .needsService }
        return verified ? .ready : .needsPairing
    }

    var title: String {
        switch self {
        case .off: return LilaCopy.localized("内置回环未连接", "Built-in loopback is off")
        case .changing: return LilaCopy.localized("回环连接状态正在变化", "Loopback is changing state")
        case .needsService: return LilaCopy.localized("回环已连接 · 本机服务待响应", "Loopback connected · waiting for service")
        case .needsPairing: return LilaCopy.localized("本机服务已响应 · 待验证配对", "Local service responded · verify pairing")
        case .ready: return LilaCopy.localized("回环及配对已就绪", "Loopback and pairing ready")
        }
    }
}

enum DVTTunnelApp: String, CaseIterable, Identifiable, Sendable {
    case localDevVPN
    case shadowrocket
    case surge
    case loon
    case stash
    case egern
    case quantumultX
    case singBox
    case manual
    case builtIn

    var id: String { rawValue }
    static let defaultsKey = "LilaShift.dvt.tunnelApp"

    var serviceInterruption: String {
        if self == .builtIn {
            return LilaCopy.localized("本机服务连接中断。请解锁设备并重新检查内置回环。",
                                      "Local service interrupted. Unlock the device and recheck the built-in loopback.")
        }
        return LilaCopy.localized("本机服务连接中断。请核对所选通道「\(displayName)」后重新检查。",
                                  "Local service interrupted. Check the selected tunnel (\(displayName)) and retry.")
    }

    var displayName: String {
        switch self {
        case .localDevVPN: "LocalDevVPN"
        case .shadowrocket: "Shadowrocket"
        case .surge: "Surge"
        case .loon: "Loon"
        case .stash: "Stash"
        case .egern: "Egern"
        case .quantumultX: "Quantumult X"
        case .singBox: "sing-box"
        case .manual: LilaCopy.localized("手动已开启", "Already on (manual)")
        case .builtIn: LilaCopy.localized("紫序内置回环", "LilaShift built-in loopback")
        }
    }

    /// Jump URL. Verified against WrapPin's handoff checklist:
    /// Shadowrocket/Surge/Loon/Stash/Egern can be asked to
    /// start; Quantumult X and sing-box are only opened and
    /// their tunnel is turned on by hand. Manual/built-in
    /// have no external app to open.
    var openURLString: String? {
        switch self {
        case .localDevVPN: DVTVPNProbe.enableURLString
        case .shadowrocket: "shadowrocket://connect"
        case .surge: "surge:///start"
        case .loon: "loon://on"
        case .stash: "stash://start"
        case .egern: "egern:/start"
        case .quantumultX: "quantumult-x://"
        case .singBox: "sing-box://"
        case .manual, .builtIn: nil
        }
    }

    var queryScheme: String? {
        switch self {
        case .localDevVPN: "localdevvpn"
        case .shadowrocket: "shadowrocket"
        case .surge: "surge"
        case .loon: "loon"
        case .stash: "stash"
        case .egern: "egern"
        case .quantumultX: "quantumult-x"
        case .singBox: "sing-box"
        case .manual, .builtIn: nil
        }
    }

    /// Per-app setup guidance shown under the picker.
    var guidance: String {
        switch self {
        case .localDevVPN:
            LilaCopy.localized(
                "LocalDevVPN 已从 App Store 下架，已安装的不要删；点打开后连接隧道再回来检测。",
                "LocalDevVPN was removed from the App Store; do not delete an installed copy. Open it, connect, then return and re-check.")
        case .shadowrocket:
            LilaCopy.localized(
                "小火箭设置开启「包含路由 10.7.0.1/32」，紫序会自动启动内置 EMP 应答端，不用 SideStore；关闭「隧道强制路由」和「包含所有网络」。这样即可替代 LocalDevVPN。",
                "Enable Include Route 10.7.0.1/32 in Shadowrocket; LilaShift starts its built-in EMP responder automatically, no SideStore needed. Disable tunnel forced routing and include-all-networks. This replaces LocalDevVPN.")
        case .surge:
            LilaCopy.localized(
                "Surge iOS 5.23.0+ 按其配对设备隧道设置提供 10.7.0.1 通道；旧版 reflect 已移除，不要用旧教程。",
                "Surge iOS 5.23.0+ provides the 10.7.0.1 paired-device channel with its tunnel setup; reflect was removed in newer versions, do not follow old guides.")
        case .loon:
            LilaCopy.localized(
                "Loon 需配置兼容的设备隧道后开启；旧版 reflect 已移除，注意版本上限。",
                "Configure a compatible device tunnel in Loon, then turn it on; reflect was removed in newer versions, mind the version limit.")
        case .stash, .egern, .singBox:
            LilaCopy.localized(
                "先在该应用配置把 10.7.0.1/32 路由回本机的兼容隧道，再开启后回来检测。",
                "Configure a compatible tunnel routing 10.7.0.1/32 back to this device, turn it on, then return and re-check.")
        case .quantumultX:
            LilaCopy.localized(
                "Quantumult X 只能打开应用，隧道需手动开启；旧版 reflect 已移除，注意版本上限。",
                "Quantumult X can only be opened; turn its tunnel on manually. Reflect was removed in newer versions, mind the version limit.")
        case .manual:
            LilaCopy.localized(
                "其他代理或 VPN 软件只要已正确配置兼容的设备隧道，手动开启后直接点重新检测即可。",
                "Any proxy/VPN with a correctly configured compatible device tunnel works: turn it on manually, then re-check.")
        case .builtIn:
            LilaCopy.localized(
                "Full 版可直接使用紫序内置回环，仅用于本机服务。开始前先断开日常 VPN；完成后可断开回环再连接上网。",
                "Full includes local loopback. Disconnect regular VPN before starting, then stop loopback when finished.")
        }
    }

    var canOpen: Bool {
        guard let scheme = queryScheme, let url = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    @discardableResult
    func open() -> Bool {
        guard let string = openURLString, let url = URL(string: string),
              UIApplication.shared.canOpenURL(url) else { return false }
        UIApplication.shared.open(url)
        return true
    }
}

// MARK: - Default resolution

extension DVTTunnelApp {
    /// The provider a never-touched picker resolves to, by
    /// package: Full packages bundle the packet-tunnel
    /// extension and default to the built-in loopback; Free
    /// packages have no extension and default to Shadowrocket
    /// (its EMP responder route needs no delisted app).
    static func defaultForPackage(hasTunnelExtension: Bool) -> DVTTunnelApp {
        hasTunnelExtension ? .builtIn : .shadowrocket
    }

    /// Resolves the effective provider. A stored choice always
    /// wins — including one stored by an older version — and an
    /// unknown stored value keeps the historical LocalDevVPN
    /// fallback. Only a picker the user never touched (no
    /// stored value) gets the package default.
    static func resolve(storedRawValue: String?,
                        hasTunnelExtension: Bool) -> DVTTunnelApp {
        guard let storedRawValue else {
            return defaultForPackage(hasTunnelExtension: hasTunnelExtension)
        }
        return DVTTunnelApp(rawValue: storedRawValue) ?? .localDevVPN
    }

    /// Set once the user picks a provider in the picker, so a
    /// deliberate choice is never mistaken for a legacy default.
    static let userSelectedKey = "LilaShift.dvt.tunnelApp.userSelected"
    /// One-time migration gate; see migrateLegacyDefaultIfNeeded.
    static let defaultMigrationKey = "LilaShift.dvt.tunnelApp.defaultMigratedV2"

    static func noteUserSelection() {
        UserDefaults.standard.set(true, forKey: userSelectedKey)
    }

    /// One-time migration for upgraders (audit R1 P1-3): builds
    /// before the package default existed resolved a stored
    /// LocalDevVPN value forever, so an upgrader who never chose
    /// anything stayed locked to a delisted app while fresh
    /// installs got the package default. A stored LocalDevVPN
    /// value with no recorded deliberate selection is therefore
    /// rewritten once to the package default. Stored values
    /// cannot be told apart beyond this marker, so a user who
    /// really did pick LocalDevVPN by hand is migrated once as
    /// well — picking it again records the selection and sticks
    /// for good. Any other stored value is left untouched.
    static func migrateLegacyDefaultIfNeeded(hasTunnelExtension: Bool) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: defaultMigrationKey) else { return }
        defaults.set(true, forKey: defaultMigrationKey)
        guard defaults.string(forKey: defaultsKey) == DVTTunnelApp.localDevVPN.rawValue,
              !defaults.bool(forKey: userSelectedKey) else { return }
        defaults.set(defaultForPackage(hasTunnelExtension: hasTunnelExtension).rawValue,
                     forKey: defaultsKey)
    }

    /// Only the status of our own, positively identified loopback profile
    /// counts; a normal proxy, utun interface or saved pairing file does not.
    /// Observing a system-initiated connection does not rewrite the picker.
    static func effective(preferred: Self, loopback: NEVPNStatus?) -> Self {
        switch loopback {
        case .connected?, .connecting?, .reasserting?, .disconnecting?: return .builtIn
        default: return preferred
        }
    }

    /// Display order for the provider list: the built-in
    /// loopback leads on packages that bundle the extension;
    /// every other provider keeps its declared order.
    static func displayOrder(hasTunnelExtension: Bool) -> [DVTTunnelApp] {
        guard hasTunnelExtension else { return allCases }
        return allCases.sorted { $0 == .builtIn && $1 != .builtIn }
    }
}
