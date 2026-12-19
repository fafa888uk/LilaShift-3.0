// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Darwin
import Foundation
import NetworkExtension
import SwiftUI
import UIKit
import UserNotifications

/// 解锁后自动恢复 (merged 2026-12-20 from the clean-room
/// AutoRestore prototype, device-verified build 4: after reboot,
/// opening the app jumps to Shadowrocket via
/// shadowrocket://connect and the VPN connects). No AutoRun
/// code; AutoRun is closed-source and only the idea is shared.
/// Honest limits: iOS does not allow silent auto-launch after
/// unlock — the sequence runs when LilaShift is opened, a
/// widget/notification is tapped; once per boot cycle.
enum AutoRestoreKind: String, Codable, CaseIterable, Identifiable {
    case app, shortcut, web, wait
    var id: String { rawValue }
    var title: String {
        switch self {
        case .app: return LilaCopy.localized("打开应用", "Open App")
        case .shortcut: return LilaCopy.localized("运行快捷指令", "Run Shortcut")
        case .web: return LilaCopy.localized("打开网址", "Open URL")
        case .wait: return LilaCopy.localized("等待", "Wait")
        }
    }
}

struct AutoRestoreItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: AutoRestoreKind = .app
    var title: String = ""
    var value: String = ""
    var delaySeconds: Int = 2
    var enabled: Bool = true

    var targetURL: URL? {
        switch kind {
        case .app, .web:
            return URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines))
        case .shortcut:
            var components = URLComponents()
            components.scheme = "shortcuts"
            components.host = "run-shortcut"
            components.queryItems = [URLQueryItem(name: "name", value: value)]
            return components.url
        case .wait:
            return nil
        }
    }
}

struct AutoRestoreHistory: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var text: String
    var success: Bool
}

@MainActor
final class AutoRestoreEngine: ObservableObject {
    static let shared = AutoRestoreEngine()
    private static let prefix = "lilashift.autorestore."

    @Published var items: [AutoRestoreItem] = [] {
        didSet { save(items, key: "items") }
    }
    @Published var history: [AutoRestoreHistory] = [] {
        didSet { save(Array(history.prefix(100)), key: "history") }
    }
    @Published var autoEnabled: Bool {
        didSet { UserDefaults.standard.set(autoEnabled, forKey: Self.prefix + "autoEnabled") }
    }
    @Published var running = false
    @Published var status = LilaCopy.localized("待命", "Ready")
    @Published var vpnStatus: String?

    private var queue: [AutoRestoreItem] = []
    private var index = 0
    private var awaitingReturn = false
    private var wasBackgrounded = false
    private var task: Task<Void, Never>?

