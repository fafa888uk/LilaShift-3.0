// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UIKit

/// One-click restore: writes back every original value LilaShift
/// recorded before changing it, across the device-parameter
/// document and the personalization stores, in a single pass.
///
/// This is NOT a factory reset and never claims to be: it can only
/// restore what a first-write backup captured. Surfaces without a
/// recorded original are listed on the page as not covered, with a
/// pointer to their own restore flow. The per-feature restore
/// pages (Backups, Personalization Backups, each tool page) keep
/// their finer-grained flows over the SAME backups — this page is
/// the aggregate executor, not a second bookkeeping system.
///
/// Every item runs through the same verified write path its own
/// page uses (owner-scoped preference restore, transactional
/// stores, the document RestoreEngine under its write lease), and
/// every item reports its own outcome: one failure never stops or
/// fakes the others.
/// Lock-protected progress sink for the restore scan: the scan
/// runs on a detached worker (WorkDeadline) while the page lives
/// on the main actor, so section names cross through this box.
/// The scan reports the section it is ABOUT to run, which is
/// what makes the page's progress label immediate instead of a
/// silent spinner (2026-12-26 restore-speed pass).
final class OneClickRestoreProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((String) -> Void)?
    func set(_ handler: @escaping (String) -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }
    func report(_ section: String) {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        handler?(section)
    }
}

