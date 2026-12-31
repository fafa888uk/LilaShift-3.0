// SPDX-License-Identifier: GPL-3.0-only
// 健康中心 pure core (phase2-health-watch): metric catalog, per-item
// authorization labelling, recovery-trend scoring, trend direction,
// Watch source attribution, Watch/complication scheme assessment and
// the local export document. No HealthKit import here — the service
// layer (HealthCenterView.swift) feeds real readings in, so every
// rule below is unit-tested without a device.
//
// Clean-room note: the feature *ideas* (HRV/sleep recovery trend,
// watch data surfaced on the phone) were assessed against public
// projects — Pulso and healthkit-relay (both MIT, reference only)
// and StressWatch (licence unclear, no code read or copied). All
// code here is an original implementation against Apple's public
// HealthKit API. Health data stays on this device; nothing is
// uploaded, and the recovery score is a wellness trend indicator,
// never a medical diagnosis.
import Foundation

// MARK: - Catalog

enum HealthMetricGroup: String, CaseIterable, Sendable {
    case activity, heart, sleep, body, workout

    var title: String {
        switch self {
        case .activity: return LilaCopy.localized("活动", "Activity")
        case .heart: return LilaCopy.localized("心脏与呼吸", "Heart & Breathing")
        case .sleep: return LilaCopy.localized("睡眠", "Sleep")
        case .body: return LilaCopy.localized("身体指标", "Body Metrics")
        case .workout: return LilaCopy.localized("锻炼", "Workouts")
        }
    }
}

enum HealthMetricKind: String, CaseIterable, Sendable {
    case steps, distance, activeEnergy, exerciseMinutes, standMinutes
    case heartRate, restingHeartRate, hrv, oxygenSaturation, respiratoryRate
    case sleep, weight, bloodPressure, bloodGlucose, workout

    var group: HealthMetricGroup {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseMinutes, .standMinutes:
            return .activity
        case .heartRate, .restingHeartRate, .hrv, .oxygenSaturation, .respiratoryRate:
            return .heart
        case .sleep: return .sleep
        case .weight, .bloodPressure, .bloodGlucose: return .body
        case .workout: return .workout
        }
    }

    var title: String {
        switch self {
        case .steps: return LilaCopy.localized("步数", "Steps")
        case .distance: return LilaCopy.localized("步行跑步距离", "Walking + Running Distance")
        case .activeEnergy: return LilaCopy.localized("活动能量", "Active Energy")
        case .exerciseMinutes: return LilaCopy.localized("锻炼分钟", "Exercise Minutes")
        case .standMinutes: return LilaCopy.localized("站立分钟", "Stand Minutes")
        case .heartRate: return LilaCopy.localized("心率", "Heart Rate")
        case .restingHeartRate: return LilaCopy.localized("静息心率", "Resting Heart Rate")
        case .hrv: return LilaCopy.localized("心率变异性 HRV", "Heart Rate Variability")
        case .oxygenSaturation: return LilaCopy.localized("血氧", "Blood Oxygen")
        case .respiratoryRate: return LilaCopy.localized("呼吸频率", "Respiratory Rate")
        case .sleep: return LilaCopy.localized("睡眠分期", "Sleep Stages")
        case .weight: return LilaCopy.localized("体重", "Weight")
        case .bloodPressure: return LilaCopy.localized("血压", "Blood Pressure")
        case .bloodGlucose: return LilaCopy.localized("血糖", "Blood Glucose")
        case .workout: return LilaCopy.localized("锻炼记录", "Workouts")
        }
    }

    var symbol: String {
        switch self {
        case .steps: return "figure.walk"
        case .distance: return "map"
        case .activeEnergy: return "flame.fill"
        case .exerciseMinutes: return "figure.run"
        case .standMinutes: return "figure.stand"
        case .heartRate: return "heart.fill"
        case .restingHeartRate: return "heart"
        case .hrv: return "waveform.path.ecg"
        case .oxygenSaturation: return "drop.fill"
        case .respiratoryRate: return "lungs.fill"
        case .sleep: return "bed.double.fill"
        case .weight: return "scalemass.fill"
        case .bloodPressure: return "heart.text.square.fill"
        case .bloodGlucose: return "testtube.2"
        case .workout: return "figure.strengthtraining.traditional"
        }
    }

    /// Display unit for the value the service layer stores.
    var unit: String {
        switch self {
        case .steps: return LilaCopy.localized("步", "steps")
        case .distance: return "km"
        case .activeEnergy: return "kcal"
        case .exerciseMinutes, .standMinutes: return LilaCopy.localized("分钟", "min")
        case .heartRate, .restingHeartRate: return "bpm"
        case .hrv: return "ms"
        case .oxygenSaturation: return "%"
        case .respiratoryRate: return LilaCopy.localized("次/分钟", "/min")
        case .sleep: return LilaCopy.localized("小时", "h")
        case .weight: return "kg"
        case .bloodPressure: return "mmHg"
        case .bloodGlucose: return "mg/dL"
        case .workout: return LilaCopy.localized("次", "sessions")
        }
    }
}

