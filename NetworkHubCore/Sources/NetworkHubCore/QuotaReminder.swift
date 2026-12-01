// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct HubQuotaReminder: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case expiring
        case lowData
    }

    public let id: String
    public let kind: Kind
    public let date: Date

    public static func plan(for subscriptions: [HubSubscription], at now: Date) -> [Self] {
        var reminders: [Self] = []
        for subscription in subscriptions where subscription.enabled && subscription.source != nil {
            let quota = subscription.quota
            let identity = subscription.id.uuidString.lowercased()
            let expiration = quota.expiration.flatMap { date in
                (1...253_402_300_799).contains(date.timeIntervalSince1970) ? date : nil
            }
            if let expiration, expiration <= now { continue }
            if let expiration {
                let date = max(expiration.addingTimeInterval(-86_400), now.addingTimeInterval(1))
                let identifier = identity + ".expiring." + String(Int64(expiration.timeIntervalSince1970))
                reminders.append(Self(id: identifier, kind: .expiring, date: date))
            }
            if let remaining = quota.remaining, let total = quota.total, remaining <= total / 10 {
                reminders.append(Self(id: identity + ".low-data", kind: .lowData, date: now.addingTimeInterval(1)))
            }
        }
        return Array(reminders.sorted { first, second in
            if first.date == second.date { return first.id < second.id }
            return first.date < second.date
        }.prefix(32))
    }
}
