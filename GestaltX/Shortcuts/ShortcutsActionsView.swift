// SPDX-License-Identifier: GPL-3.0-only
// 快捷指令动作集 page: explains the four original App Intents
// plus the three VPN App Intents, runs the two read/stop actions
// in place through the same core the intents use, and gives the
// automation recipe that pairs with 解锁后自动恢复. No switches:
// everything shown here either runs a real action or opens the
// Shortcuts app. The VPN section also states plainly that no
// widget extension target exists yet, instead of implying a
// home-screen widget ships with the app.
import SwiftUI

struct ShortcutsActionsView: View {
    @Environment(\.openURL) private var openURL
    @State private var running: String?
    @State private var result = ""

    var body: some View {
        List {
            Section {
                actionRow(
                    symbol: "mappin.circle.fill",
                    title: LilaCopy.localized("设定虚拟定位", "Set Virtual Location"),
                    detail: LilaCopy.localized(
                        "选一个收藏地点，或填纬度经度，经 DVT 通道设定虚拟定位。须先连接 LocalDevVPN 并完成配对；通道未连接时会如实报错，不会假装成功。",
                        "Pick a favorite place or type coordinates; sets the virtual location over the DVT channel. LocalDevVPN must be connected and pairing finished; a down tunnel is reported, never faked as success."))
                actionRow(
                    symbol: "location.slash.fill",
                    title: LilaCopy.localized("停止虚拟定位", "Stop Virtual Location"),
                    detail: LilaCopy.localized(
                        "停止正在运行的虚拟定位，系统恢复真实定位。",
                        "Stops the running virtual location; iOS returns to the real location."))
                actionRow(
                    symbol: "arrow.clockwise.circle.fill",
                    title: LilaCopy.localized("刷新全部侧载应用", "Refresh All Sideloaded Apps"),
                    detail: LilaCopy.localized(
                        "用已保存的签名资料重签全部已记录的侧载应用和紫序自身。续签已暂停的应用会跳过并在结果里说明；需要双重验证时会失败并提示到签名页处理。",
                        "Re-signs every recorded sideloaded app and LilaShift itself with the saved material. Paused apps are skipped and reported; a needed two-factor code fails with a pointer to the Signing page."))
                actionRow(
                    symbol: "calendar.badge.clock",
                    title: LilaCopy.localized("侧载到期查询", "Sideload Expiry Check"),
                    detail: LilaCopy.localized(
                        "返回紫序自身和全部已记录侧载应用的到期时间与剩余时长，最早到期排最前，可接「显示通知」或条件判断。",
                        "Returns expiry times and remaining time for LilaShift and every recorded sideloaded app, soonest first; feed it into a notification or a condition."))
            } header: {
                Text(LilaCopy.localized("四个动作", "The four actions"))
            } footer: {
                Text(LilaCopy.localized(
                    "在「快捷指令」应用里新建快捷指令，添加动作时搜索「紫序」即可找到这四个动作；也可以长按主屏幕紫序图标或对 Siri 说动作名称运行。动作在后台运行，不打开紫序界面。",
                    "In the Shortcuts app, create a shortcut and search for LilaShift when adding actions; or long-press the LilaShift icon, or ask Siri by action name. Actions run in the background without opening the LilaShift interface."))
            }

            Section {
                Button {
                    run("expiry") { await ShortcutsActionCore.sideloadExpiryReport() }
                } label: {
                    Label(LilaCopy.localized("立即查询侧载到期", "Check sideload expiry now"),
                          systemImage: "calendar.badge.clock")
                }
                .disabled(running != nil)
                .accessibilityIdentifier("shortcuts-actions.expiry")

                Button(role: .destructive) {
                    run("stop") { await ShortcutsActionCore.stopVirtualLocation() }
                } label: {
                    Label(LilaCopy.localized("立即停止虚拟定位", "Stop virtual location now"),
                          systemImage: "location.slash.fill")
                }
                .disabled(running != nil)
                .accessibilityIdentifier("shortcuts-actions.stop")

                Button {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                } label: {
                    Label(LilaCopy.localized("打开「快捷指令」应用", "Open the Shortcuts app"),
                          systemImage: "square.stack.3d.up.fill")
                }
                .accessibilityIdentifier("shortcuts-actions.openShortcuts")

                if running != nil {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(LilaCopy.localized("运行中…", "Running…"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if !result.isEmpty {
                    Text(result)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("shortcuts-actions.result")
                }
            } header: {
                Text(LilaCopy.localized("在本页试运行", "Try it here"))
            } footer: {
                Text(LilaCopy.localized(
                    "试运行走与快捷指令动作完全相同的代码路径，结果文案与动作返回一致。刷新全部侧载应用不在本页试运行，避免误触重签；请在快捷指令里运行，或到签名页手动续签。",
                    "Try-it runs the exact code path the Shortcuts actions use, with the same result wording. Refresh-all is not offered here to avoid accidental re-signing; run it from Shortcuts or renew manually on the Signing page."))
            }

            Section {
                actionRow(
                    symbol: "lock.shield",
                    title: LilaCopy.localized("连接 VPN", "Connect VPN"),
                    detail: LilaCopy.localized(
                        "用上次使用的节点与连接设置连接紫序内置 VPN，走与网络中心完全相同的隧道管线；未选节点、签名不支持等情况会如实返回原因，不会假装成功。",
                        "Connects LilaShift's built-in VPN with the last used node and settings, through the exact tunnel pipeline of the Network Hub. No selected node or an unsupported signing is reported as the failure it is, never faked."))
                actionRow(
                    symbol: "lock.slash",
                    title: LilaCopy.localized("断开 VPN", "Disconnect VPN"),
                    detail: LilaCopy.localized(
                        "断开紫序内置 VPN，并回读系统状态后回报。",
                        "Disconnects LilaShift's built-in VPN and reports the system state read back afterwards."))
                actionRow(
                    symbol: "arrow.triangle.swap",
                    title: LilaCopy.localized("切换 VPN 节点", "Switch VPN Node"),
                    detail: LilaCopy.localized(
                        "从节点资料库选一个节点切换连接，保留模式、DNS 与规则；连接中切换由隧道管线自行先断后连。全局直连模式下会拒绝并说明原因。该动作带节点参数，只在「快捷指令」应用的动作列表中提供，不占 Siri 短语名额。",
                        "Switches the connection to a library node, keeping mode, DNS and rules; switching mid-connection lets the tunnel pipeline stop and restart itself. Global-direct mode refuses with the reason. This action takes a node parameter, so it is offered in the Shortcuts app's action list only, not as a Siri phrase shortcut."))
            } header: {
                Text(LilaCopy.localized("VPN 动作", "VPN actions"))
            } footer: {
                Text(LilaCopy.localized(
                    "小组件说明：当前安装包没有小组件扩展 target，本页不提供也不假装提供主屏幕小组件；新增小组件需要新增扩展 target（工程结构改动），完成前请用快捷指令或主屏幕长按图标运行上述动作。",
                    "Widget note: this package has no widget extension target, so no home-screen widget is offered or pretended here. A widget needs a new extension target (a project-structure change); until then, run the actions above from Shortcuts or by long-pressing the home-screen icon."))
            }

            Section {
                Text(LilaCopy.localized(
                    "配合「解锁后自动恢复」：在「快捷指令 → 自动化」里建个人自动化，触发选「打开紫序」或充电器连接等时机，动作依次加「刷新全部侧载应用」和「设定虚拟定位」，即可在重启恢复序列之外补上续签与定位恢复。iOS 不允许解锁后静默自启，自动化仍须由打开应用等系统时机触发；设定虚拟定位前 LocalDevVPN 须已连接。",
                    "Pairing with Auto Restore After Unlock: in Shortcuts → Automation, create a personal automation triggered by opening LilaShift or connecting a charger, then add Refresh All Sideloaded Apps and Set Virtual Location to cover renewal and location restore beside the reboot sequence. iOS does not allow silent auto-launch after unlock, so a system trigger is still required; LocalDevVPN must be connected before setting the location."))
                    .font(.subheadline)
            } header: {
                Text(LilaCopy.localized("自动化配方", "Automation recipe"))
            }
        }
        .navigationTitle(L("Shortcuts Actions"))
        .accessibilityIdentifier("shortcuts-actions.page")
    }

    private func actionRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func run(_ id: String, _ work: @escaping @MainActor () async -> String) {
        running = id
        result = ""
        Task { @MainActor in
            result = await work()
            running = nil
        }
    }
}
