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
///
/// Lifecycle: the engine is app-level (owned by the app and
/// triggered from cold launch, Home, and every other tab's
/// return to foreground), and the running sequence is a
/// persisted session — snapshot items, per-step state and
/// phase survive leaving for another app and process death.
/// A boot cycle is only marked complete when the sequence
/// actually finishes; succeeded steps are never repeated,
/// and a step whose open result is unknown after an
/// interruption is left for the user to retry or skip
/// instead of being silently repeated.
///
/// Honest limits: iOS does not allow silent auto-launch after
/// unlock, and background execution is system-limited — the
/// sequence runs when LilaShift is opened (or its
/// widget/notification tapped), jumping to another app
/// pauses it until the user returns, and each external step
/// needs that return before the next one can run.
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

enum AutoRestoreStepState: String, Codable {
    case pending
    /// Counting down the step delay; nothing opened yet.
    case waiting
    /// The open call is in flight. If the process dies
    /// here, whether the target opened is unknown.
    case opening
    case succeeded
    case failed
    case skipped

    var title: String {
        switch self {
        case .pending: return LilaCopy.localized("待执行", "Pending")
        case .waiting: return LilaCopy.localized("等待中", "Waiting")
        case .opening: return LilaCopy.localized("打开中（结果待确认）", "Opening (unconfirmed)")
        case .succeeded: return LilaCopy.localized("已完成", "Done")
        case .failed: return LilaCopy.localized("失败", "Failed")
        case .skipped: return LilaCopy.localized("已跳过", "Skipped")
        }
    }
}

enum AutoRestorePhase: String, Codable {
    case running
    /// An external app was opened; the next step runs when
    /// the user returns to LilaShift.
    case awaitingReturn
    /// Was running when the process died; resumes on the
    /// next foreground unless a step needs a decision.
    case interrupted
    /// Needs a user decision (unknown open result) or was
    /// paused; Continue / Retry / Skip resume it.
    case paused
    case stopped
    case completed
    case partiallyFailed
    case failed

    var isUnfinished: Bool {
        switch self {
        case .running, .awaitingReturn, .interrupted, .paused, .stopped:
            return true
        case .completed, .partiallyFailed, .failed:
            return false
        }
    }

    var title: String {
        switch self {
        case .running: return LilaCopy.localized("恢复中", "Restoring")
        case .awaitingReturn: return LilaCopy.localized("等待返回紫序继续", "Waiting to return to LilaShift")
        case .interrupted: return LilaCopy.localized("上次恢复被中断，可继续", "Last restore was interrupted; can continue")
        case .paused: return LilaCopy.localized("已暂停，等待处理", "Paused, needs attention")
        case .stopped: return LilaCopy.localized("已停止，可继续", "Stopped; can continue")
        case .completed: return LilaCopy.localized("恢复序列完成", "Restore sequence finished")
        case .partiallyFailed: return LilaCopy.localized("恢复部分失败", "Restore partially failed")
        case .failed: return LilaCopy.localized("恢复失败", "Restore failed")
        }
    }
}

/// One restore run, persisted whole so progress, partial
/// failure and the resume point survive process death.
/// Items are a snapshot: editing the sequence mid-run
/// changes the next run, not this one.
struct AutoRestoreSession: Codable, Equatable {
    var id = UUID()
    var bootTime: Int
    var autoTriggered: Bool
    var startedAt = Date()
    var updatedAt = Date()
    var items: [AutoRestoreItem]
    var states: [AutoRestoreStepState]
    var messages: [String?]
    var phase: AutoRestorePhase = .running
    var currentIndex = 0

    var succeededCount: Int { states.filter { $0 == .succeeded }.count }
    var failedCount: Int { states.filter { $0 == .failed }.count }
    var skippedCount: Int { states.filter { $0 == .skipped }.count }
    var remainingCount: Int {
        states.filter { $0 == .pending || $0 == .waiting || $0 == .opening }.count
    }
}