enum OneClickRestoreEngine {
    struct Pending: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        /// Units the confirmation counts (keys, cards, apps…).
        let units: Int
    }

    struct Outcome: Identifiable {
        enum State { case restored, skipped, failed }
        let id: String
        let title: String
        let state: State
        let detail: String
    }

    static func title(for id: String) -> String {
        switch id {
        case "deviceParams": return LilaCopy.localized("设备参数", "Device Parameters")
        case "prefs": return LilaCopy.localized("系统偏好与开关", "System Preferences & Switches")
        case "uikitKeys": return LilaCopy.localized("UIKit 偏好键", "UIKit Preference Keys")
        case "posterBoard": return LilaCopy.localized("锁屏与动态壁纸", "Lock Screen & Live Wallpapers")
        case "screenTime": return LilaCopy.localized("屏幕使用时间", "Screen Time")
        case "statusBar": return LilaCopy.localized("状态栏", "Status Bar")
        case "badges": return LilaCopy.localized("应用角标", "App Badges")
        case "walletCards": return LilaCopy.localized("钱包卡面", "Wallet Card Faces")
        case "iconTheme": return LilaCopy.localized("自定义图标", "Custom Icons")
        case "callTone": return LilaCopy.localized("通话录音提示音", "Call Recording Tone")
        case "appGlass": return LilaCopy.localized("应用液态玻璃", "App Liquid Glass")
        case "wechatLab": return LilaCopy.localized("微信实验室", "WeChat Lab")
        case "passcodeTheme": return LilaCopy.localized("密码键盘主题", "Passcode Keypad Theme")
        case "thermal": return LilaCopy.localized("移除温控", "Thermal Throttling Removal")
        case "otaBlock": return LilaCopy.localized("禁止系统升级", "System Update Block")
        case "duo": return LilaCopy.localized("Duo 全屏适配", "Duo Full-Screen Adaptation")
        case "resolution": return LilaCopy.localized("自定义分辨率", "Custom Resolution")
        case "launchArtwork": return LilaCopy.localized("应用启动图", "App Launch Artwork")
        case "carPlay": return LilaCopy.localized("CarPlay 壁纸", "CarPlay Wallpaper")
        case "dialer": return LilaCopy.localized("拨号键盘皮肤", "Dialer Keypad Skin")
        default: return id
        }
    }

    private static var log: (String) -> Void { { FacetLog.shared.append("[one-click-restore] " + $0) } }

    // MARK: - Scan (synchronous stores; device parameters and
    // launch artwork are scanned by the view through their own
    // asynchronous owners)

    static func scanSync(
        progress: OneClickRestoreProgress? = nil
    ) -> (pending: [Pending], notes: [String]) {
        Hotd0g.consumeSavedTokens()
        var pending: [Pending] = []
        var notes: [String] = []
        // Per-section timing (2026-12-26 restore-speed pass):
        // every section reports its name to the page BEFORE it
        // runs (immediate progress feedback, no silent spinner)
        // and its elapsed milliseconds to the log when it ends,
        // so a slow section is identifiable from the log instead
        // of being an anonymous hang. Wall-clock per section,
        // measured with Date() around the section body on the
        // scan's own worker; the page's 45-second overall
        // deadline still applies on top.
        var sectionStarted = Date()
        func beginSection(_ name: String) {
            progress?.report(name)
            sectionStarted = Date()
        }
        func endSection(_ name: String) {
            let ms = Int(Date().timeIntervalSince(sectionStarted) * 1000)
            log("scan section \(name): \(ms) ms")
        }
        beginSection(LilaCopy.localized("本地备份登记", "Local backup records"))
        // Segmented budget (60000017): the heavy sections below
        // (AppGlass batch check, CarPlay) get a soft deadline.
        // Past it, the section is left out with a note — the
        // page's existing "could not be read, not included"
        // wording — instead of dragging the whole inventory down
        // with it. The view adds a hard overall deadline on top.
        let scanStarted = Date()
        let heavySectionBudget: TimeInterval = 30
        func heavySectionExpired() -> Bool {
            Date().timeIntervalSince(scanStarted) > heavySectionBudget
        }

        let prefKeys = PlistStore.shared.totalRecordedOriginals()
        if prefKeys > 0 {
            pending.append(Pending(id: "prefs", title: title(for: "prefs"),
                                   detail: LilaCopy.localized("已记录原值的 \(prefKeys) 个偏好键，覆盖系统调整、系统开关、主屏幕、相机、辅助功能等页面写过的键。",
                                                              "\(prefKeys) preference keys with recorded originals, across System Adjust, switches, SpringBoard, Camera, Accessibility and more."),
                                   units: prefKeys))
        }

        if StatusBarStore.shared.hasBackup {
            pending.append(Pending(id: "statusBar", title: title(for: "statusBar"),
                                   detail: LilaCopy.localized("移除状态栏覆盖文件并回读确认，恢复系统默认状态栏。",
                                                              "Removes the status bar override files and verifies by read-back."),
                                   units: 1))
        }

        if BadgeStore.shared.loadBackupSnapshot() != nil {
            pending.append(Pending(id: "badges", title: title(for: "badges"),
                                   detail: LilaCopy.localized("把角标改动写回首次修改前保存的快照。",
                                                              "Writes badges back to the snapshot taken before the first change."),
                                   units: 1))
        }

        let cardBackups = CardStore.shared.backups()
        let cardIDs = Set(cardBackups.map(\.cardID))
        if !cardIDs.isEmpty {
            pending.append(Pending(id: "walletCards", title: title(for: "walletCards"),
                                   detail: LilaCopy.localized("\(cardIDs.count) 张卡有备份，每张卡恢复到它最早的一份备份（后来的备份仍保留在钱包卡面页）。",
                                                              "\(cardIDs.count) cards have backups; each is restored to its earliest backup (later backups stay on the Wallet Card page)."),
                                   units: cardIDs.count))
        }

        if IconThemeStore.shared.hasLayoutBackup {
            pending.append(Pending(id: "iconTheme", title: title(for: "iconTheme"),
                                   detail: LilaCopy.localized("把主屏幕图标布局恢复到首次替换前的备份。",
                                                              "Restores the Home Screen icon layout from the backup taken before the first replacement."),
                                   units: 1))
        }

        if (try? CallToneStore.status())?.hasBackup == true {
            pending.append(Pending(id: "callTone", title: title(for: "callTone"),
                                   detail: LilaCopy.localized("把通话录音提示音文件恢复为备份的原文件。",
                                                              "Restores the call recording tone files from their backup."),
                                   units: 1))
        }

        endSection("local records")

        // Cooperative cancellation between sections (60000017):
        // return what has been inventoried so far rather than
        // starting another heavy section for a dead caller.
        if Task.isCancelled { return (pending, notes) }
        beginSection(LilaCopy.localized("应用液态玻璃", "App Liquid Glass"))
        let glassEntries: [AppGlassBatchEntry]
        if heavySectionExpired() {
            glassEntries = []
            notes.append(LilaCopy.localized("应用液态玻璃状态读取超时，本次未纳入；可在应用液态玻璃页逐个还原。",
                                            "App Liquid Glass status reading timed out and is not included; restore per app on its page."))
        } else {
            glassEntries = AppGlassBatch.checkAll()
        }
        let glassReady = glassEntries.filter { entry in
            entry.status?.accounts.contains(where: { $0.hasBackup }) == true
        }
        if !glassReady.isEmpty {
            let names = glassReady.map { entry in
                AppGlassCatalog.all.first { $0.id == entry.targetID }?.name ?? entry.targetID
            }
            pending.append(Pending(id: "appGlass", title: title(for: "appGlass"),
                                   detail: LilaCopy.localized("\(glassReady.count) 个应用有原值备份：\(names.joined(separator: "、"))。",
                                                              "\(glassReady.count) apps have backups: \(names.joined(separator: ", "))."),
                                   units: glassReady.count))
        } else if glassEntries.allSatisfy({ $0.status == nil }) && !glassEntries.isEmpty {
            notes.append(LilaCopy.localized("应用液态玻璃状态读取失败，本次未纳入；可在应用液态玻璃页逐个还原。",
                                            "App Liquid Glass status could not be read and is not included; restore per app on its page."))
        }
        endSection("appGlass")

        beginSection(LilaCopy.localized("微信实验室等其余项目", "WeChat Lab and the remaining items"))
        if let statuses = try? WeChatLabStore.statuses() {
            let backed = statuses.values.filter { $0.hasBackup }.count
            if backed > 0 {
                pending.append(Pending(id: "wechatLab", title: title(for: "wechatLab"),
                                       detail: LilaCopy.localized("\(backed) 个微信实验开关有原值备份，将逐个写回。",
                                                                  "\(backed) WeChat Lab switches have recorded originals."),
                                       units: backed))
            }
        } else {
            notes.append(LilaCopy.localized("微信实验室状态读取失败，本次未纳入；可在微信实验室页还原。",
                                            "WeChat Lab status could not be read and is not included; restore on its page."))
        }

        if SamaePasscodeThemeStore.shared.hasBackup {
            pending.append(Pending(id: "passcodeTheme", title: title(for: "passcodeTheme"),
                                   detail: LilaCopy.localized("移除密码键盘主题并恢复原键盘文件。",
                                                              "Removes the passcode keypad theme and restores the original files."),
                                   units: 1))
        }

        // Thermal / OTA (2026-12-26 restore-correctness pass):
        // these two used to be listed as "delete the keys LilaShift
        // wrote" and restored exactly that way, discarding the
        // original values SystemTweaksStore.apply() recorded on
        // first write (audit item 8). They are now listed — and
        // restored — by recorded original: listed when the switch
        // is on OR a recorded original differs from the current
        // value, and the detail says which path the restore will
        // take (write back originals, or the no-backup fallback).
        if SystemTweaksStore.thermalState.0 == nil
            && !SystemTweaksStore.hasThermalOriginal {
            notes.append(LilaCopy.localized("温控当前状态读不到，本次未纳入；请到系统调整页确认。",
                                            "The thermal state could not be read and is not included; check System Adjust."))
        } else if SystemTweaksStore.thermalNeedsRestore
                    || (SystemTweaksStore.hasThermalOriginal
                        && SystemTweaksStore.thermalState.0 == nil) {
            pending.append(Pending(id: "thermal", title: title(for: "thermal"),
                                   detail: SystemTweaksStore.hasThermalOriginal
                                       ? LilaCopy.localized("将写回紫序首次修改前记录的原值（原文件不存在时按记录删除紫序新建的文件）并回读校验。",
                                                            "Writes back the original recorded before LilaShift's first change (removing a file LilaShift created when the record says it did not exist), verified by read-back.")
                                       : LilaCopy.localized("没有原值备份记录，将删除紫序写入的键恢复默认（兜底方式，结果会如实标注）。",
                                                            "No recorded original exists; the key LilaShift wrote is removed instead (fallback, reported as such)."),
                                   units: 1))
        }
        if SystemTweaksStore.otaState.0 == nil
            && !SystemTweaksStore.hasOTAOriginal {
            notes.append(LilaCopy.localized("禁止升级当前状态读不到，本次未纳入；请到系统调整页确认。",
                                            "The update-block state could not be read and is not included; check System Adjust."))
        } else if SystemTweaksStore.otaNeedsRestore
                    || (SystemTweaksStore.hasOTAOriginal
                        && SystemTweaksStore.otaState.0 == nil) {
            pending.append(Pending(id: "otaBlock", title: title(for: "otaBlock"),
                                   detail: SystemTweaksStore.hasOTAOriginal
                                       ? LilaCopy.localized("将逐个文件写回紫序首次修改前记录的 7 个键原值并回读校验；只成功一部分会如实报告。",
                                                            "Writes back the 7 keys' recorded originals per file, verified by read-back; a partial result is reported as partial.")
                                       : LilaCopy.localized("没有原值备份记录，将删除紫序写入的 7 个键恢复默认（兜底方式，结果会如实标注）。",
                                                            "No recorded original exists; the 7 keys LilaShift wrote are removed instead (fallback, reported as such)."),
                                   units: 1))
        }

        if let duoCount = duoRecordedCount() {
            if duoCount > 0 {
                pending.append(Pending(id: "duo", title: title(for: "duo"),
                                       detail: LilaCopy.localized("已记录 \(duoCount) 个应用的原始版本标记；还原时逐个核对应用容器，容器已变化的应用会跳过并报告。",
                                                                  "\(duoCount) apps have a recorded original tag; each container is re-checked at restore time and changed installs are skipped and reported."),
                                       units: duoCount))
            }
        } else {
            notes.append(LilaCopy.localized("Duo 适配记录读取失败，本次未纳入；可在 Duo 页逐个还原。",
                                            "Duo records could not be read and are not included; restore per app on the Duo page."))
        }

        if ResolutionEngine.currentOverride() != nil || ResolutionEngine.existingBackup() != nil {
            pending.append(Pending(id: "resolution", title: title(for: "resolution"),
                                   detail: LilaCopy.localized("把渲染画布恢复为原生分辨率（写前备份仍保留在分辨率页）。",
                                                              "Restores the native rendering resolution (its pre-write backup stays on the Resolution page)."),
                                   units: 1))
        }

        // UIKit keys (2026-12-28 restore-coverage pass): this
        // writer used to record no originals at all, so its
        // changes were the only ones no restore could undo. It
        // records first-write originals now; list what is on
        // record. (Changes made before the recording existed
        // have no original and cannot be listed — the page's
        // coverage note says originals are the precondition.)
        let uikitCount = R2UIKitOriginals.recordedCount
        if uikitCount > 0 {
            pending.append(Pending(id: "uikitKeys", title: title(for: "uikitKeys"),
                                   detail: LilaCopy.localized("已记录原值的 \(uikitCount) 个 UIKit 偏好键（全局／系统 App／单应用三种作用域），将逐个写回原值并回读校验；原本不存在的键按记录删除。",
                                                              "\(uikitCount) UIKit preference keys with recorded originals (global / system-app / per-app scopes); each is written back and verified by read-back, and keys that were originally absent are removed."),
                                   units: uikitCount))
        }

        // PosterBoard (lock-screen / live wallpapers): the store
        // records a baseline before installing and has a full
        // restoreAll, but was never wired into this page.
        let posterInstalled = PosterBoardStore.installed()
        if !posterInstalled.isEmpty {
            pending.append(Pending(id: "posterBoard", title: title(for: "posterBoard"),
                                   detail: LilaCopy.localized("已安装 \(posterInstalled.count) 个锁屏／动态壁纸描述文件，将全部删除并校验安装前的基线完好。",
                                                              "\(posterInstalled.count) installed lock-screen / live-wallpaper descriptors; all are removed and the pre-install baseline is verified intact."),
                                   units: posterInstalled.count))
        }

        // Screen Time: disable() moves the agent plists aside
        // with a safety backup; restore() puts them back. It was
        // neither covered nor disclosed here before.
        if R2ScreenTimeStore.isDisabled {
            pending.append(Pending(id: "screenTime", title: title(for: "screenTime"),
                                   detail: LilaCopy.localized("屏幕使用时间的代理文件当前被移走停用，将按备份写回原位并校验。",
                                                              "The Screen Time agent files are currently moved aside (disabled); they are written back from the backup and verified."),
                                   units: 1))
        }

        endSection("wechatLab + light sections")

        // Bounded CarPlay check (60000017): the inventory scan
        // used to embed a FULL CarPlayWallpaperStore.scan() —
        // i.e. a second complete container discovery at the end
        // of an already heavy pass, and a prime reason the page
        // never came back on device. The inventory path only
        // consults the shared container inventory and reads the
        // already-located cache directory; the restore itself
        // re-locates through the store's own scan.
        if Task.isCancelled { return (pending, notes) }
        beginSection(LilaCopy.localized("CarPlay 壁纸", "CarPlay Wallpaper"))
        if heavySectionExpired() {
            notes.append(LilaCopy.localized("CarPlay 壁纸状态读取超时，本次未纳入；可在 CarPlay 壁纸页单独还原。",
                                            "CarPlay wallpaper status reading timed out and is not included; restore on the CarPlay Wallpaper page."))
        } else {
            let scan = CarPlayWallpaperStore.scanInventoryOnly()
            let replaced = scan.entries.filter { $0.hasBackup && $0.isReplaced }.count
            if replaced > 0 {
                pending.append(Pending(id: "carPlay", title: title(for: "carPlay"),
                                       detail: LilaCopy.localized("\(replaced) 张 CarPlay 壁纸缓存有原图备份，将逐张写回并回读校验。",
                                                                  "\(replaced) CarPlay wallpaper caches have original backups; each is written back and verified."),
                                       units: replaced))
            }
        }
        endSection("carPlay")
        log("scan total: \(Int(Date().timeIntervalSince(scanStarted) * 1000)) ms, "
            + "\(pending.count) pending, \(notes.count) notes")

        return (pending, notes)
    }

    static func scanLaunchArtwork() async -> Pending? {
        let store = LaunchArtworkStore(
            storage: AppDirectories.launchImagesStorage,
            device: UIDevice.current.identifierForVendor?.uuidString ?? "")
        var restorable = 0
        for app in await store.applications() {
            if (try? await store.state(app))?.canRestore == true { restorable += 1 }
        }
        guard restorable > 0 else { return nil }
        return Pending(id: "launchArtwork", title: title(for: "launchArtwork"),
                       detail: LilaCopy.localized("\(restorable) 个应用的启动图有原图记录，将逐个写回。",
                                                  "\(restorable) apps have recorded launch-artwork originals."),
                       units: restorable)
    }

    // MARK: - Duo recorded originals (read-only view of the Duo
    // page's own saved state; the restore re-checks containers
    // exactly like the page's per-app restore does)

    private static func duoSavedState() -> DuoSavedState? {
        guard let data = UserDefaults.standard.data(forKey: "DuoAdaptation.state.v1") else { return nil }
        return try? JSONDecoder().decode(DuoSavedState.self, from: data)
    }

    private static func duoRecordedCount() -> Int? {
        guard let data = UserDefaults.standard.data(forKey: "DuoAdaptation.state.v1") else { return 0 }
        guard let state = try? JSONDecoder().decode(DuoSavedState.self, from: data) else { return nil }
        return state.originals.count
    }

    // MARK: - Restore (one synchronous item; never throws)

    static func restoreSync(_ id: String) -> Outcome {
        let title = title(for: id)
        do {
            switch id {
            case "prefs":
                let count = try PlistStore.shared.restoreAllRecorded(log: log)
                return Outcome(id: id, title: title, state: count > 0 ? .restored : .skipped,
                               detail: count > 0
                                   ? LilaCopy.localized("已写回 \(count) 个偏好键的原值并逐项回读确认。", "Wrote back \(count) preference keys and verified each by read-back.")
                                   : LilaCopy.localized("没有可还原的偏好键。", "No preference keys to restore."))
            case "uikitKeys":
                let (restored, failures) = R2UIKitOriginals.restoreAll()
                if !failures.isEmpty {
                    return Outcome(id: id, title: title, state: .failed,
                                   detail: LilaCopy.localized("已写回 \(restored) 个 UIKit 键的原值；失败：\(failures.joined(separator: "；"))",
                                                              "Wrote back \(restored) UIKit keys; failures: \(failures.joined(separator: "; "))"))
                }
                return Outcome(id: id, title: title, state: restored > 0 ? .restored : .skipped,
                               detail: restored > 0
                                   ? LilaCopy.localized("已写回 \(restored) 个 UIKit 偏好键的原值并回读确认。", "Wrote back \(restored) UIKit preference keys and verified by read-back.")
                                   : LilaCopy.localized("没有可还原的 UIKit 键。", "No UIKit keys to restore."))
            case "posterBoard":
                let result = try PosterBoardStore.restoreAll()
                if !result.failedDeletions.isEmpty {
                    return Outcome(id: id, title: title, state: .failed,
                                   detail: LilaCopy.localized("以下描述文件删除后回读仍在，未能移除：\(result.failedDeletions.joined(separator: "；"))。它们仍留在追踪清单里，可到锁屏与动态壁纸页重试。",
                                                              "These descriptors are still present after deletion and could not be removed: \(result.failedDeletions.joined(separator: "; ")). They remain in the tracking list; retry on the Lock Screen & Live Wallpapers page."))
                }
                if !result.missingBaseline.isEmpty {
                    return Outcome(id: id, title: title, state: .failed,
                                   detail: LilaCopy.localized("已删除紫序安装的描述文件，但安装前的基线有 \(result.missingBaseline.count) 项缺失：\(result.missingBaseline.joined(separator: "；"))",
                                                              "Removed LilaShift's descriptors, but \(result.missingBaseline.count) pre-install baseline items are missing: \(result.missingBaseline.joined(separator: "; "))"))
                }
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("已删除紫序安装的锁屏／动态壁纸描述文件并逐项回读确认，基线校验完好。", "Removed LilaShift's lock-screen / live-wallpaper descriptors, each verified by read-back; baseline verified intact."))
            case "screenTime":
                try R2ScreenTimeStore.restore()
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("屏幕使用时间代理文件已按备份写回原位并逐个回读校验。", "Screen Time agent files written back from the backup, each verified by read-back."))
            case "statusBar":
                try StatusBarStore.shared.restore(log: log)
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("状态栏覆盖文件已移除并回读确认不存在。", "Override files removed and verified absent."))
            case "badges":
                try BadgeStore.shared.restoreBackup(log: log)
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("角标已写回备份快照。", "Badges written back from the backup snapshot."))
            case "walletCards":
                var restoredCards = 0
                var failures: [String] = []
                let all = CardStore.shared.backups()
                for cardID in Set(all.map(\.cardID)).sorted() {
                    guard let oldest = all.filter({ $0.cardID == cardID }).min(by: { $0.createdAt < $1.createdAt }) else { continue }
                    do {
                        _ = try CardStore.shared.restore(backupID: oldest.id, log: log)
                        restoredCards += 1
                    } catch {
                        failures.append("\(oldest.cardName): \(error.localizedDescription)")
                    }
                }
                if !failures.isEmpty {
                    return Outcome(id: id, title: title, state: .failed,
                                   detail: LilaCopy.localized("已恢复 \(restoredCards) 张卡；失败：\(failures.joined(separator: "；"))",
                                                              "Restored \(restoredCards) cards; failures: \(failures.joined(separator: "; "))"))
                }
                return Outcome(id: id, title: title, state: restoredCards > 0 ? .restored : .skipped,
                               detail: LilaCopy.localized("已把 \(restoredCards) 张卡恢复到各自最早的备份。", "Restored \(restoredCards) cards to their earliest backups."))
            case "iconTheme":
                try IconThemeStore.shared.restoreAll(log: log)
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("主屏幕图标布局已恢复到备份。", "Home Screen icon layout restored from backup."))
            case "callTone":
                _ = try CallToneStore.restore()
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("通话录音提示音已恢复为原文件。", "Call recording tone restored."))
            case "appGlass":
                // Single pass (2026-12-26 restore-speed pass):
                // this used to run checkAll() first and then
                // restoreAll(), which itself re-checks every app
                // — three full container passes at run time.
                // restoreAll already decides per app from its own
                // pre-restore status; its no-backup entries come
                // back with the skip note and are counted as
                // skipped here, not failures.
                var restored = 0
                var skippedNoBackup = 0
                var failures: [String] = []
                for entry in AppGlassBatch.restoreAll() {
                    let name = AppGlassCatalog.all.first { $0.id == entry.targetID }?.name ?? entry.targetID
                    if let message = entry.errorMessage {
                        if message.contains("没有备份") || message.contains("No backup") {
                            skippedNoBackup += 1
                        } else {
                            failures.append("\(name): \(message)")
                        }
                    } else {
                        restored += 1
                    }
                }
                if !failures.isEmpty {
                    return Outcome(id: id, title: title, state: .failed,
                                   detail: LilaCopy.localized("已恢复 \(restored) 个应用；失败：\(failures.joined(separator: "；"))",
                                                              "Restored \(restored) apps; failures: \(failures.joined(separator: "; "))"))
                }
                return Outcome(id: id, title: title, state: restored > 0 ? .restored : .skipped,
                               detail: restored > 0
                                   ? LilaCopy.localized("已把 \(restored) 个应用的液态玻璃开关写回原值\(skippedNoBackup > 0 ? "；\(skippedNoBackup) 个应用没有备份未动" : "")。",
                                                        "Restored Liquid Glass switches for \(restored) apps\(skippedNoBackup > 0 ? "; \(skippedNoBackup) apps had no backup and were left alone" : "").")
                                   : LilaCopy.localized("没有可还原的应用液态玻璃备份。", "No App Liquid Glass backups to restore."))
            case "wechatLab":
                let count = try WeChatLabStore.restoreAll()
                return Outcome(id: id, title: title, state: count > 0 ? .restored : .skipped,
                               detail: count > 0
                                   ? LilaCopy.localized("已写回 \(count) 个微信实验开关的原值。", "Wrote back \(count) WeChat Lab switches.")
                                   : LilaCopy.localized("没有可还原的微信实验开关。", "No WeChat Lab switches to restore."))
            case "passcodeTheme":
                _ = try SamaePasscodeThemeStore.shared.restore()
                return Outcome(id: id, title: title, state: .restored,
                               detail: LilaCopy.localized("密码键盘主题已还原。", "Passcode keypad theme restored."))
            case "thermal":
                // Write back the recorded original (audit item
                // 8); key deletion is only the no-backup fallback
                // and is labelled as such in the outcome.
                switch try SystemTweaksStore.restoreThermalOriginal() {
                case .wroteBackOriginals:
                    return Outcome(id: id, title: title, state: .restored,
                                   detail: LilaCopy.localized("已写回首次记录的温控原值并回读确认，重启后生效。", "Wrote back the recorded thermal original and verified by read-back; takes effect after reboot."))
                case .deletedKeysFallback:
                    return Outcome(id: id, title: title, state: .restored,
                                   detail: LilaCopy.localized("没有原值备份记录，已删除紫序写入的温控键（兜底方式），重启后恢复系统默认调度。", "No recorded original existed, so the thermal key LilaShift wrote was removed (fallback); stock scheduling returns after reboot."))
                case .nothingToDo:
                    return Outcome(id: id, title: title, state: .skipped,
                                   detail: LilaCopy.localized("温控当前已是原始状态，未写入。", "Thermal is already at its original state; nothing written."))
                }
            case "otaBlock":
                let ota = try SystemTweaksStore.restoreOTAOriginal()
                let done = ota.restored + ota.fallback
                if done == 0 {
                    return Outcome(id: id, title: title, state: .skipped,
                                   detail: LilaCopy.localized("禁止升级当前已是原始状态，未写入。", "Update block is already at its original state; nothing written."))
                }
                var parts: [String] = []
                if ota.restored > 0 {
                    parts.append(LilaCopy.localized("\(ota.restored) 个文件已写回记录的原值", "\(ota.restored) file(s) written back to their recorded originals"))
                }
                if ota.fallback > 0 {
                    parts.append(LilaCopy.localized("\(ota.fallback) 个文件无原值备份、已删键兜底", "\(ota.fallback) file(s) had no recorded original and were restored by key deletion (fallback)"))
                }
                if ota.failed > 0 {
                    return Outcome(id: id, title: title, state: .failed,
                                   detail: LilaCopy.localized("部分完成：\(parts.joined(separator: "；"))；\(ota.failed) 个文件失败，请到系统调整页重试。",
                                                              "Partial: \(parts.joined(separator: "; ")); \(ota.failed) file(s) failed — retry on the System Adjust page."))
                }
                return Outcome(id: id, title: title, state: .restored,
                               detail: parts.joined(separator: "；")
                                   + LilaCopy.localized("，均已回读确认。", ", all verified by read-back."))
            case "duo":
                guard let state = duoSavedState(), !state.originals.isEmpty else {
                    return Outcome(id: id, title: title, state: .skipped,
                                   detail: LilaCopy.localized("没有可还原的 Duo 记录。", "No Duo records to restore."))
                }
                let installs = try DuoAdaptationEngine.loadApps().map { DuoInstallation($0) }
                var changes: [String: DuoSDKVersion] = [:]
                for install in installs {
                    if let original = state.original(for: install) { changes[install.id] = original }
                }
                let skipped = state.originals.count - changes.count
                guard !changes.isEmpty else {
                    return Outcome(id: id, title: title, state: .skipped,
                                   detail: LilaCopy.localized("\(state.originals.count) 条记录对应的应用容器都已变化，未写入；请到 Duo 页逐个确认。",
                                                              "All \(state.originals.count) recorded installs changed containers; nothing written. Check the Duo page."))
                }
                let summary = try DuoAdaptationEngine.apply(changes: changes)
                return Outcome(id: id, title: title, state: .restored,
                               detail: skipped > 0
                                   ? LilaCopy.localized("已写回 \(changes.count) 个应用的原始标记；\(skipped) 个应用容器已变化已跳过。\(summary)",
                                                        "Restored \(changes.count) apps; \(skipped) skipped (container changed). \(summary)")
                                   : LilaCopy.localized("已写回 \(changes.count) 个应用的原始标记。\(summary)",
                                                        "Restored \(changes.count) apps. \(summary)"))
            case "resolution":
                let outcome = ResolutionEngine.restoreNative()
                return Outcome(id: id, title: title, state: outcome.succeeded ? .restored : .failed,
                               detail: outcome.detail)
            case "carPlay":
                let scan = try CarPlayWallpaperStore.scan()
                let count = try CarPlayWallpaperStore.restoreAll(entries: scan.entries)
                return Outcome(id: id, title: title, state: count > 0 ? .restored : .skipped,
                               detail: count > 0
                                   ? LilaCopy.localized("已写回 \(count) 张 CarPlay 壁纸原图并回读校验。", "Restored \(count) CarPlay wallpapers and verified by read-back.")
                                   : LilaCopy.localized("没有可还原的 CarPlay 壁纸。", "No CarPlay wallpapers to restore."))
            case "dialer":
                guard let container = DialerSkin.phoneContainer() else {
                    return Outcome(id: id, title: title, state: .skipped,
                                   detail: LilaCopy.localized("电话应用容器打不开，未执行。", "Phone container unavailable; skipped."))
                }
                let count = try DialerSkin.restore(container: container)
                return Outcome(id: id, title: title, state: count > 0 ? .restored : .skipped,
                               detail: count > 0
                                   ? LilaCopy.localized("已写回 \(count) 张拨号键盘原图。", "Restored \(count) keypad images.")
                                   : LilaCopy.localized("没有拨号键盘原图备份。", "No keypad backups found."))
            default:
                return Outcome(id: id, title: title, state: .skipped,
                               detail: LilaCopy.localized("未知项目，未执行。", "Unknown item; skipped."))
            }
        } catch {
            return Outcome(id: id, title: title, state: .failed, detail: error.localizedDescription)
        }
    }

    static func restoreLaunchArtwork() async -> Outcome {
        let id = "launchArtwork"
        let title = title(for: id)
        let store = LaunchArtworkStore(
            storage: AppDirectories.launchImagesStorage,
            device: UIDevice.current.identifierForVendor?.uuidString ?? "")
        var apps = 0
        var files = 0
        var failures: [String] = []
        for app in await store.applications() {
            guard (try? await store.state(app))?.canRestore == true else { continue }
            do {
                files += try await store.restore(app)
                apps += 1
            } catch {
                failures.append("\(app.name): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            return Outcome(id: id, title: title, state: .failed,
                           detail: LilaCopy.localized("已恢复 \(apps) 个应用；失败：\(failures.joined(separator: "；"))",
                                                      "Restored \(apps) apps; failures: \(failures.joined(separator: "; "))"))
        }
        return Outcome(id: id, title: title, state: apps > 0 ? .restored : .skipped,
                       detail: LilaCopy.localized("已写回 \(apps) 个应用的启动图原图（共 \(files) 个文件）。",
                                                  "Restored launch artwork for \(apps) apps (\(files) files)."))
    }
}

