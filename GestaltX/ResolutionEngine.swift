// SPDX-License-Identifier: GPL-3.0-only
//
//  ResolutionEngine.swift
//  自定义分辨率（实验）：系统渲染画布尺寸写入引擎。
//
//  Clean-room implementation. The mechanism is a matter of
//  public record (two integer keys, `canvas_width` /
//  `canvas_height`, in the IOMobileGraphicsFamily preferences
//  plist, read by iOS as the rendering canvas size); every line
//  here is LilaShift's own, written against LilaShift's own
//  hotd0g token channel. No code is taken from ResSet 27, whose
//  original contributions carry no declared licence (see the
//  evaluation report in proactivity/resset27-study-20261222 and
//  Licenses/ThirdPartyNotices.txt).
//
//  Safety design (stricter than the reference tool, on purpose):
//  the write is persistent across reboots, so a bad value does
//  not heal itself. Three guards are therefore mandatory and
//  have no bypass:
//  1. Backup before write — the original plist (or its recorded
//     absence) is stored in the app's backup area first; restore
//     means putting the backup back, never a blind delete.
//  2. Relative range guard — each dimension must stay within
//     50%–150% of the device's native size, on top of the
//     absolute 320–4096 / 480–4096 bounds.
//  3. Post-apply confirmation watchdog — applying arms a
//     persisted pending flag; after the respring, the first
//     launch must confirm "display is fine" within the window
//     or the override is cleared and the native size restored
//     automatically.
//  Every state the UI shows (override present? which values?)
//  comes from reading the plist back, never from memory.

import Foundation

/// A pixel size (rendering canvas, not points).
struct ResolutionSize: Equatable, Sendable {
    let width: Int
    let height: Int

    var aspect: Double { Double(width) / Double(height) }

    var label: String { "\(width) × \(height)" }
}

/// Pure range / aspect judgements. Kept free of I/O so the
/// wiring tests can pin the exact policy.
enum ResolutionGuard {
    static let absoluteWidth = 320...4096
    static let absoluteHeight = 480...4096
    /// Each dimension must remain within this fraction band of
    /// the native dimension.
    static let minimumNativeFraction = 0.5
    static let maximumNativeFraction = 1.5
    /// Aspect deviation beyond this fraction needs a second,
    /// explicit confirmation (and is called out in the UI).
    static let aspectDeviationWarning = 0.02

    enum Verdict: Equatable, Sendable {
        case acceptable
        case belowAbsoluteBounds
        case aboveAbsoluteBounds
        case belowNativeBand
        case aboveNativeBand

        var explanation: String {
            switch self {
            case .acceptable:
                return LilaCopy.localized("在允许范围内。", "Within the allowed range.")
            case .belowAbsoluteBounds:
                return LilaCopy.localized("低于系统画布的绝对下限，已拦截。",
                                          "Below the canvas absolute minimum; blocked.")
            case .aboveAbsoluteBounds:
                return LilaCopy.localized("高于系统画布的绝对上限，已拦截。",
                                          "Above the canvas absolute maximum; blocked.")
            case .belowNativeBand:
                return LilaCopy.localized("小于原生尺寸的 50%，已拦截：过小的值可能让画面无法操作。",
                                          "Under 50% of the native size; blocked — values that small can make the screen unusable.")
            case .aboveNativeBand:
                return LilaCopy.localized("大于原生尺寸的 150%，已拦截。",
                                          "Over 150% of the native size; blocked.")
            }
        }
    }

    static func verdict(for size: ResolutionSize, native: ResolutionSize) -> Verdict {
        if size.width < absoluteWidth.lowerBound || size.height < absoluteHeight.lowerBound {
            return .belowAbsoluteBounds
        }
        if size.width > absoluteWidth.upperBound || size.height > absoluteHeight.upperBound {
            return .aboveAbsoluteBounds
        }
        if Double(size.width) < Double(native.width) * minimumNativeFraction
            || Double(size.height) < Double(native.height) * minimumNativeFraction {
            return .belowNativeBand
        }
        if Double(size.width) > Double(native.width) * maximumNativeFraction
            || Double(size.height) > Double(native.height) * maximumNativeFraction {
            return .aboveNativeBand
        }
        return .acceptable
    }