@MainActor
final class AutoRestoreEngine: ObservableObject {
    static let shared = AutoRestoreEngine()
    private static let prefix = "lilashift.autorestore."
    private static let returnNotificationID = "lilashift.autorestore.return"

    @Published var items: [AutoRestoreItem] = [] {
        didSet { save(items, key: "items") }
    }
    @Published var history: [AutoRestoreHistory] = [] {
        didSet { save(Array(history.prefix(100)), key: "history") }
    }
    @Published var autoEnabled: Bool {
        didSet { UserDefaults.standard.set(autoEnabled, forKey: Self.prefix + "autoEnabled") }
    }
    @Published private(set) var session: AutoRestoreSession? {
        didSet {
            if let session { save(session, key: "session") }
            else { UserDefaults.standard.removeObject(forKey: Self.prefix + "session") }
        }
    }
    @Published var status = LilaCopy.localized("待命", "Ready")
    @Published var vpnStatus: String?

    var running: Bool {
        session?.phase == .running || session?.phase == .awaitingReturn
    }

    private var task: Task<Void, Never>?
    private var runGeneration = 0
    private var wasBackgrounded = false
    /// The persisted session was mid-flight when this
    /// process started, so the first foreground resumes it
    /// even though no backgrounding was observed here.
    private var recoveredUnfinished = false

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
        if var restored: AutoRestoreSession = Self.load("session") {
            switch restored.phase {
            case .running:
                // Died mid-run. A waiting step opened
                // nothing and can resume; an opening step
                // may or may not have opened its target, so
                // it is paused for retry/skip, never
                // silently repeated.
                if restored.states.indices.contains(restored.currentIndex),
                   restored.states[restored.currentIndex] == .opening {
                    restored.phase = .paused
                    restored.messages[restored.currentIndex] = LilaCopy.localized(
                        "上次打开结果未确认：目标可能已打开。请选择重试当前或跳过当前。",
                        "The last open result is unconfirmed; the target may already be open. Retry or skip this step.")
                } else {
                    if restored.states.indices.contains(restored.currentIndex),
                       restored.states[restored.currentIndex] == .waiting {
                        restored.states[restored.currentIndex] = .pending
                    }
                    restored.phase = .interrupted
                }
                recoveredUnfinished = true
            case .awaitingReturn, .interrupted:
                recoveredUnfinished = true
            case .paused, .stopped, .completed, .partiallyFailed, .failed:
                break
            }
            session = restored
            updateStatus()
        }
        // Migrate the old mark-at-start boot flag: a boot
        // already marked by an older build is not re-run
        // automatically, but nothing here claims the old
        // sequence completed — manual run stays available.
        let defaults = UserDefaults.standard
        if defaults.integer(forKey: Self.prefix + "completedBootTime") == 0 {
            let legacy = defaults.integer(forKey: Self.prefix + "lastRunBootTime")
            if legacy > 0 {
                defaults.set(legacy, forKey: Self.prefix + "completedBootTime")
            }
        }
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

    private func updateStatus() {
        guard let session else {
            status = LilaCopy.localized("待命", "Ready")
            return
        }
        let progress = LilaCopy.localized(
            "已完成 \(session.succeededCount)，失败 \(session.failedCount)，跳过 \(session.skippedCount)，剩余 \(session.remainingCount)（共 \(session.items.count) 步）",
            "\(session.succeededCount) done, \(session.failedCount) failed, \(session.skippedCount) skipped, \(session.remainingCount) left of \(session.items.count)")
        if session.phase == .running || session.phase == .awaitingReturn,
           session.items.indices.contains(session.currentIndex) {
            let item = session.items[session.currentIndex]
            let title = item.title.isEmpty ? item.kind.title : item.title
            status = "\(session.currentIndex + 1)/\(session.items.count)：\(title) · \(session.phase.title) · \(progress)"
        } else {
            status = "\(session.phase.title) · \(progress)"
        }
    }

    private func mutateSession(_ change: (inout AutoRestoreSession) -> Void) {
        guard var current = session else { return }
        change(&current)
        current.updatedAt = Date()
        session = current
        updateStatus()
    }