// MARK: - Per-item status (自动检测逐项打标)

/// What the authorization request would do, mirroring
/// `HKAuthorizationRequestStatus` without importing HealthKit.
enum HealthRequestStatus: String, Sendable {
    case shouldRequest, unnecessary, unknown
}

enum HealthItemStatus: String, Equatable, Sendable {
    /// A real reading came back.
    case hasData
    /// Authorization sheet still needs to be shown.
    case needsAuthorization
    /// Authorized (or already asked) but no sample: HealthKit
    /// deliberately does not distinguish "read denied" from
    /// "no data", so the label says exactly that.
    case noDataOrDenied
    /// The signing certificate/profile carries no HealthKit
    /// entitlement; requests would fail before any prompt.
    case noEntitlement
    /// The entitlement could not be confirmed either way. Treated
    /// exactly like missing: no HealthKit call is made, because
    /// calling HealthKit without the entitlement raises an ObjC
    /// NSException that Swift cannot catch (58000049 crash).
    case entitlementUnknown
    /// HealthKit is not available on this device.
    case unavailable
    case unchecked

    var label: String {
        switch self {
        case .hasData: return LilaCopy.localized("已读取", "Read")
        case .needsAuthorization: return LilaCopy.localized("待授权", "Needs authorization")
        case .noDataOrDenied:
            return LilaCopy.localized("无数据（未授权或确实无数据，系统不区分）",
                                      "No data (denied or empty; iOS does not distinguish)")
        case .noEntitlement:
            return LilaCopy.localized("证书无健康权限", "No HealthKit entitlement")
        case .entitlementUnknown:
            return LilaCopy.localized("证书健康权限无法确认",
                                      "HealthKit entitlement unconfirmed")
        case .unavailable:
            return LilaCopy.localized("此设备不支持 HealthKit", "HealthKit unavailable")
        case .unchecked: return LilaCopy.localized("未检测", "Not checked")
        }
    }
}

enum HealthStatusEvaluator {
    /// Precedence: device support, then entitlement, then the
    /// authorization request state, then data presence. An
    /// unreadable entitlement (`nil`) blocks exactly like a
    /// missing one and never reads as available: probing
    /// HealthKit to "test" it is what crashed 58000049, since a
    /// missing entitlement raises an uncatchable NSException.
    static func status(healthDataAvailable: Bool,
                       entitlement: Bool?,
                       requestStatus: HealthRequestStatus?,
                       hasData: Bool?) -> HealthItemStatus {
        guard healthDataAvailable else { return .unavailable }
        if entitlement == false { return .noEntitlement }
        if entitlement == nil { return .entitlementUnknown }
        if requestStatus == .shouldRequest { return .needsAuthorization }
        guard let hasData else { return .unchecked }
        return hasData ? .hasData : .noDataOrDenied
    }
}

/// The single gate every HealthKit call must pass. Pure so the
/// "no entitlement ⇒ no store call" rule is unit-tested without
/// a device; the service layer holds no HKHealthStore at all
/// until `canUseStore` is true.
enum HealthAccessGate {
    /// Only a confirmed entitlement on a HealthKit-capable device
    /// may touch HKHealthStore. `nil` (unconfirmed) blocks.
    static func canUseStore(healthDataAvailable: Bool,
                            entitlement: Bool?) -> Bool {
        healthDataAvailable && entitlement == true
    }