    /// Relative aspect-ratio difference between a candidate and
    /// the native size (0 = identical proportions).
    static func aspectDeviation(for size: ResolutionSize, native: ResolutionSize) -> Double {
        guard native.aspect > 0 else { return 0 }
        return abs(size.aspect - native.aspect) / native.aspect
    }

    static func needsAspectWarning(for size: ResolutionSize, native: ResolutionSize) -> Bool {
        aspectDeviation(for: size, native: native) > aspectDeviationWarning
    }

    /// The height that keeps the native aspect for a given width
    /// (aspect-lock companion value), rounded to an even number
    /// like real panel sizes.
    static func lockedHeight(forWidth width: Int, native: ResolutionSize) -> Int {
        let raw = Double(width) * Double(native.height) / Double(native.width)
        return max(2, Int(raw.rounded()) & ~1)
    }

    static func lockedWidth(forHeight height: Int, native: ResolutionSize) -> Int {
        let raw = Double(height) * Double(native.width) / Double(native.height)
        return max(2, Int(raw.rounded()) & ~1)
    }
}

/// One preset row: a canvas size and the devices that ship with
/// it natively. Data compiled from public device specifications
/// (panel resolutions are published facts); the organisation —
/// one row per size, devices grouped — is the reference tool's
/// public UI idea, re-implemented here.
struct ResolutionPreset: Equatable, Sendable, Identifiable {
    let size: ResolutionSize
    let devices: String
    /// iPad rows are listed for completeness; LilaShift's
    /// channel is verified on iPhone only, so they are labelled.
    let isIPad: Bool

    var id: String { size.label }

    static let catalog: [ResolutionPreset] = [
        .init(size: .init(width: 750, height: 1334), devices: "iPhone SE (1st–3rd gen), iPhone 6 / 7 / 8", isIPad: false),
        .init(size: .init(width: 828, height: 1792), devices: "iPhone XR, iPhone 11", isIPad: false),
        .init(size: .init(width: 1080, height: 2340), devices: "iPhone 12 mini, iPhone 13 mini", isIPad: false),
        .init(size: .init(width: 1125, height: 2436), devices: "iPhone X, iPhone XS, iPhone 11 Pro", isIPad: false),
        .init(size: .init(width: 1170, height: 2532), devices: "iPhone 12, 12 Pro, 13, 13 Pro, 14, 16e, 17e", isIPad: false),
        .init(size: .init(width: 1179, height: 2556), devices: "iPhone 14 Pro, iPhone 15, iPhone 15 Pro", isIPad: false),
        .init(size: .init(width: 1206, height: 2622), devices: "iPhone 16, iPhone 17, iPhone 17 Pro", isIPad: false),
        .init(size: .init(width: 1242, height: 2688), devices: "iPhone XS Max, iPhone 11 Pro Max", isIPad: false),
        .init(size: .init(width: 1260, height: 2736), devices: "iPhone 16 Pro", isIPad: false),
        .init(size: .init(width: 1284, height: 2778), devices: "iPhone 12 Pro Max, iPhone 13 Pro Max, iPhone 14 Plus", isIPad: false),
        .init(size: .init(width: 1290, height: 2796), devices: "iPhone 14 Pro Max, iPhone 15 Plus, iPhone 15 Pro Max, iPhone 16 Plus", isIPad: false),
        .init(size: .init(width: 1320, height: 2868), devices: "iPhone 16 Pro Max, iPhone 17 Pro Max", isIPad: false),
        .init(size: .init(width: 1488, height: 2266), devices: "iPad mini (6th gen, A17 Pro)", isIPad: true),
        .init(size: .init(width: 1668, height: 2388), devices: "iPad Pro 11-inch, iPad Air (4th gen and later)", isIPad: true),
        .init(size: .init(width: 2048, height: 2732), devices: "iPad Pro 12.9-inch", isIPad: true),
    ]
}

/// Persisted watchdog state for the post-apply confirmation.
/// The evaluation is a pure function so the policy is testable.
struct ResolutionWatchdogState: Equatable, Sendable {
    var pending = false
    var appliedSize: ResolutionSize?
    /// When the post-respring app first launched and the
    /// confirmation window started; nil until that launch.
    var windowStart: Date?