    // MARK: - Triggers (app level, idempotent)

    /// Called on cold launch, when Home becomes active and
    /// when any tab returns to the foreground. Resumes an
    /// interrupted/awaiting session first; otherwise runs
    /// the once-per-boot check. Repeated calls while a
    /// step is opening or the user is still in LilaShift
    /// do nothing.
    func appBecameActive() {
        // A session from a previous boot is not resumed
        // step-wise: its succeeded steps predate the reboot
        // and no longer hold. The boot check below starts
        // the new boot's sequence instead.
        if let session, session.bootTime == bootTime,
           session.phase == .awaitingReturn,
           wasBackgrounded || recoveredUnfinished {
            wasBackgrounded = false
            recoveredUnfinished = false
            removeReturnNotification()
            resume()
            return
        }
        if let session, session.bootTime == bootTime,
           session.phase == .interrupted {
            recoveredUnfinished = false
            resume()
            return
        }
        checkAfterBoot()
    }

    func scenePhaseChanged(active: Bool) {
        if !active {
            if running { wasBackgrounded = true }
            return
        }
        appBecameActive()
    }

    /// Once per boot cycle, only when the user opens
    /// LilaShift (or taps the widget/notification that
    /// opens it). The boot is marked complete only when a
    /// sequence finishes, never when it starts.
    func checkAfterBoot() {
        if let session, session.bootTime == bootTime {
            if session.phase.isUnfinished { return }
            // A finished-but-failed run for this boot is not
            // auto-retried on every foreground; the user
            // retries the failed steps explicitly.
            return
        }
        let boot = bootTime
        let completedBoot = UserDefaults.standard
            .integer(forKey: Self.prefix + "completedBootTime")
        guard autoEnabled, boot > 0, boot != completedBoot else { return }
        if start(autoTriggered: true) {
            log(LilaCopy.localized("检测到设备已重启，开始自动恢复",
                                   "Reboot detected; starting auto restore"))
        }
    }

    // MARK: - Run control

    @discardableResult
    func start(autoTriggered: Bool = false) -> Bool {
        if let session {
            if session.phase.isUnfinished {
                return continueSession()
            }
            if session.phase == .partiallyFailed || session.phase == .failed {
                // Same boot: retry only failures. A new boot
                // needs the whole sequence again.
                return session.bootTime == bootTime
                    ? retryFailed() : startNew(autoTriggered: autoTriggered)
            }
        }
        return startNew(autoTriggered: autoTriggered)
    }

    /// Explicit fresh run; the only path that repeats
    /// already-succeeded steps.
    @discardableResult
    func restartAll() -> Bool {
        startNew(autoTriggered: false)
    }

    private func startNew(autoTriggered: Bool) -> Bool {
        let queue = items.filter(\.enabled)
        guard !queue.isEmpty else {
            status = LilaCopy.localized("没有已启用的恢复项目", "No enabled restore items")
            log(status, success: false)
            return false
        }
        runGeneration += 1
        session = AutoRestoreSession(
            bootTime: bootTime, autoTriggered: autoTriggered,
            items: queue,
            states: Array(repeating: .pending, count: queue.count),
            messages: Array(repeating: nil, count: queue.count))
        updateStatus()
        runNext()
        return true
    }

    func stop() {
        guard let session, session.phase.isUnfinished else { return }
        runGeneration += 1
        task?.cancel()
        removeReturnNotification()
        mutateSession { current in
            if current.states.indices.contains(current.currentIndex),
               current.states[current.currentIndex] == .waiting {
                current.states[current.currentIndex] = .pending
            }
            current.phase = .stopped
        }
        log(LilaCopy.localized("自动恢复已停止，进度已保留，可继续",
                               "Auto restore stopped; progress kept and can continue"))
    }