    /// Page-open auto-load: only when the store may be used and
    /// the authorization flow already finished. Opening the page
    /// never triggers authorization or a query otherwise.
    static func shouldAutoLoad(healthDataAvailable: Bool,
                               entitlement: Bool?,
                               requestStatus: HealthRequestStatus?) -> Bool {
        canUseStore(healthDataAvailable: healthDataAvailable,
                    entitlement: entitlement)
            && requestStatus == .unnecessary
    }

    /// Background delivery additionally needs its own confirmed
    /// entitlement; unconfirmed blocks like missing.
    static func canUseBackgroundDelivery(healthDataAvailable: Bool,
                                         entitlement: Bool?,
                                         backgroundDelivery: Bool?) -> Bool {
        canUseStore(healthDataAvailable: healthDataAvailable,
                    entitlement: entitlement)
            && backgroundDelivery == true
    }

    /// Page text for an NSException caught at the ObjC boundary:
    /// the real exception name/reason, never a fake success.
    static func exceptionText(name: String, reason: String?) -> String {
        let detail = [name, reason].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: ": ")
        return String(format: LilaCopy.localized(
            "健康数据调用被系统拒绝：%@（多为证书无 HealthKit 权限，请换带健康权限的证书重签）",
            "HealthKit call rejected by the system: %@ (usually no HealthKit entitlement; re-sign with one that has it)"),
            detail)
    }

    /// Page text when the gate blocks before any call is made.
    static func blockedText(entitlement: Bool?) -> String {
        entitlement == false
            ? LilaCopy.localized(
                "当前证书无 HealthKit 权限，健康功能不可用；请用带健康权限的证书重新签名（Full/Free 包均已声明该权限，能否生效取决于证书）。",
                "This certificate has no HealthKit entitlement; re-sign with one that does.")
            : LilaCopy.localized(
                "无法确认当前证书的 HealthKit 权限，为避免闪退未调用健康数据；请用带健康权限的证书重新签名后再试。",
                "Could not confirm the HealthKit entitlement, so health data was not accessed; re-sign with a certificate that has it.")
    }
}

// MARK: - Snapshot (Codable: local backup + future widget sharing)

struct HealthMetricValue: Codable, Equatable, Sendable {
    var kind: String
    var value: Double?
    /// Secondary value, currently only diastolic for blood pressure
    /// (`value` holds systolic).
    var secondaryValue: Double?
    var date: Date?
    var sourceName: String?
    var isWatchSource: Bool

    init(kind: HealthMetricKind, value: Double?, secondaryValue: Double? = nil,
         date: Date? = nil, sourceName: String? = nil, isWatchSource: Bool = false) {
        self.kind = kind.rawValue
        self.value = value
        self.secondaryValue = secondaryValue
        self.date = date
        self.sourceName = sourceName
        self.isWatchSource = isWatchSource
    }

    var metricKind: HealthMetricKind? { HealthMetricKind(rawValue: kind) }

    var displayText: String {
        guard let value, let metricKind else {
            return LilaCopy.localized("无数据", "No data")
        }
        if metricKind == .bloodPressure, let secondaryValue {
            return "\(Int(value.rounded()))/\(Int(secondaryValue.rounded())) \(metricKind.unit)"
        }
        let digits: Int
        switch metricKind {
        case .steps, .heartRate, .restingHeartRate, .hrv, .exerciseMinutes,
             .standMinutes, .activeEnergy, .bloodGlucose, .workout:
            digits = 0
        case .distance, .sleep, .weight, .respiratoryRate:
            digits = 1
        case .oxygenSaturation:
            digits = 0
        case .bloodPressure:
            digits = 0
        }
        return String(format: "%.\(digits)f %@", value, metricKind.unit)
    }
}

struct HealthSleepStages: Codable, Equatable, Sendable {
    var inBedMinutes: Double = 0
    var coreMinutes: Double = 0
    var deepMinutes: Double = 0
    var remMinutes: Double = 0
    var awakeMinutes: Double = 0
    var unspecifiedMinutes: Double = 0