    private init() {
        autoEnabled = UserDefaults.standard.bool(forKey: Self.prefix + "autoEnabled")
        items = Self.load("items") ?? [
            AutoRestoreItem(kind: .app,
                            title: LilaCopy.localized("打开小火箭并连接 VPN", "Open Shadowrocket and connect VPN"),
                            value: "shadowrocket://connect", delaySeconds: 3),
            AutoRestoreItem(kind: .shortcut,
                            title: LilaCopy.localized("恢复常用应用", "Restore favorite apps"),
                            value: "恢复常用应用", delaySeconds: 2, enabled: false),
        ]
        history = Self.load("history") ?? []
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: prefix + key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: Self.prefix + key)
        }
    }

    var bootTime: Int {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        return sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 ? Int(tv.tv_sec) : 0
    }

    func log(_ text: String, success: Bool = true) {
        history.insert(AutoRestoreHistory(text: text, success: success), at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
    }

    /// Once per boot cycle, only when the user opens LilaShift
    /// (or taps the widget/notification that opens it).
    func checkAfterBoot() {
        let boot = bootTime
        let defaults = UserDefaults.standard
        let lastRunBoot = defaults.integer(forKey: Self.prefix + "lastRunBootTime")
        guard autoEnabled, boot > 0, boot != lastRunBoot else { return }
        if start() {
            defaults.set(boot, forKey: Self.prefix + "lastRunBootTime")
            log(LilaCopy.localized("检测到设备已重启，开始自动恢复",
                                   "Reboot detected; starting auto restore"))
        }
    }

    @discardableResult
    func start() -> Bool {
        guard !running else { return false }
        queue = items.filter(\.enabled)
        guard !queue.isEmpty else {
            status = LilaCopy.localized("没有已启用的恢复项目", "No enabled restore items")
            log(status, success: false)
            return false
        }
        running = true
        index = 0
        awaitingReturn = false
        wasBackgrounded = false
        status = LilaCopy.localized("恢复中", "Restoring")
        runNext()
        return true
    }

    func stop() {
        task?.cancel()
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["lilashift.autorestore.return"])
        running = false
        awaitingReturn = false
        status = LilaCopy.localized("已停止", "Stopped")
        log(status)
    }

    func scenePhaseChanged(active: Bool) {
        if !active, running { wasBackgrounded = true }
        if active, running, awaitingReturn, wasBackgrounded {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: ["lilashift.autorestore.return"])
            awaitingReturn = false
            wasBackgrounded = false
            runNext()
        }
    }

    private func runNext() {
        guard running else { return }
        guard index < queue.count else {
            running = false
            status = LilaCopy.localized("恢复序列完成", "Restore sequence finished")
            log(status)
            return
        }
        let item = queue[index]
        let title = item.title.isEmpty ? item.kind.title : item.title
        status = "\(index + 1)/\(queue.count)：\(title)"
        task = Task { [weak self] in
            guard let self else { return }
            let delay = max(0, item.delaySeconds)
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, self.running else { return }
            if item.kind == .wait {
                self.log(LilaCopy.localized("等待 \(delay) 秒完成", "Waited \(delay)s"))
                self.index += 1
                self.runNext()
                return
            }
            guard let url = item.targetURL else {
                self.log(LilaCopy.localized("\(title)：地址无效", "\(title): invalid URL"),
                         success: false)
                self.index += 1
                self.runNext()
                return
            }
            if await UIApplication.shared.open(url) {
                self.log(LilaCopy.localized("\(title)：已打开", "\(title): opened"))
                self.index += 1
                if self.index < self.queue.count {
                    self.awaitingReturn = true
                    self.status = LilaCopy.localized(
                        "已打开\(title)，返回紫序后继续下一步",
                        "Opened \(title); return to LilaShift to continue")
                    self.notifyReturn()
                } else {
                    self.runNext()
                }
            } else {
                self.log(LilaCopy.localized(
                    "\(title)：打开失败，应用可能未安装或地址不受支持",
                    "\(title): failed to open; app may not be installed"),
                    success: false)
                self.index += 1
                self.runNext()
            }
        }
    }

    private func notifyReturn() {
        let content = UNMutableNotificationContent()
        content.title = LilaCopy.localized("自动恢复未完成", "Auto restore unfinished")
        content.body = LilaCopy.localized("点此返回紫序，继续下一步恢复。",
                                          "Tap to return to LilaShift and continue.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "lilashift.autorestore.return", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
    }

    /// Real VPN state read; third-party VPN configs are not
    /// visible to LilaShift and that is reported as-is.
    func checkVPN() async {
        let manager = NEVPNManager.shared()
        do {
            try await manager.loadFromPreferences()
            let state: String
            switch manager.connection.status {
            case .connected: state = LilaCopy.localized("已连接", "Connected")
            case .connecting, .reasserting: state = LilaCopy.localized("连接中", "Connecting")
            case .disconnecting: state = LilaCopy.localized("断开中", "Disconnecting")
            case .disconnected: state = LilaCopy.localized("未连接", "Not connected")
            case .invalid: state = LilaCopy.localized("无可用配置", "No configuration")
            @unknown default: state = LilaCopy.localized("未知", "Unknown")
            }
            let onDemand = manager.isOnDemandEnabled
                ? LilaCopy.localized("按需连接已开", "On-demand on")
                : LilaCopy.localized("按需连接未开", "On-demand off")
            vpnStatus = "\(state) · \(onDemand)"
            log(LilaCopy.localized("系统 VPN 状态：\(vpnStatus ?? state)",
                                   "System VPN: \(vpnStatus ?? state)"))
        } catch {
            vpnStatus = LilaCopy.localized("未读取到", "Unavailable")
            log(LilaCopy.localized("系统 VPN 检测失败", "System VPN check failed"),
                success: false)
        }
    }
}