    /// Continue a stopped/paused/interrupted/awaiting
    /// session from the first unfinished step. An opening
    /// step with an unknown result is not repeated here;
    /// retryCurrent or skipCurrent decides it.
    @discardableResult
    func continueSession() -> Bool {
        guard let session, session.phase.isUnfinished else { return false }
        if session.states.indices.contains(session.currentIndex),
           session.states[session.currentIndex] == .opening {
            status = LilaCopy.localized(
                "当前步打开结果未确认：请选择重试当前或跳过当前。",
                "The current step's open result is unconfirmed: retry or skip it.")
            return false
        }
        resume()
        return true
    }

    private func resume() {
        removeReturnNotification()
        mutateSession { $0.phase = .running }
        runNext()
    }

    /// Retry the current step (failed or unconfirmed
    /// opening) without repeating succeeded steps.
    @discardableResult
    func retryCurrent() -> Bool {
        guard let session, session.phase.isUnfinished,
              session.states.indices.contains(session.currentIndex) else { return false }
        runGeneration += 1
        task?.cancel()
        mutateSession { current in
            current.states[current.currentIndex] = .pending
            current.messages[current.currentIndex] = nil
            current.phase = .running
        }
        runNext()
        return true
    }

    /// Skip the current step and continue with the next.
    @discardableResult
    func skipCurrent() -> Bool {
        guard let session, session.phase.isUnfinished,
              session.states.indices.contains(session.currentIndex) else { return false }
        let item = session.items[session.currentIndex]
        let title = item.title.isEmpty ? item.kind.title : item.title
        runGeneration += 1
        task?.cancel()
        removeReturnNotification()
        mutateSession { current in
            current.states[current.currentIndex] = .skipped
            current.messages[current.currentIndex] =
                LilaCopy.localized("用户跳过", "Skipped by user")
            current.phase = .running
        }
        log(LilaCopy.localized("\(title)：已跳过", "\(title): skipped"))
        runNext()
        return true
    }

    /// Retry only the failed steps of a finished run;
    /// succeeded and skipped steps are not repeated.
    @discardableResult
    func retryFailed() -> Bool {
        guard let session, session.failedCount > 0 else { return false }
        runGeneration += 1
        task?.cancel()
        mutateSession { current in
            for index in current.states.indices where current.states[index] == .failed {
                current.states[index] = .pending
                current.messages[index] = nil
            }
            current.phase = .running
        }
        log(LilaCopy.localized("重试失败的恢复步骤（已完成步骤不重复）",
                               "Retrying failed restore steps (done steps are not repeated)"))
        runNext()
        return true
    }

    // MARK: - Sequence

    private func runNext() {
        guard var current = session, current.phase == .running else { return }
        guard let index = current.states.firstIndex(where: {
            $0 == .pending || $0 == .waiting
        }) else {
            finish()
            return
        }
        current.currentIndex = index
        current.states[index] = .waiting
        current.updatedAt = Date()
        session = current
        updateStatus()
        let item = current.items[index]
        let title = item.title.isEmpty ? item.kind.title : item.title
        let generation = runGeneration
        task = Task { [weak self] in
            guard let self else { return }
            let delay = max(0, item.delaySeconds)
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, generation == self.runGeneration,
                  self.session?.phase == .running,
                  self.session?.currentIndex == index else { return }
            if item.kind == .wait {
                self.completeStep(index, state: .succeeded,
                                  message: LilaCopy.localized(
                                      "等待 \(delay) 秒完成", "Waited \(delay)s"))
                self.runNext()
                return
            }
            guard let url = item.targetURL else {
                self.completeStep(index, state: .failed,
                                  message: LilaCopy.localized(
                                      "\(title)：地址无效", "\(title): invalid URL"))
                self.runNext()
                return
            }
            guard UIApplication.shared.applicationState == .active else {
                // Backgrounded during the delay: do not try
                // to open from the background and record a
                // spurious failure. Resume on return.
                self.mutateSession { current in
                    current.states[index] = .pending
                    current.phase = .interrupted
                }
                return
            }
            // Persist "opening" before the call so an
            // interruption here is recognised as unknown
            // instead of looking never-attempted.
            self.mutateSession { $0.states[index] = .opening }
            let opened = await UIApplication.shared.open(url)
            guard generation == self.runGeneration,
                  self.session?.currentIndex == index else { return }
            if opened {
                self.completeStep(index, state: .succeeded,
                                  message: LilaCopy.localized(
                                      "\(title)：已打开", "\(title): opened"))
                if self.session?.remainingCount ?? 0 > 0 {
                    // Next step needs the user back in
                    // LilaShift; iOS gives no way to run it
                    // from the other app.
                    self.mutateSession { current in
                        current.phase = .awaitingReturn
                        if let next = current.states.firstIndex(where: {
                            $0 == .pending || $0 == .waiting
                        }) { current.currentIndex = next }
                    }
                    self.wasBackgrounded = false
                    self.notifyReturn()
                } else {
                    self.finish()
                }
            } else {
                self.completeStep(index, state: .failed,
                                  message: LilaCopy.localized(
                                      "\(title)：打开失败，应用可能未安装或地址不受支持",
                                      "\(title): failed to open; app may not be installed"))
                self.runNext()
            }
        }
    }