    var asleepMinutes: Double {
        coreMinutes + deepMinutes + remMinutes + unspecifiedMinutes
    }
    var asleepHours: Double { asleepMinutes / 60 }
    var hasData: Bool { inBedMinutes > 0 || asleepMinutes > 0 }
}

struct HealthWorkoutSummary: Codable, Equatable, Sendable {
    var activityName: String
    var start: Date
    var durationMinutes: Double
    var energyKcal: Double?
    var distanceKm: Double?
    var isWatchSource: Bool
}

struct HealthSnapshot: Codable, Equatable, Sendable {
    var generatedAt: Date
    var metrics: [HealthMetricValue]
    var sleep: HealthSleepStages
    var workouts: [HealthWorkoutSummary]
    /// Daily series (oldest first, up to 7) feeding the trend and
    /// recovery baseline. Empty means not read yet.
    var dailySteps: [Double]
    var dailyHRV: [Double]
    var dailyRestingHeartRate: [Double]

    func value(for kind: HealthMetricKind) -> HealthMetricValue? {
        metrics.first { $0.kind == kind.rawValue }
    }
}

// MARK: - Recovery trend score （恢复趋势评分，非医疗诊断）

struct HealthRecoveryScore: Equatable, Sendable {
    var score: Int
    var level: String
    var reasons: [String]
}

enum HealthRecoveryScorer {
    /// Weighted over whichever components have real inputs; the
    /// weights renormalize, so a missing HRV baseline never drags
    /// the score toward zero. Returns nil with no inputs at all —
    /// an invented score would be worse than none.
    static func score(sleepHours: Double?,
                      hrvRatioToBaseline: Double?,
                      restingHeartRateDelta: Double?) -> HealthRecoveryScore? {
        var weighted = 0.0
        var totalWeight = 0.0
        var reasons: [String] = []

        if let sleepHours, sleepHours > 0 {
            // 7–9 h full marks; linear falloff outside.
            let part: Double
            if sleepHours >= 7 && sleepHours <= 9.5 { part = 1 }
            else if sleepHours < 7 { part = max(0, sleepHours / 7) }
            else { part = max(0.6, 1 - (sleepHours - 9.5) * 0.1) }
            weighted += part * 40; totalWeight += 40
            reasons.append(String(format: LilaCopy.localized(
                "睡眠 %.1f 小时", "Sleep %.1f h"), sleepHours))
        }
        if let hrvRatioToBaseline, hrvRatioToBaseline > 0 {
            // At/above baseline full marks; 30% below baseline zero.
            let part = min(1, max(0, (hrvRatioToBaseline - 0.7) / 0.3))
            weighted += part * 30; totalWeight += 30
            reasons.append(String(format: LilaCopy.localized(
                "HRV 为近 7 日基线的 %.0f%%", "HRV %.0f%% of 7-day baseline"),
                hrvRatioToBaseline * 100))
        }
        if let restingHeartRateDelta {
            // At/below baseline full marks; +10 bpm zero.
            let part = min(1, max(0, 1 - restingHeartRateDelta / 10))
            weighted += part * 30; totalWeight += 30
            reasons.append(String(format: LilaCopy.localized(
                "静息心率较基线 %+.0f bpm", "Resting HR %+.0f bpm vs baseline"),
                restingHeartRateDelta))
        }
        guard totalWeight > 0 else { return nil }
        let score = Int((weighted / totalWeight * 100).rounded())
        let level: String
        switch score {
        case 80...: level = LilaCopy.localized("恢复良好", "Well recovered")
        case 60..<80: level = LilaCopy.localized("恢复一般", "Moderately recovered")
        case 40..<60: level = LilaCopy.localized("恢复不足", "Under-recovered")
        default: level = LilaCopy.localized("明显疲劳趋势", "Clear fatigue trend")
        }
        return HealthRecoveryScore(score: score, level: level, reasons: reasons)
    }