struct AutoRestoreView: View {
    @ObservedObject private var engine = AutoRestoreEngine.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Toggle(LilaCopy.localized("重启后自动恢复", "Auto restore after reboot"),
                       isOn: $engine.autoEnabled)
                Text(engine.status)
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                HStack {
                    Button(engine.running
                           ? LilaCopy.localized("停止", "Stop")
                           : LilaCopy.localized("立即执行", "Run Now")) {
                        if engine.running { engine.stop() } else { engine.start() }
                    }
                    Spacer()
                    Button(LilaCopy.localized("检测 VPN 状态", "Check VPN")) {
                        Task { await engine.checkVPN() }
                    }
                }
                if let vpn = engine.vpnStatus {
                    Text(vpn).font(.subheadline).foregroundStyle(LilaColors.muted)
                }
            } footer: {
                Text(LilaCopy.localized(
                    "触发方式：重启后打开紫序（或点小组件/通知）才会执行，同一次开机只自动执行一次。iOS 不允许解锁后静默自启。紫序自身 VPN 可开按需连接、小火箭可在其设置开「始终开启」，这两条由系统自动连接，不依赖本序列。",
                    "Runs when you open LilaShift after a reboot (or tap its widget/notification), once per boot. iOS does not allow silent auto-launch after unlock. LilaShift VPN on-demand and Shadowrocket Always On connect at system level without this sequence."))
            }
            Section(LilaCopy.localized("恢复序列", "Restore Sequence")) {
                ForEach($engine.items) { $item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Toggle("", isOn: $item.enabled).labelsHidden()
                            TextField(LilaCopy.localized("名称", "Title"), text: $item.title)
                                .font(.body.bold())
                            Picker("", selection: $item.kind) {
                                ForEach(AutoRestoreKind.allCases) { kind in
                                    Text(kind.title).tag(kind)
                                }
                            }
                            .labelsHidden()
                        }
                        if item.kind != .wait {
                            TextField(item.kind == .shortcut
                                      ? LilaCopy.localized("快捷指令名称", "Shortcut name")
                                      : "URL",
                                      text: $item.value)
                                .font(.subheadline.monospaced())
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                        Stepper(LilaCopy.localized("等待 \(item.delaySeconds) 秒",
                                                   "Wait \(item.delaySeconds)s"),
                                value: $item.delaySeconds, in: 0...30)
                            .font(.subheadline)
                    }
                }
                .onDelete { engine.items.remove(atOffsets: $0) }
                .onMove { engine.items.move(fromOffsets: $0, toOffset: $1) }
                Button(LilaCopy.localized("添加步骤", "Add Step")) {
                    engine.items.append(AutoRestoreItem())
                }
                Button(LilaCopy.localized("添加小火箭连接预设", "Add Shadowrocket Connect Preset")) {
                    engine.items.append(AutoRestoreItem(
                        kind: .app,
                        title: LilaCopy.localized("打开小火箭并连接 VPN",
                                                  "Open Shadowrocket and connect VPN"),
                        value: "shadowrocket://connect", delaySeconds: 3))
                }
            }
            if !engine.history.isEmpty {
                Section(LilaCopy.localized("历史记录", "History")) {
                    ForEach(engine.history.prefix(20)) { entry in
                        HStack(alignment: .top) {
                            Image(systemName: entry.success
                                  ? "checkmark.circle" : "exclamationmark.circle")
                                .foregroundStyle(entry.success
                                                 ? LilaColors.success : LilaColors.error)
                            VStack(alignment: .leading) {
                                Text(entry.text).font(.subheadline)
                                Text(entry.date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(LilaColors.muted)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(LilaCopy.localized("解锁后自动恢复", "Auto Restore After Unlock"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .onChange(of: scenePhase) { _, phase in
            engine.scenePhaseChanged(active: phase == .active)
        }
        .task { engine.checkAfterBoot() }
    }
}
