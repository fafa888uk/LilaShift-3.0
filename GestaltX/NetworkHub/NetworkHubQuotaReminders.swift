// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI
import UserNotifications

@MainActor
enum NetworkHubQuotaReminders {
    static let enabledKey = "LilaShift.NetworkHub.QuotaRemindersEnabled"
    /// Number of reminder deliveries the notification center
    /// rejected in the last sync. Previously a failed add() was
    /// swallowed by `catch { continue }` and the user had no way
    /// to know a reminder was missing; the count is persisted
    /// and shown next to the toggle.
    static let failureCountKey = "LilaShift.NetworkHub.QuotaReminderFailures"
    private static let historyKey = "LilaShift.NetworkHub.QuotaReminderIDs"
    private static let prefix = "com.fafa.lilashift.aurora.network.quota."

    static func enable() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert])) ?? false
    }

    static func available() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    static func disable() async {
        let defaults = UserDefaults.standard
        let history = defaults.stringArray(forKey: historyKey) ?? []
        defaults.removeObject(forKey: historyKey)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let identifiers = Set(history + pending.map(\.identifier)).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: Array(identifiers))
        center.removeDeliveredNotifications(withIdentifiers: Array(identifiers))
    }

    static func sync(_ subscriptions: [HubSubscription]) async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: enabledKey) else { return }
        guard await available() else { return }
        let center = UNUserNotificationCenter.current()
        let plan = HubQuotaReminder.plan(for: subscriptions, at: Date())
        let wanted = Set(plan.map { prefix + $0.id })
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        guard defaults.bool(forKey: enabledKey) else { return }
        let history = Set(defaults.stringArray(forKey: historyKey) ?? []).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { !wanted.contains($0) })
        center.removeDeliveredNotifications(withIdentifiers: Array(history.subtracting(wanted)))
        var existing = history.union(pending).intersection(wanted)
        var deliveryFailures = 0

        for item in plan {
            let identifier = prefix + item.id
            guard defaults.bool(forKey: enabledKey) else { return }
            guard !existing.contains(identifier) else { continue }

            let content = UNMutableNotificationContent()
            content.title = hubText("紫序订阅提醒", "LilaShift subscription reminder")
            switch item.kind {
            case .expiring:
                content.body = hubText("有一个订阅将在 24 小时内到期。", "A subscription expires within 24 hours.")
            case .lowData:
                content.body = hubText("有一个订阅的剩余流量不足。", "A subscription is low on remaining data.")
            }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, item.date.timeIntervalSinceNow), repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                if defaults.bool(forKey: enabledKey) {
                    existing.insert(identifier)
                } else {
                    center.removePendingNotificationRequests(withIdentifiers: [identifier])
                    return
                }
            } catch {
                deliveryFailures += 1
                continue
            }
        }
        defaults.set(deliveryFailures, forKey: failureCountKey)
        defaults.set(existing.sorted(), forKey: historyKey)
    }
}

struct NetworkHubQuotaReminderControl: View {
    let model: NetworkHubModel
    @AppStorage(NetworkHubQuotaReminders.enabledKey) private var enabled = false
    @AppStorage(NetworkHubQuotaReminders.failureCountKey) private var deliveryFailures = 0
    @State private var updating = false
    @State private var denied = false

    var body: some View {
        Section {
            Toggle(hubText("订阅到期与低流量提醒", "Expiry and low-data reminders"), isOn: Binding(
                get: { enabled }, set: { value in Task { await update(to: value) } }
            ))
            .disabled(updating || !model.loaded)
            Text(hubText("根据上次更新时服务商提供的配额安排本地提醒。锁定屏幕上的提醒省略订阅名称。",
                         "Reminders use the latest provider quota. Lock Screen notifications omit subscription names."))
                .font(.footnote).foregroundStyle(.secondary)
            if enabled, deliveryFailures > 0 {
                Text(hubText("有 \(deliveryFailures) 条提醒未能由系统安排，请检查通知设置后重新打开此开关。",
                             "\(deliveryFailures) reminder(s) could not be scheduled by the system. Check notification settings, then toggle this off and on."))
                    .font(.footnote).foregroundStyle(.orange)
            }
            if denied {
                Text(hubText("通知权限不可用。可在系统设置中修改。", "Notifications are unavailable. Review their permission in Settings."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task {
            if enabled { denied = !(await NetworkHubQuotaReminders.available()) }
        }
    }

    private func update(to value: Bool) async {
        guard !updating else { return }
        updating = true
        denied = false
        defer { updating = false }
        if value {
            enabled = await NetworkHubQuotaReminders.enable()
            denied = !enabled
            if enabled { await NetworkHubQuotaReminders.sync(model.library.subscriptions) }
        } else {
            enabled = false
            await NetworkHubQuotaReminders.disable()
        }
    }
}