    /// Baseline helpers over a daily series whose last element is
    /// the most recent day. Needs at least 3 prior days, otherwise
    /// nil — a two-day "baseline" is noise dressed as a trend.
    static func ratioToBaseline(_ series: [Double]) -> Double? {
        guard series.count >= 4, let latest = series.last, latest > 0 else { return nil }
        let prior = series.dropLast().filter { $0 > 0 }
        guard prior.count >= 3 else { return nil }
        let baseline = prior.reduce(0, +) / Double(prior.count)
        guard baseline > 0 else { return nil }
        return latest / baseline
    }

    static func deltaToBaseline(_ series: [Double]) -> Double? {
        guard series.count >= 4, let latest = series.last, latest > 0 else { return nil }
        let prior = series.dropLast().filter { $0 > 0 }
        guard prior.count >= 3 else { return nil }
        return latest - prior.reduce(0, +) / Double(prior.count)
    }
}

// MARK: - Trend direction

enum HealthTrend: String, Equatable, Sendable {
    case up, down, flat, insufficient

    var label: String {
        switch self {
        case .up: return LilaCopy.localized("上升", "Up")
        case .down: return LilaCopy.localized("下降", "Down")
        case .flat: return LilaCopy.localized("平稳", "Flat")
        case .insufficient: return LilaCopy.localized("数据不足", "Not enough data")
        }
    }

    /// Latest day vs the mean of the prior days; ±3% is flat.
    static func direction(_ series: [Double]) -> HealthTrend {
        guard series.count >= 3, let latest = series.last else { return .insufficient }
        let prior = series.dropLast().filter { $0 > 0 }
        guard prior.count >= 2 else { return .insufficient }
        let mean = prior.reduce(0, +) / Double(prior.count)
        guard mean > 0 else { return .insufficient }
        let change = (latest - mean) / mean
        if change > 0.03 { return .up }
        if change < -0.03 { return .down }
        return .flat
    }
}

// MARK: - Watch source attribution

enum HealthSourceAttribution {
    /// A sample counts as Watch-origin when its source or device
    /// names the watch. HealthKit has no single "is watch" flag;
    /// this is the documented source/device evidence, and anything
    /// ambiguous stays non-Watch rather than being claimed.
    static func isWatchSource(sourceName: String?, deviceModel: String?,
                              bundleIdentifier: String?) -> Bool {
        if let deviceModel, deviceModel.lowercased().hasPrefix("watch") { return true }
        if let sourceName, sourceName.lowercased().contains("watch") { return true }
        if let bundleIdentifier,
           bundleIdentifier.lowercased().contains("watch") { return true }
        return false
    }
}

// MARK: - Watch / complication scheme assessment

struct HealthWatchScheme: Identifiable, Equatable, Sendable {
    enum Feasibility: String, Sendable {
        /// Works in the current Free/Full package structure.
        case available
        /// Needs a target/extension the sideload signing chain
        /// cannot provision; stated, not faked.
        case signingLimited
    }

    var id: String
    var title: String
    var feasibility: Feasibility
    var detail: String
}