    /// Seconds the user has to confirm "display is fine" after
    /// the first post-apply launch. Chosen at 90: long enough to
    /// look at the screen and find the button, short enough that
    /// a broken layout self-heals quickly.
    static let confirmWindow: TimeInterval = 90

    enum Evaluation: Equatable, Sendable {
        case idle
        case awaitingConfirmation(deadline: Date)
        case expired
    }

    func evaluate(now: Date) -> Evaluation {
        guard pending else { return .idle }
        guard let windowStart else {
            // Armed but the app has not relaunched yet: the
            // window has not started, nothing can expire.
            return .awaitingConfirmation(deadline: now.addingTimeInterval(Self.confirmWindow))
        }
        let deadline = windowStart.addingTimeInterval(Self.confirmWindow)
        return now > deadline ? .expired : .awaitingConfirmation(deadline: deadline)
    }
}

/// UserDefaults persistence for the watchdog state. The flag
/// must survive the respring (which kills the process), so it
/// lives on disk from the moment Apply succeeds.
enum ResolutionWatchdogStore {
    private static let pendingKey = "LilaShift.resolution.watchdog.pending.v1"
    private static let widthKey = "LilaShift.resolution.watchdog.width.v1"
    private static let heightKey = "LilaShift.resolution.watchdog.height.v1"
    private static let windowStartKey = "LilaShift.resolution.watchdog.windowStart.v1"
    private static let noticeKey = "LilaShift.resolution.watchdog.notice.v1"

    static func load(defaults: UserDefaults = .standard) -> ResolutionWatchdogState {
        var state = ResolutionWatchdogState()
        state.pending = defaults.bool(forKey: pendingKey)
        let width = defaults.integer(forKey: widthKey)
        let height = defaults.integer(forKey: heightKey)
        if width > 0, height > 0 { state.appliedSize = ResolutionSize(width: width, height: height) }
        let start = defaults.double(forKey: windowStartKey)
        if start > 0 { state.windowStart = Date(timeIntervalSince1970: start) }
        return state
    }

    static func arm(size: ResolutionSize, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: pendingKey)
        defaults.set(size.width, forKey: widthKey)
        defaults.set(size.height, forKey: heightKey)
        defaults.removeObject(forKey: windowStartKey)
        defaults.removeObject(forKey: noticeKey)
    }

    static func markWindowStart(_ date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: windowStartKey)
    }

    static func clear(defaults: UserDefaults = .standard) {
        for key in [pendingKey, widthKey, heightKey, windowStartKey] {
            defaults.removeObject(forKey: key)
        }
    }

    /// One-shot notice left behind when the watchdog restores on
    /// its own, so the user learns why the size changed back.
    static func setAutoRestoreNotice(_ text: String, defaults: UserDefaults = .standard) {
        defaults.set(text, forKey: noticeKey)
    }

    static func takeAutoRestoreNotice(defaults: UserDefaults = .standard) -> String? {
        guard let text = defaults.string(forKey: noticeKey) else { return nil }
        defaults.removeObject(forKey: noticeKey)
        return text
    }
}

/// The outcome of one apply / restore, verified by read-back.
struct ResolutionOutcome: Equatable, Sendable {
    let succeeded: Bool
    let detail: String
}

enum ResolutionEngine {
    static let plistPath = "/private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist"
    static let preferencesDirectory = "/private/var/mobile/Library/Preferences"
    static let canvasWidthKey = "canvas_width"
    static let canvasHeightKey = "canvas_height"

    // MARK: - Access

    /// Runs `body` with the preferences directory reachable:
    /// directly when already writable, otherwise inside a
    /// `GXCustomizationAccess` lease; if no lease is granted the
    /// body still runs once against the hotd0g token channel
    /// (which grants internally), and any failure surfaces from
    /// the operations themselves.
    private static func withChannel<T>(_ body: () -> T) -> T {
        if FileManager.default.isWritableFile(atPath: preferencesDirectory) {
            return body()
        }
        var result: T?
        let leased = GXCustomizationAccess.withLease(for: preferencesDirectory) {
            result = body()
        }
        if leased, let result { return result }
        return body()
    }