    private func completeStep(_ index: Int, state: AutoRestoreStepState,
                              message: String) {
        mutateSession { current in
            guard current.states.indices.contains(index) else { return }
            current.states[index] = state
            current.messages[index] = message
        }
        log(message, success: state == .succeeded)
    }

    private func finish() {
        guard let session else { return }
        removeReturnNotification()
        let phase: AutoRestorePhase
        if session.failedCount == 0 {
            phase = .completed
        } else if session.succeededCount + session.skippedCount > 0 {
            phase = .partiallyFailed
        } else {
            phase = .failed
        }
        mutateSession { $0.phase = phase }
        if phase == .completed {
            // Only a finished sequence completes the boot
            // cycle; partial failure stays retryable.
            UserDefaults.standard.set(session.bootTime,
                                      forKey: Self.prefix + "completedBootTime")
        }
        updateStatus()
        log(status, success: phase == .completed)
    }

    private func removeReturnNotification() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [Self.returnNotificationID])
    }

    private func notifyReturn() {
        Task { [weak self] in
            let settings = await UNUserNotificationCenter.current()
                .notificationSettings()
            guard let self, self.session?.phase == .awaitingReturn else { return }
            guard settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional else {
                self.log(LilaCopy.localized(
                    "通知未授权，无法发送返回提醒；手动返回紫序即可继续下一步。",
                    "Notifications are not authorised, so no return reminder can be sent; return to LilaShift manually to continue."),
                    success: false)
                return
            }
            let content = UNMutableNotificationContent()
            content.title = LilaCopy.localized("自动恢复未完成", "Auto restore unfinished")
            content.body = LilaCopy.localized("点此返回紫序，继续下一步恢复。",
                                              "Tap to return to LilaShift and continue.")
            content.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: Self.returnNotificationID, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)))
        }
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

    private var currentState: AutoRestoreStepState? {
        guard let session = engine.session,
              session.states.indices.contains(session.currentIndex) else { return nil }
        return session.states[session.currentIndex]
    }

    var body: some View {
        List {
            Section {
                Toggle(LilaCopy.localized("重启后自动恢复", "Auto restore after reboot"),
                       isOn: $engine.autoEnabled)
                    .onChange(of: engine.autoEnabled) { _, enabled in
                        if enabled { engine.checkAfterBoot() }
                    }
                Text(engine.status)
                    .font(.subheadline)
                    .foregroundStyle(engine.session?.phase == .partiallyFailed
                                     || engine.session?.phase == .failed
                                     ? LilaColors.error : LilaColors.muted)
                    .accessibilityIdentifier("autorestore-status")
                controls
                Button(LilaCopy.localized("检测 VPN 状态", "Check VPN")) {
                    Task { await engine.checkVPN() }
                }
                if let vpn = engine.vpnStatus {
                    Text(vpn).font(.subheadline).foregroundStyle(LilaColors.muted)
                }
            } footer: {
                Text(LilaCopy.localized(
                    "触发方式：重启后打开紫序（首页、其他页或点小组件/通知返回）才会执行，同一次开机自动执行一次，完成才算数，中途退出下次打开可继续。iOS 不允许解锁后静默自启，后台运行也由系统限制；跳到其他应用后须返回紫序才能继续下一步。紫序自身 VPN 可开按需连接、小火箭可在其设置开「始终开启」，这两条由系统自动连接，不依赖本序列。",
                    "Runs when LilaShift is opened after a reboot (Home, any other tab, or via widget/notification), once per boot, and only a finished sequence counts; leaving midway resumes on the next open. iOS does not allow silent auto-launch after unlock and limits background execution; after jumping to another app you must return to LilaShift for the next step. LilaShift VPN on-demand and Shadowrocket Always On connect at system level without this sequence."))
            }
            if let session = engine.session {
                Section(LilaCopy.localized("本次恢复进度", "This Restore Run")) {
                    ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: stepSymbol(session.states[index]))
                                .foregroundStyle(stepColor(session.states[index]))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(index + 1). \(item.title.isEmpty ? item.kind.title : item.title)")
                                    .font(.subheadline)
                                Text(session.states[index].title
                                     + (session.messages[index].map { " · \($0)" } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(session.states[index] == .failed
                                                     ? LilaColors.error : LilaColors.muted)
                            }
                        }
                    }
                    if session.phase.isUnfinished {
                        Text(LilaCopy.localized(
                            "下方序列的修改只影响下一次恢复，本次进度按开始时的快照执行。",
                            "Edits below apply to the next run; this run follows the snapshot it started with."))
                            .font(.caption).foregroundStyle(LilaColors.muted)
                    }
                }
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
        .task { engine.appBecameActive() }
    }

    @ViewBuilder private var controls: some View {
        if let session = engine.session, session.phase.isUnfinished {
            HStack {
                if session.phase == .awaitingReturn {
                    // Already back in LilaShift: continue
                    // without waiting for another foreground
                    // transition.
                    Button(LilaCopy.localized("继续", "Continue")) {
                        engine.continueSession()
                    }
                    Spacer()
                    Button(LilaCopy.localized("停止", "Stop")) { engine.stop() }
                } else if session.phase == .running {
                    Button(LilaCopy.localized("停止", "Stop")) { engine.stop() }
                } else {
                    Button(LilaCopy.localized("继续", "Continue")) {
                        engine.continueSession()
                    }
                    .disabled(currentState == .opening)
                }
                Spacer()
                if currentState == .opening || currentState == .failed {
                    Button(LilaCopy.localized("重试当前", "Retry Step")) {
                        engine.retryCurrent()
                    }
                    Spacer()
                }
                Button(LilaCopy.localized("跳过当前并继续", "Skip Step")) {
                    engine.skipCurrent()
                }
            }
        } else if let session = engine.session,
                  session.phase == .partiallyFailed || session.phase == .failed {
            HStack {
                Button(LilaCopy.localized("重试失败步骤", "Retry Failed Steps")) {
                    engine.retryFailed()
                }
                Spacer()
                Button(LilaCopy.localized("重新开始全部", "Restart All")) {
                    engine.restartAll()
                }
            }
        } else {
            Button(LilaCopy.localized("立即执行", "Run Now")) { engine.start() }
        }
    }

    private func stepSymbol(_ state: AutoRestoreStepState) -> String {
        switch state {
        case .pending: return "circle"
        case .waiting, .opening: return "hourglass"
        case .succeeded: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        case .skipped: return "forward.circle"
        }
    }

    private func stepColor(_ state: AutoRestoreStepState) -> Color {
        switch state {
        case .succeeded: return LilaColors.success
        case .failed: return LilaColors.error
        case .waiting, .opening: return LilaColors.selectedInk
        case .pending, .skipped: return LilaColors.muted
        }
    }
}
