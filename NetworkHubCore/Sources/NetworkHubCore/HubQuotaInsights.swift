// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A named quota warning for one subscription, derived only from
/// data the provider actually sent. Thresholds mirror the reminder
/// planner: expiry within seven days, or at least 90% of the total
/// allowance consumed.
public enum HubQuotaAlert: Equatable, Sendable {
    case expired
    case expiringSoon(daysRemaining: Int)
    case dataNearlyExhausted(usedFraction: Double)

    public static let expiryWarningDays = 7
    public static let dataWarningFraction = 0.9
}

extension HubQuota {
    /// True when the provider sent at least one usage field. When
    /// false the UI must say the subscription provides no usage
    /// information instead of rendering invented numbers.
    public var hasAnyData: Bool {
        upload != nil || download != nil || total != nil || expiration != nil
    }

    /// Upload + download, when both halves were reported.
    public var used: UInt64? {
        guard let upload, let download else { return nil }
        return upload > UInt64.max - download ? UInt64.max : upload + download
    }

    /// Share of the total allowance already consumed, 0...1.
    public var usedFraction: Double? {
        guard let used, let total, total > 0 else { return nil }
        return min(1, Double(used) / Double(total))
    }

    public func alerts(at now: Date) -> [HubQuotaAlert] {
        var result: [HubQuotaAlert] = []
        if let expiration {
            if expiration <= now {
                result.append(.expired)
            } else {
                let days = Int(expiration.timeIntervalSince(now) / 86_400)
                if days < HubQuotaAlert.expiryWarningDays {
                    result.append(.expiringSoon(daysRemaining: max(days, 0)))
                }
            }
        }
        if let fraction = usedFraction, fraction >= HubQuotaAlert.dataWarningFraction {
            result.append(.dataNearlyExhausted(usedFraction: fraction))
        }
        return result
    }

    /// Second source for provider usage data: panels that answer a
    /// subscription request with a JSON document carrying the usage
    /// fields at the top level or under a `data` object, instead of
    /// the `Subscription-Userinfo` response header. Returns nil
    /// unless at least a total or an expiry was actually present —
    /// an ordinary node-list JSON (sing-box, Clash) never qualifies,
    /// so callers can try this on any JSON body safely.
    public init?(jsonData: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: jsonData),
              let root = object as? [String: Any] else { return nil }
        let fields = (root["data"] as? [String: Any]) ?? root
        func bytes(_ keys: [String]) -> UInt64? {
            for key in keys {
                if let number = fields[key] as? NSNumber,
                   String(cString: number.objCType) != "c",
                   number.doubleValue >= 0, number.doubleValue.rounded() == number.doubleValue {
                    return UInt64(number.doubleValue)
                }
                if let text = fields[key] as? String, let value = UInt64(text),
                   text.utf8.allSatisfy({ (48...57).contains($0) }) {
                    return value
                }
            }
            return nil
        }
        func expiry(_ keys: [String]) -> Date? {
            for key in keys {
                if let seconds = bytes([key]),
                   (1...253_402_300_799).contains(seconds) {
                    return Date(timeIntervalSince1970: Double(seconds))
                }
                if let text = fields[key] as? String {
                    let formatter = ISO8601DateFormatter()
                    formatter.formatOptions = [.withInternetDateTime]
                    if let date = formatter.date(from: text) { return date }
                    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    if let date = formatter.date(from: text) { return date }
                }
            }
            return nil
        }
        let parsedTotal = bytes(["total", "traffic_total", "transfer_total"])
        let parsedExpiry = expiry(["expire", "expired_at", "expires_at", "expiry"])
        guard parsedTotal != nil || parsedExpiry != nil else { return nil }
        upload = bytes(["upload", "traffic_upload"])
        download = bytes(["download", "traffic_download"])
        total = parsedTotal
        expiration = parsedExpiry
    }
}