    // MARK: - Read-back state

    /// The current override, read from the plist itself. Nil
    /// means no override keys are stored (native size in use)
    /// or the file could not be read.
    static func currentOverride() -> ResolutionSize? {
        withChannel { () -> ResolutionSize? in
            guard let dict = readPlistDict() else { return nil }
            guard let width = intValue(dict[canvasWidthKey]),
                  let height = intValue(dict[canvasHeightKey]) else { return nil }
            return ResolutionSize(width: width, height: height)
        }
    }

    /// Whether the access channel could read the preferences
    /// area at all (file present or cleanly absent both count;
    /// a thrown error does not).
    static func channelReachable() -> Bool {
        withChannel { () -> Bool in
            do {
                _ = try Hotd0g.readOptional(plistPath)
                return true
            } catch {
                return false
            }
        }
    }

    private static func readPlistDict() -> [String: Any]? {
        guard let data = (try? Hotd0g.readOptional(plistPath)) ?? nil,
              let object = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil),
              let dict = object as? [String: Any] else { return nil }
        return dict
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let int = value as? Int { return int }
        return nil
    }

    private static func serialize(_ dict: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private static func writePlistData(_ data: Data) throws {
        if Hotd0g.fileExists(plistPath) {
            try Hotd0g.write(plistPath, data)
        } else {
            try Hotd0g.writeCreating(plistPath, data)
        }
    }

    // MARK: - Backup

    static var backupDirectory: URL {
        AppDirectories.resolutionStorage
    }

    private static var backupFile: URL {
        backupDirectory.appendingPathComponent("IOMobileGraphicsFamily-original.plist")
    }

    private static var backupRecordFile: URL {
        backupDirectory.appendingPathComponent("IOMobileGraphicsFamily-original.json")
    }

    struct BackupRecord: Equatable, Sendable {
        /// False when the target plist did not exist before the
        /// first apply; restoring then means removing the two
        /// override keys again (absence is the original state).
        let targetExisted: Bool
    }

    static func existingBackup() -> BackupRecord? {
        guard let data = try? Data(contentsOf: backupRecordFile),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any],
              let existed = dict["targetExisted"] as? Bool else { return nil }
        return BackupRecord(targetExisted: existed)
    }

    /// Saves the pre-write state exactly once: later applies
    /// keep the first backup, because restore must return to
    /// the true original, not to an earlier override.
    private static func backupBeforeWrite() throws {
        if existingBackup() != nil { return }
        try FileManager.default.createDirectory(at: backupDirectory,
                                                withIntermediateDirectories: true)
        let current = try Hotd0g.readOptional(plistPath)
        if let current {
            try current.write(to: backupFile, options: .atomic)
        }
        let record: [String: Any] = ["targetExisted": current != nil,
                                     "savedAt": Date().timeIntervalSince1970]
        let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        try data.write(to: backupRecordFile, options: .atomic)
    }

    private static func clearBackup() {
        try? FileManager.default.removeItem(at: backupFile)
        try? FileManager.default.removeItem(at: backupRecordFile)
    }

    // MARK: - Apply

    static func apply(size: ResolutionSize, native: ResolutionSize) -> ResolutionOutcome {
        let verdict = ResolutionGuard.verdict(for: size, native: native)
        guard verdict == .acceptable else {
            return ResolutionOutcome(succeeded: false, detail: verdict.explanation)
        }
        return withChannel { () -> ResolutionOutcome in
            do {
                try backupBeforeWrite()
            } catch {
                return ResolutionOutcome(
                    succeeded: false,
                    detail: LilaCopy.localized("写前备份失败，已停止写入：\(error.localizedDescription)",
                                               "The pre-write backup failed, so nothing was written: \(error.localizedDescription)"))
            }
            do {
                var dict = readPlistDict() ?? [:]
                dict[canvasWidthKey] = size.width
                dict[canvasHeightKey] = size.height
                try writePlistData(serialize(dict))
            } catch {
                return ResolutionOutcome(
                    succeeded: false,
                    detail: LilaCopy.localized("写入失败：\(error.localizedDescription)",
                                               "Write failed: \(error.localizedDescription)"))
            }
            // Verify by reading the file back; only a matching
            // read-back counts as applied.
            guard currentOverride() == size else {
                _ = restoreFromBackup()
                return ResolutionOutcome(
                    succeeded: false,
                    detail: LilaCopy.localized("回读不一致，已按备份恢复，未应用新分辨率。",
                                               "Read-back did not match, so the backup was restored and the new size was not applied."))
            }
            ResolutionWatchdogStore.arm(size: size)
            return ResolutionOutcome(
                succeeded: true,
                detail: LilaCopy.localized("已写入并回读确认。注销或重启后生效；重新打开紫序时请在 90 秒内确认显示正常，否则会自动恢复原生分辨率。",
                                           "Written and verified by read-back. Respring or reboot to apply; when LilaShift opens again, confirm the display looks right within 90 seconds or the native size is restored automatically."))
        }
    }

    // MARK: - Restore

    /// Restores the native state from the backup taken before
    /// the first apply. Also used by the watchdog on expiry.
    static func restoreNative() -> ResolutionOutcome {
        withChannel { restoreFromBackup() }
    }

    private static func restoreFromBackup() -> ResolutionOutcome {
        guard let record = existingBackup() else {
            // No backup: the only honest restore is stripping
            // the two override keys from the current file.
            return stripOverrideKeys()
        }
        do {
            if record.targetExisted {
                let data = try Data(contentsOf: backupFile)
                try writePlistData(data)
                let restored = (try? Hotd0g.readOptional(plistPath)) ?? nil
                guard restored == data else {
                    return ResolutionOutcome(
                        succeeded: false,
                        detail: LilaCopy.localized("恢复后回读不一致，原生状态未确认。",
                                                   "Read-back after restore did not match the backup; the native state is unconfirmed."))
                }
            } else {
                let outcome = stripOverrideKeys()
                guard outcome.succeeded else { return outcome }
            }
        } catch {
            return ResolutionOutcome(
                succeeded: false,
                detail: LilaCopy.localized("恢复失败：\(error.localizedDescription)",
                                           "Restore failed: \(error.localizedDescription)"))
        }
        ResolutionWatchdogStore.clear()
        clearBackup()
        return ResolutionOutcome(
            succeeded: true,
            detail: LilaCopy.localized("已按备份恢复原生分辨率，注销或重启后生效。",
                                       "Native resolution restored from the backup; respring or reboot to apply."))
    }

    /// Removes only the two canvas keys, keeping any other keys
    /// in the file. When nothing else remains and the file was
    /// created by an apply, removing the file itself restores
    /// the recorded original absence.
    private static func stripOverrideKeys() -> ResolutionOutcome {
        do {
            guard var dict = readPlistDict() else {
                ResolutionWatchdogStore.clear()
                return ResolutionOutcome(
                    succeeded: true,
                    detail: LilaCopy.localized("当前没有分辨率覆盖，已是原生状态。",
                                               "No resolution override is stored; the native size is already in use."))
            }
            dict.removeValue(forKey: canvasWidthKey)
            dict.removeValue(forKey: canvasHeightKey)
            if dict.isEmpty {
                try Hotd0g.remove(plistPath)
            } else {
                try writePlistData(serialize(dict))
            }
        } catch {
            return ResolutionOutcome(
                succeeded: false,
                detail: LilaCopy.localized("恢复失败：\(error.localizedDescription)",
                                           "Restore failed: \(error.localizedDescription)"))
        }
        guard currentOverride() == nil else {
            return ResolutionOutcome(
                succeeded: false,
                detail: LilaCopy.localized("恢复后回读仍有覆盖值，原生状态未确认。",
                                           "An override is still present after restore; the native state is unconfirmed."))
        }
        ResolutionWatchdogStore.clear()
        return ResolutionOutcome(
            succeeded: true,
            detail: LilaCopy.localized("已清除分辨率覆盖，恢复原生尺寸，注销或重启后生效。",
                                       "Resolution override cleared; the native size is back after a respring or reboot."))
    }
}