enum HealthWatchSchemes {
    static var all: [HealthWatchScheme] {
        [
            HealthWatchScheme(
                id: "watch.healthkitData",
                title: LilaCopy.localized("手表数据经 HealthKit 展示", "Watch data via HealthKit"),
                feasibility: .available,
                detail: LilaCopy.localized(
                    "Apple Watch 写入健康 App 的心率、HRV、血氧、睡眠、锻炼在本页直接读取并标注来源，无需手表端应用。",
                    "Heart rate, HRV, oxygen, sleep and workouts the watch writes to Health are read here with source labels; no watch app needed.")),
            HealthWatchScheme(
                id: "watch.pairing",
                title: LilaCopy.localized("配对状态检测", "Pairing detection"),
                feasibility: .available,
                detail: LilaCopy.localized(
                    "经 WatchConnectivity 检测是否已配对 Apple Watch；未配对时手表来源数据自然为空。",
                    "WatchConnectivity reports pairing; without a paired watch, watch-sourced data is simply empty.")),
            HealthWatchScheme(
                id: "watch.app",
                title: LilaCopy.localized("手表端应用", "Watch app"),
                feasibility: .signingLimited,
                detail: LilaCopy.localized(
                    "Watch App 需要独立的 watchOS target 与 .watchkitapp 包名描述文件，侧载签名链（免费签/随机包名证书）无法为其签发，Free/Full 包结构也不含手表端；当前不做，不假装可用。",
                    "A watch app needs its own watchOS target and .watchkitapp provisioning, which the sideload signing chain cannot issue; not shipped, not faked.")),
            HealthWatchScheme(
                id: "watch.complication",
                title: LilaCopy.localized("表盘复杂功能", "Watch-face complication"),
                feasibility: .signingLimited,
                detail: LilaCopy.localized(
                    "复杂功能是手表端 WidgetKit 扩展，依赖手表端应用，签名限制同上。替代方案：手表自带健康/体能训练复杂功能 + 本页查看趋势。",
                    "Complications are a watch-side WidgetKit extension and depend on the watch app; same signing limit. Use the built-in Health/Workout complications plus this page.")),
            HealthWatchScheme(
                id: "ios.widget",
                title: LilaCopy.localized("iPhone 桌面小组件", "iPhone Home Screen widget"),
                feasibility: .signingLimited,
                detail: LilaCopy.localized(
                    "小组件需要新增 WidgetKit appex，会改变 Free（仅分享扩展）/Full（分享+隧道）既定包结构并要求每个签名证书为扩展签发描述文件；本阶段只备好可共享的健康快照数据结构，待包结构决策后再落地。",
                    "A widget needs a new WidgetKit appex, changing the Free/Full package structure and per-extension provisioning; the shareable snapshot model is ready, the extension waits on that decision.")),
        ]
    }
}

// MARK: - Local export / backup (user-initiated only)

enum HealthExport {
    /// JSON backup document. Only ever produced on an explicit
    /// user tap (export) or when the user has switched the local
    /// auto-backup on; never uploaded anywhere by the app.
    static func jsonData(_ snapshot: HealthSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    static func csvText(_ snapshot: HealthSnapshot) -> String {
        var lines = ["kind,value,secondaryValue,unit,date,source,isWatchSource"]
        let formatter = ISO8601DateFormatter()
        for metric in snapshot.metrics {
            let kind = metric.metricKind
            let fields = [
                metric.kind,
                metric.value.map { String($0) } ?? "",
                metric.secondaryValue.map { String($0) } ?? "",
                kind?.unit ?? "",
                metric.date.map { formatter.string(from: $0) } ?? "",
                (metric.sourceName ?? "").replacingOccurrences(of: ",", with: " "),
                metric.isWatchSource ? "true" : "false",
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Auto-backup gate: default off, user opt-in only.
    static func shouldAutoBackup(enabled: Bool, hasSnapshot: Bool) -> Bool {
        enabled && hasSnapshot
    }
}

enum HealthCopy {
    static var disclaimer: String {
        LilaCopy.localized(
            "健康数据只在本机读取与保存，不上传服务器。恢复评分是基于睡眠、HRV 与静息心率的趋势参考，不是医疗诊断；身体不适请咨询医生。",
            "Health data is read and kept on this device only, not uploaded to any server. The recovery score is a trend reference from sleep, HRV and resting heart rate, not a medical diagnosis.")
    }

    static var backgroundSyncDeclaration: String {
        // Trimmed to the consent essentials in 60000009 (the
        // standing rule removes explanatory small print; what a
        // user must know before opting in stays: the entitlement
        // requirement and that iOS controls delivery timing).
        LilaCopy.localized(
            "需要证书含 background-delivery 权限；投递频率由 iOS 决定，不保证实时。",
            "Needs the background-delivery entitlement; iOS controls delivery timing, so updates are not real-time.")
    }
}

/// UserDefaults keys for the opt-in toggles. Kept in the pure core
/// so the view's `@AppStorage` never reaches into the
/// `@MainActor` service for a constant.
enum HealthDefaultsKeys {
    static let autoBackup = "LilaShift.health.autoBackup.v1"
    static let backgroundSync = "LilaShift.health.backgroundSync.v1"
}