// MARK: - Page

struct OneClickRestoreView: View {
    @EnvironmentObject private var manager: GestaltManager
    @State private var scanning = true
    /// Current scan section, fed by the scan's progress reports
    /// so the wait shows what is being read right now instead of
    /// an unlabelled spinner (2026-12-26 restore-speed pass).
    @State private var scanStage: String?
    @State private var pending: [OneClickRestoreEngine.Pending] = []
    @State private var notes: [String] = []
    @State private var mgRecord: BackupRecord?
    @State private var confirming = false
    @State private var running = false
    @State private var outcomes: [OneClickRestoreEngine.Outcome] = []
    @State private var finished = false
    /// Task handles so the scan/run can be cancelled from the
    /// page (60000017); before this the view awaited detached
    /// work with no handle and no deadline.
    @State private var scanTask: Task<Void, Never>?
    @State private var runTask: Task<Void, Never>?

    private typealias Pending = OneClickRestoreEngine.Pending
    private typealias Outcome = OneClickRestoreEngine.Outcome

    private var totalUnits: Int { pending.reduce(0) { $0 + $1.units } }

    /// Surfaces with no recorded original (or only a per-item
    /// restore flow). Listed honestly instead of implying the
    /// one-click pass covers them.
    private static let uncovered: [(String, String)] = [
        (LilaCopy.localized("开屏广告锁", "Splash-Ad Lock"),
         LilaCopy.localized("按应用逐个锁定、没有全局登记，请到开屏广告锁页按应用解锁。注意：解锁只恢复文件权限，被清空的广告配置内容不写回，靠应用自己重建。", "Locked per app with no global registry; unlock per app on the Splash-Ad Lock page. Note: unlocking restores file permissions only — the cleared ad-config content is not written back and is rebuilt by the app itself.")),
        (LilaCopy.localized("应用声音", "App Sounds"),
         LilaCopy.localized("按应用逐条替换，原值在各应用自己的记录里，请到应用声音页逐个还原。", "Replaced per app with originals in each app's own records; restore per app on the App Sounds page.")),
        (LilaCopy.localized("壁纸包", "Wallpaper Packs"),
         LilaCopy.localized("按包安装与卸载，请到壁纸工坊逐包卸载。", "Installed and removed per pack; uninstall in Wallpaper Studio.")),
        (LilaCopy.localized("桌面布局备份", "Home Layout Backups"),
         LilaCopy.localized("有多个命名槽位，需要人工选定，请到桌面布局页选槽位还原。", "Named slots need a manual choice; restore on the Home Layout page.")),
        (LilaCopy.localized("安全补丁", "Safe Patch"),
         LilaCopy.localized("有自己的快照一致性校验流程，请在其页面内还原。", "Has its own snapshot-verified flow; restore on its page.")),
        (LilaCopy.localized("小红书玻璃附加项", "Xiaohongshu Glass Extras"),
         LilaCopy.localized("有自己的基线快照与合并还原，请到小红书玻璃页还原。", "Has its own baseline snapshot and merge restore; restore on the Xiaohongshu Glass page.")),
        (LilaCopy.localized("描述文件开关 / 锁屏脚注", "Profile Switches / Lock-Screen Footnote"),
         LilaCopy.localized("原值备份在各自的记录里，请到描述文件工具与系统设置页分别还原。", "Originals are kept in their own records; restore on the Profiles tool and System Settings pages.")),
        (LilaCopy.localized("字体安装", "Font Installation"),
         LilaCopy.localized("注册是纯新增、不覆盖系统字体，请到字体页注销。", "Registration only adds fonts and never overwrites system fonts; unregister on the Fonts page.")),
        (LilaCopy.localized("网络中心 VPN 配置", "Network Hub VPN Configuration"),
         LilaCopy.localized("保存在系统 VPN 偏好里，请到网络中心断开并删除，或在系统设置里移除。", "Stored in the system VPN preferences; disconnect and remove it in Network Hub, or remove it in Settings.")),
        (LilaCopy.localized("缓存清理 / 重复文件删除", "Cache Cleaning / Duplicate Removal"),
         LilaCopy.localized("属于删除类操作，被删内容没有原值可以写回。", "Deletions have no original value to write back.")),
        (LilaCopy.localized("伪装保留集（地区码 / AI 组开关 / Siri 模式）", "Spoof Kept Set (Region Code / AI Group Flag / Siri Mode)"),
         LilaCopy.localized("Siri AI 伪装的第二阶段按设计只还原三条身份键，地区码、AI 组开关与 Siri 模式保留不还原（资格判定要靠它们持续成立）。地区码原值只记在伪装页的身份备份里：本页的设备参数整表恢复写回的是首次读取快照（其中已含当时的地区码）；没有整表备份时，本页不会单独写回地区码，请到 Siri AI 设备身份页按其说明处理。", "Stage two of the Siri AI spoof restores only the three identity keys by design; the region code, AI group flag and Siri mode are kept (eligibility depends on them staying in place). The region-code original is recorded only in the spoof page's identity backup: this page's full-table device-parameter restore writes back the first-read snapshot (which already contains the region code as first read); without that snapshot, this page does not write the region code back on its own — see the Siri AI Device Identity page.")),
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                intro
                if scanning {
                    HStack(spacing: LilaSpacing.small) {
                        ProgressView()
                        Text(scanStage.map {
                            LilaCopy.localized("正在盘点：\($0)…", "Scanning: \($0)…")
                        } ?? LilaCopy.localized("正在盘点有原值备份的改动…", "Scanning for changes with recorded originals…"))
                            .font(.subheadline).foregroundStyle(LilaColors.muted)
                        Button(LilaCopy.localized("取消", "Cancel")) { scanTask?.cancel() }
                            .font(.subheadline)
                    }
                } else if finished {
                    resultsSection
                } else {
                    pendingSection
                }
                uncoveredSection
                relationSection
            }
            .padding(.horizontal, LilaSpacing.large)
            .padding(.vertical, LilaSpacing.large)
            .lilaContentWidth()
        }
        .lilaPageBackground()
        .navigationTitle(LilaCopy.localized("一键还原", "One-Click Restore"))
        .navigationBarTitleDisplayMode(.inline)
        .task { startScan() }
        .onDisappear { scanTask?.cancel(); runTask?.cancel() }
        // T-20: the full restore is a highest-risk write set, so it
        // uses the unified full-screen red long-press confirmation.
        .fullScreenCover(isPresented: $confirming) {
            DangerLongPressConfirmView(
                title: LilaCopy.localized("确认一键还原？", "Restore everything listed?"),
                detail: LilaCopy.localized(
                    "将把下面 \(pending.count) 类改动写回紫序首次记录的原值：\(pending.map(\.title).joined(separator: "、"))。每类都走各自页面的验真还原路径，逐项报告结果；设备参数整表恢复前会自动再备份一份当前状态，可在备份页反悔。",
                    "Writes back \(pending.count) groups to the originals LilaShift first recorded: \(pending.map(\.title).joined(separator: ", ")). Each uses its own page's verified restore path and reports its own result; the device-parameter restore first backs up the current state, so it can be undone from Backups."),
                actionLabel: LilaCopy.localized("长按还原全部 \(totalUnits) 项", "Hold to restore all \(totalUnits) items"),
                onConfirm: { confirming = false; startRun() },
                onCancel: { confirming = false })
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Label(LilaCopy.localized("恢复到紫序首次记录的原始状态", "Back to the state LilaShift first recorded"),
                  systemImage: "arrow.uturn.backward.circle")
                .font(.headline).foregroundStyle(LilaColors.ink)
            Text(LilaCopy.localized(
                "把紫序改过、并且写前留了原值备份的设置一次全部写回。它不是恢复出厂设置：紫序没改过或没留备份的内容不在范围内（见下方未覆盖清单）。还原完成后请冷重启（关机再开机）让系统重新加载，不要只注销。",
                "Writes back, in one pass, every setting LilaShift changed after recording its original value. This is not a factory reset: anything LilaShift never changed, or changed without a recorded original, is out of scope (see the not-covered list below). When it finishes, do a full power-off reboot so the system reloads — do not just respring."))
                .font(.subheadline).foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var pendingSection: some View {
        if pending.isEmpty {
            LilaEmptyState(
                title: LilaCopy.localized("没有可还原的改动", "Nothing to restore"),
                message: LilaCopy.localized("没有找到带原值备份的改动记录。如果刚装好紫序或备份已被清理，这里会是空的。", "No changes with recorded originals were found. This is empty on a fresh install or after backups were cleared."),
                systemImage: "checkmark.circle")
        } else {
            LilaSectionHeader(title: LilaCopy.localized("将还原 \(totalUnits) 项（\(pending.count) 类）", "Will restore \(totalUnits) items in \(pending.count) groups"))
            ForEach(pending) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(LilaColors.ink)
                    Text(item.detail).font(.footnote).foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(notes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(LilaCopy.localized("拨号键盘皮肤没有独立的备份登记，将在执行时检查电话容器里是否有原图，有才还原并报告。",
                                    "The dialer skin keeps no separate backup registry; it is checked during the run and reported only if originals are found."))
                .font(.footnote).foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                confirming = true
            } label: {
                Label(LilaCopy.localized("一键还原全部", "Restore Everything"), systemImage: "arrow.uturn.backward")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(LilaAuroraPrimaryButtonStyle())
            .disabled(running || manager.isBusy)
            if running {
                HStack(spacing: LilaSpacing.small) {
                    ProgressView()
                    Text(LilaCopy.localized("正在逐项还原…", "Restoring item by item…"))
                        .font(.subheadline).foregroundStyle(LilaColors.muted)
                    Button(LilaCopy.localized("取消", "Cancel")) { runTask?.cancel() }
                        .font(.subheadline)
                }
            }
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            let restored = outcomes.filter { $0.state == .restored }.count
            let failed = outcomes.filter { $0.state == .failed }.count
            LilaSectionHeader(title: LilaCopy.localized("还原结果", "Restore Results"))
            Text(failed == 0
                 ? LilaCopy.localized("已完成 \(restored) 类还原，没有失败项。请现在冷重启（关机再开机）让全部改动生效，不要只注销。",
                                      "Restored \(restored) groups with no failures. Power the device fully off and on now so everything takes effect — do not just respring.")
                 : LilaCopy.localized("已完成 \(restored) 类还原，\(failed) 类失败（见下）。失败项没有动其他数据，可到对应页面单独重试。冷重启后再复查。",
                                      "Restored \(restored) groups; \(failed) failed (below). Failures touched nothing else; retry them on their own pages. Reboot fully, then check again."))
                .font(.subheadline).foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(outcomes) { outcome in
                HStack(alignment: .top, spacing: LilaSpacing.small) {
                    Image(systemName: outcome.state == .restored ? "checkmark.circle.fill"
                          : outcome.state == .failed ? "xmark.octagon.fill" : "minus.circle")
                        .foregroundStyle(outcome.state == .restored ? LilaColors.brand
                                         : outcome.state == .failed ? Color.red : LilaColors.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outcome.title).font(.subheadline.weight(.semibold)).foregroundStyle(LilaColors.ink)
                        Text(outcome.detail).font(.footnote).foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                finished = false
                outcomes = []
                startScan()
            } label: {
                Label(LilaCopy.localized("重新盘点", "Scan Again"), systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
    }

    private var uncoveredSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            LilaSectionHeader(title: LilaCopy.localized("一键还原不覆盖", "Not Covered by One-Click Restore"))
            ForEach(Array(Self.uncovered.enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.0).font(.subheadline.weight(.semibold)).foregroundStyle(LilaColors.ink)
                    Text(entry.1).font(.footnote).foregroundStyle(LilaColors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var relationSection: some View {
        Text(LilaCopy.localized(
            "与逐项还原的关系：本页和「备份与还原」「个性化备份」以及各功能页用的是同一批原值备份，本页只是把它们汇总一次执行；逐项页都保留，需要精细处理时仍从逐项页走。",
            "Relationship to per-item restore: this page uses the same recorded originals as Backups, Personalization Backups and each tool page — it only runs them together. The per-item pages stay for finer control."))
            .font(.footnote).foregroundStyle(LilaColors.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Scan & run

    private func startScan() {
        scanTask?.cancel()
        scanTask = Task { await scan() }
    }

    private func startRun() {
        runTask?.cancel()
        runTask = Task { await run() }
    }

    private func scan() async {
        scanning = true
        scanStage = nil
        await manager.refreshBackupIndex()
        mgRecord = manager.backups.filter { $0.isOriginalBackup }.min(by: { $0.date < $1.date })
        // The launch-artwork inventory is independent of the
        // synchronous stores, so it runs CONCURRENTLY with the
        // sync scan instead of queuing behind it (2026-12-26
        // restore-speed pass); the container lookups both sides
        // need come from the process-wide ContainerInventory
        // snapshot (60-second TTL), so the two passes share one
        // discovery instead of each walking the container root.
        async let artworkScan = OneClickRestoreEngine.scanLaunchArtwork()
        // Hard overall deadline (60000017): 45 seconds for the
        // whole inventory, on top of scanSync's own segmented
        // budget. A timeout lands as a note with empty results —
        // the page always comes back.
        let progress = OneClickRestoreProgress()
        progress.set { stage in
            DispatchQueue.main.async { scanStage = stage }
        }
        let syncResult = await WorkDeadline.run(
            stage: LilaCopy.localized("盘点有原值备份的改动",
                                      "Scanning for changes with recorded originals"),
            seconds: 45) {
            OneClickRestoreEngine.scanSync(progress: progress)
        }
        guard !Task.isCancelled else { scanning = false; return }
        let sync: (pending: [Pending], notes: [String])
        switch syncResult {
        case .success(let value):
            sync = value
        case .failure(let error):
            sync = ([], [error.localizedDescription])
        }
        var items = sync.pending
        if let record = mgRecord {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            items.insert(Pending(
                id: "deviceParams", title: OneClickRestoreEngine.title(for: "deviceParams"),
                detail: LilaCopy.localized(
                    "整表恢复到 \(formatter.string(from: record.date)) 首次读取到的设备原始配置（一键解锁、地区、AI 等全部设备参数改动一并回滚）。",
                    "Restores the whole table to the device state first read on \(formatter.string(from: record.date)) (unlock, region, AI and every other device-parameter change)."),
                units: 1), at: 0)
        }
        if !Task.isCancelled,
           let artwork = await artworkScan {
            items.append(artwork)
        }
        pending = items
        var allNotes = sync.notes
        if mgRecord == nil {
            // The device-parameters row is the broadest item on
            // this page (region, unlock, AI keys all live in it)
            // and it used to vanish silently when no first-read
            // original backup exists (audit P2-11). Disclose the
            // absence instead of letting the page imply a full
            // restore.
            allNotes.append(LilaCopy.localized(
                "未找到首次原始备份，设备参数本次不还原：一键解锁、地区、AI 等设备参数改动不在本次范围内，请到各自页面处理。",
                "No first-read original backup was found, so device parameters are NOT restored this time: unlock, region, AI and other device-parameter changes are out of scope for this run — handle them on their own pages."))
        }
        notes = allNotes
        scanStage = nil
        scanning = false
    }

    /// One restore item under the deadline discipline
    /// (60000017): per-item deadline, timeouts and cancellation
    /// become ordinary per-item outcomes instead of a page that
    /// never comes back.
    private func runItem(_ id: String) async -> Outcome {
        let title = OneClickRestoreEngine.title(for: id)
        if Task.isCancelled {
            return Outcome(id: id, title: title, state: .skipped,
                           detail: LilaCopy.localized("已取消，本项未执行。",
                                                      "Cancelled; this item was not run."))
        }
        let result = await WorkDeadline.run(stage: title, seconds: 60) {
            OneClickRestoreEngine.restoreSync(id)
        }
        switch result {
        case .success(let outcome):
            return outcome
        case .failure(let error):
            return Outcome(id: id, title: title, state: .failed,
                           detail: error.localizedDescription)
        }
    }

    private func run() async {
        running = true
        outcomes = []
        Hotd0g.consumeSavedTokens()

        if let record = mgRecord, pending.contains(where: { $0.id == "deviceParams" }) {
            let title = OneClickRestoreEngine.title(for: "deviceParams")
            if let blocked = manager.restoreBlocker(record) {
                outcomes.append(Outcome(id: "deviceParams", title: title, state: .failed, detail: blocked))
            } else {
                let ok = await manager.restore(record)
                outcomes.append(Outcome(
                    id: "deviceParams", title: title,
                    state: ok ? .restored : .failed,
                    detail: ok
                        ? LilaCopy.localized("设备参数已整表恢复并回读核对。", "Device parameters restored and verified by read-back.")
                        : LilaCopy.localized("恢复未完成，请到备份与还原页查看报告后重试。", "Restore did not complete; see the report on the Backups page and retry there.")))
            }
        }

        let syncIDs = pending.map(\.id).filter { $0 != "deviceParams" && $0 != "launchArtwork" }
        for id in syncIDs {
            outcomes.append(await runItem(id))
        }
        // Dialer keeps no registry: always probe it during a run.
        // Its execution no longer re-runs any discovery: the
        // phone container lookup is a single bounded call. The
        // outcome is always reported — including "nothing found"
        // — so the run's results never silently omit it.
        outcomes.append(await runItem("dialer"))
        if pending.contains(where: { $0.id == "launchArtwork" }) {
            if Task.isCancelled {
                outcomes.append(Outcome(
                    id: "launchArtwork",
                    title: OneClickRestoreEngine.title(for: "launchArtwork"),
                    state: .skipped,
                    detail: LilaCopy.localized("已取消，本项未执行。",
                                               "Cancelled; this item was not run.")))
            } else {
                outcomes.append(await OneClickRestoreEngine.restoreLaunchArtwork())
            }
        }

        running = false
        finished = true
    }
}
