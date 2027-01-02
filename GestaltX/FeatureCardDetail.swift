// SPDX-License-Identifier: GPL-3.0-only
// Unified feature card (LilaShift 5.1.2 stage 4, task book §5) —
// the eleven facts every feature card shows, and the seven
// availability states, derived from real code capability.
//
// Honesty rules (task book §5, §12.6): a feature that only
// previews or exports is `.previewOnly`, a feature whose real
// behaviour has not been verified on this device is
// `.unverified`, and a feature with no implementation is
// `.notImplemented`. No card claims a capability its code does
// not have. For presets the live status comes from the
// compatibility resolver when the device has been read; before a
// read every preset is `.unverified` — a row never claims a
// status for an unread device (the catalog browser's rule).
//
// For system-write features the card states the real flow: the
// Confirm Changes page shows the diff, backs up before writing,
// asks for confirmation, verifies after writing, and the Backups
// page is the real restore entry. The card links to both; it
// never shows a success animation without a write result.
import Foundation
import SwiftUI

/// The seven unified availability states (task book §5). Titles
/// reuse existing localized strings wherever one already says the
/// same thing.
enum FeatureAvailabilityStatus: String, CaseIterable, Sendable {
    case available
    case needsDeviceCondition
    case previewOnly
    case experimental
    case unverified
    case unavailable
    case notImplemented

    var title: String {
        switch self {
        case .available: return L("Available")
        case .needsDeviceCondition: return L("Needs a device condition")
        case .previewOnly: return L("Preview only")
        case .experimental: return L("Experimental")
        case .unverified: return L("Unverified")
        case .unavailable: return L("Unsupported")
        case .notImplemented: return L("Not implemented")
        }
    }

    /// The badge tint. Availability is green, conditions and
    /// experiments are orange, preview-only is the lavender-blue
    /// category tint, unknown states are the system grays, and
    /// unavailable / not implemented are red / tertiary label. The
    /// tints are the same tokens the glass status badges use, so
    /// a card badge matches the rest of the app in both modes.
    /// (fix22: `.tertiary` is a ShapeStyle, not a Color — it only
    /// works in `.foregroundStyle(.tertiary)`. The tertiary system
    /// gray as a Color is `Color(uiColor: .tertiaryLabel)`, the
    /// same `Color(uiColor:)` pattern the app already uses for
    /// `.tertiarySystemFill`.)
    var tint: Color {
        switch self {
        case .available: return GlassTokens.successColor
        case .needsDeviceCondition, .experimental: return GlassTokens.warningColor
        case .previewOnly: return .lavenderBlue
        case .unverified: return .secondary
        case .unavailable: return GlassTokens.dangerColor
        case .notImplemented: return Color(uiColor: .tertiaryLabel)
        }
    }
}

/// The eleven facts the unified card shows for one feature (task
/// book §5). Built by `FeatureCardDetailBuilder` from the catalog
/// item, its preset entry and — for presets — the live
/// compatibility status when the device has been read. Every field
/// is either data from those sources or an explicit "unknown":
/// nothing is guessed.
struct FeatureCardDetail: Equatable, Sendable {
    /// The catalog id (preset feature id or page id).
    let itemID: String
    /// 1. Feature name.
    let name: String
    /// 2. One-line purpose (the catalog description).
    let purpose: String
    /// 3. What it can actually do: the concrete key, slot or file
    ///    a preset changes, or the concrete effect of a page.
    let changes: String
    /// 4. Device requirements (the preset scope note, or the page's
    ///    requirement).
    let deviceRequirements: String
    /// 5. System requirements (the preset minimum system, or the
    ///    app requirement for pages).
    let systemRequirements: String
    /// 6. Whether it truly supports modification.
    let modifiesSystem: Bool
    /// 7. Whether it is only a preview (and export).
    let previewOnly: Bool
    /// 8. Whether it needs a restart. `nil` means unknown from
    ///    static data: the live staged state says so when it
    ///    applies, and the card says "Unknown" instead of guessing.
    let needsRestart: Bool?
    /// 9. Risk level. `nil` for pages: pages carry no preset risk
    ///    ranking, and the card says the risk is unrated instead of
    ///    inventing one.
    let riskLevel: CapabilityRiskLevel?
    /// The specific risk mechanism behind `riskLevel`, for presets
    /// (the entry's risk reason — the mechanism, not a generic
    /// warning). `nil` for pages.
    let riskReason: String?
    /// 10. How to recover (the preset restore method, or the page's
    ///     restore path).
    let recovery: String
    /// 11. Current verification status, plus the note behind it.
    let status: FeatureAvailabilityStatus
    let statusNote: String?
    /// 12. The capability annotation (item 9): availability,
    /// prerequisites and recommendation, resolved by
    /// `FeatureCapabilityAnnotationResolver` from the caller's
    /// real signals. With no signals it is the honest
    /// undetermined/static annotation — never a guessed verdict.
    let capabilityAnnotation: FeatureCapabilityAnnotation
}

/// Builds unified card details. Pure functions over the catalog,
/// the preset entries and the compatibility resolver's output, so
/// every rule here is unit-testable without a device.
enum FeatureCardDetailBuilder {
    /// Pages that only preview or export: they never write to the
    /// system, Wallet, the Lock Screen or another app's container.
    /// The list is grounded in each page's own subtitle, which
    /// already states the limit — a page joins this set only when
    /// its subtitle says so.
    static let previewOnlyPageIDs: Set<String> = [
        "page.wallpaperStudio",
        "page.camloMorph", "page.camloParallax", "page.camloCutout",
        "page.camloParticles", "page.camloVideo", "page.camloDayNight",
        "page.camloPreview", "page.camloInstalled", "page.camloXray",
    ]

    /// A tool that writes shared preferences is not a read-only preview.
    /// Keep all known preference pages in both sets via their shared model.
    private static let preferenceIDs = Set(FeatureCatalogItem.PreferencePage.allCases.map(\.rawValue))
    static let systemWritingPageIDs: Set<String> = Set([
        "page.brightnessWrite", "page.dvtLocation",
        "page.facetStatusBar", "page.facetIconTheme", "page.facetBadges",
        "page.facetWalletCard", "page.facetRespring", "page.facetBackups",
        "page.appGlass", "page.liquidGlassCustom",
        // The splash lock writes other apps' cache folders and
        // PosterBoard writes the system wallpaper library: both
        // are writing pages, whatever their channel state is on
        // a given build (their annotations carry the sentinel
        // verdict; the classification only states the write).
        "page.adLock", "page.posterBoard",
        // Standalone 5G rebinds carrier bundles, Stage
        // Manager writes the seven-key iPad-mode set, and
        // Watch pairing writes watch-facing keys: all three
        // are writing pages, but their cards were classified
        // read-only, so the directory promised a preview
        // while the page performs writes.
        "page.carrier5G", "page.stageManager", "page.watchPairing",
    ]).union(preferenceIDs)

    /// Device prerequisites are distinct from preset compatibility.
    static let needsDeviceConditionPageIDs: Set<String> = Set([
        "page.dvtLocation",
        // Facet optional module: needs the token access channel,
        // which a future iOS update can patch away.
        "page.facetStatusBar", "page.facetIconTheme", "page.facetBadges",
        "page.facetWalletCard", "page.facetRespring", "page.facetBackups",
        "page.appGlass", "page.liquidGlassCustom", "page.duoAdaptation",
        // The key catalogs read preference domains through the
        // same token channel; without the device-condition
        // treatment their cards claimed "available" while the
        // page itself could render empty.
        "page.keyCatalog", "page.keyCatalogSettingsPhone",
        // Carrier 5G and Watch pairing depend on live device
        // conditions (carrier bundles present on this device,
        // a paired watch) — same treatment as the Facet pages.
        "page.carrier5G", "page.watchPairing",
    ]).union(preferenceIDs)

    /// The detail for one catalog item. `entry` is the preset
    /// entry for preset items, `nil` for pages. `status` is the
    /// live compatibility detail when the device has been read,
    /// `nil` otherwise; `deviceRead` says whether the device has
    /// been read at all (a preset with no status on a read device
    /// is a group or the model-number entry, both usable — not
    /// unverified).
    static func detail(
        for item: FeatureCatalogItem,
        entry: PresetEntry?,
        status: CompatibilityStatusDetail?,
        deviceRead: Bool,
        signals: FeatureCapabilitySignals = .empty
    ) -> FeatureCardDetail {
        if item.kind == .preset, let entry {
            return presetDetail(for: item, entry: entry, status: status, deviceRead: deviceRead, signals: signals)
        }
        return pageDetail(for: item, signals: signals)
    }

    // MARK: - Presets

    private static func presetDetail(
        for item: FeatureCatalogItem,
        entry: PresetEntry,
        status: CompatibilityStatusDetail?,
        deviceRead: Bool,
        signals: FeatureCapabilitySignals = .empty
    ) -> FeatureCardDetail {
        let availability = presetStatus(
            for: item, status: status, deviceRead: deviceRead)
        return FeatureCardDetail(
            itemID: item.id,
            name: item.chineseName,
            purpose: item.chineseDescription,
            changes: entry.underlyingKeyOrSlot,
            deviceRequirements: entry.scopeNote,
            systemRequirements: entry.minSystem.label,
            modifiesSystem: true,
            previewOnly: false,
            needsRestart: nil,
            riskLevel: entry.riskLevel,
            riskReason: entry.riskReason,
            recovery: entry.restoreMethod,
            status: availability.status,
            statusNote: availability.note,
            capabilityAnnotation: FeatureCapabilityAnnotationResolver.annotation(
                featureID: item.id, signals: signals))
    }

    /// The preset's availability. The live compatibility status
    /// wins when there is one; without one, a read device means
    /// the feature is usable (groups and the model-number entry
    /// have no single status), and an unread device means
    /// unverified. A caution capability that is otherwise usable
    /// is experimental — the same rule the preset rows already
    /// show with the caution triangle.
    private static func presetStatus(
        for item: FeatureCatalogItem,
        status: CompatibilityStatusDetail?,
        deviceRead: Bool
    ) -> (status: FeatureAvailabilityStatus, note: String?) {
        guard let status else {
            if deviceRead {
                return (.available, nil)
            }
            return (.unverified, L("Device not read yet"))
        }
        switch status.status {
        case .nativeSupported:
            return (.available, L("Already supported on this device — no change needed."))
        case .modifiable, .enabled, .staged:
            return experimentalIfCaution(item, note: status.reason)
        case .needsRestart:
            return experimentalIfCaution(item, note: L("Needs restart"))
        case .unverified, .readFailed:
            return (.unverified, status.reason)
        case .unsupported:
            return (.unavailable, status.reason)
        }
    }

    private static func experimentalIfCaution(
        _ item: FeatureCatalogItem, note: String?
    ) -> (status: FeatureAvailabilityStatus, note: String?) {
        let caution = Capability.all.first { $0.id == item.id }?.caution ?? false
        return (caution ? .experimental : .available, note)
    }

    // MARK: - Pages

    private static func pageDetail(for item: FeatureCatalogItem,
                                   signals: FeatureCapabilitySignals = .empty) -> FeatureCardDetail {
        let previewOnly = previewOnlyPageIDs.contains(item.id)
        let modifiesSystem = systemWritingPageIDs.contains(item.id)
        let status: FeatureAvailabilityStatus
        if needsDeviceConditionPageIDs.contains(item.id) {
            status = .needsDeviceCondition
        } else if previewOnly {
            status = .previewOnly
        } else {
            status = .available
        }
        return FeatureCardDetail(
            itemID: item.id,
            name: item.chineseName,
            purpose: item.chineseDescription,
            changes: pageChanges(for: item, previewOnly: previewOnly, modifiesSystem: modifiesSystem),
            deviceRequirements: pageDeviceRequirements(for: item),
            systemRequirements: "iOS 26",
            modifiesSystem: modifiesSystem,
            previewOnly: previewOnly,
            needsRestart: pageNeedsRestart(for: item),
            riskLevel: nil,
            riskReason: nil,
            recovery: pageRecovery(for: item, previewOnly: previewOnly, modifiesSystem: modifiesSystem),
            status: status,
            statusNote: pageStatusNote(for: item, status: status),
            capabilityAnnotation: FeatureCapabilityAnnotationResolver.annotation(
                featureID: item.id, signals: signals,
                staticNote: item.chineseDescription))
    }

    /// What a page actually changes: its own write target for the
    /// writing pages, "preview and export only" for preview pages,
    /// "read-only" for the rest. No page claims a write it does
    /// not have.
    private static func pageChanges(
        for item: FeatureCatalogItem, previewOnly: Bool, modifiesSystem: Bool
    ) -> String {
        if item.id == "page.launchArtwork" {
            return AL("Stores the applied preview in Aurora.")
        }
        if previewOnly {
            return L("Preview and export only — nothing is changed.")
        }
        if let page = item.preferencePage { return page.changes }
        if modifiesSystem {
            switch item.id {
            case "page.brightnessWrite":
                return L("屏幕亮度写入")
            case "page.launchArtwork":
                return L("App Launch Images")
            case "page.dvtLocation":
                return L("dvt.page.title")
            case "page.facetStatusBar":
                return L("Status bar override file")
            case "page.facetIconTheme":
                return L("Home Screen icons and layout")
            case "page.facetBadges":
                return L("App badge values")
            case "page.facetWalletCard":
                return L("Wallet card artwork files")
            case "page.facetRespring":
                return L("Reloads the Home Screen process")
            case "page.facetBackups":
                return L("Restores the four personalization backups")
            case "page.appGlass":
                return L("WeChat/QQ local experiment switch")
            case "page.liquidGlassCustom":
                return LilaCopy.localized("全局偏好域液态玻璃键", "Liquid Glass keys in the global preference domain")
            case "page.adLock":
                return LilaCopy.localized("其他应用的开屏广告缓存文件夹（锁定与恢复）", "Other apps' splash-ad cache folders (lock and restore)")
            case "page.posterBoard":
                return LilaCopy.localized("系统锁屏壁纸库", "The system Lock Screen wallpaper library")
            case "page.carrier5G":
                return LilaCopy.localized("每张卡的运营商包绑定（独立 5G / VoNR）", "Each SIM slot's carrier bundle binding (Standalone 5G / VoNR)")
            case "page.stageManager":
                return LilaCopy.localized("iPad 模式七键与设备类别标记（台前调度）", "The iPad-mode seven keys and device-class marker (Stage Manager)")
            case "page.watchPairing":
                return LilaCopy.localized("手表配对相关的手表端键值", "Watch-side keys for Watch pairing")
            default:
                return L("Preview and export only — nothing is changed.")
            }
        }
        return L("Read-only — nothing is changed.")
    }

    /// Report the prerequisite of the actual page, not another tool's.
    private static func pageDeviceRequirements(for item: FeatureCatalogItem) -> String {
        if let page = item.preferencePage { return page.requirement }
        if item.id == "page.dvtLocation" {
            return L("dvt.catalog.subtitle")
        }
        if item.id.hasPrefix("page.facet") || item.id == "page.appGlass" || item.id == "page.liquidGlassCustom" || item.id == "page.duoAdaptation" {
            return L("Needs the token access channel; if this iOS version has patched it, the page explains why it is unavailable.")
        }
        if item.id == "page.carrier5G" {
            return LilaCopy.localized("需要设备里存在可换绑的运营商包；写入通道不可用时页面会说明。", "Needs carrier bundles present on this device to rebind to; the page explains when the write channel is unavailable.")
        }
        if item.id == "page.watchPairing" {
            return LilaCopy.localized("需要已配对的 Apple Watch 与手表端助手就绪；未就绪时页面会说明。", "Needs a paired Apple Watch with the watch-side helper ready; the page explains when it is not.")
        }
        return L("None")
    }

    /// Return nil only when the page has no static restart answer.
    private static func pageNeedsRestart(for item: FeatureCatalogItem) -> Bool? {
        if item.preferencePage != nil { return true }
        switch item.id {
        case "page.brightnessWrite", "page.dvtLocation", "page.launchArtwork", "page.facetRespring", "page.duoAdaptation":
            return false
        case "page.carrier5G", "page.stageManager":
            return true
        default:
            return nil
        }
    }

    /// How to recover a page's effect: nothing to recover for
    /// preview/read-only pages; the Backups page for real writes;
    /// stopping the simulation for DVT; the original for the local
    /// plist workspace (its subtitle already promises that).
    private static func pageRecovery(
        for item: FeatureCatalogItem, previewOnly: Bool, modifiesSystem: Bool
    ) -> String {
        if let page = item.preferencePage { return page.recovery }
        if previewOnly {
            return L("No recovery needed")
        }
        switch item.id {
        case "page.dvtLocation":
            return L("Stop the simulation on the DVT page.")
        case "page.launchArtwork":
            return AL("Restore Local Preview")
        case "page.plistWorkspace":
            return L("Restore Original")
        case "page.facetStatusBar", "page.facetIconTheme", "page.facetBadges", "page.facetWalletCard":
            return L("Restore from Personalization Backups, or the restore button on the tool page.")
        case "page.appGlass":
            return L("Use Restore on the tool page to put the original switch state back.")
        case "page.adLock":
            return LilaCopy.localized("在开屏锁页内点恢复（单个或全部）即可还原被锁的缓存文件夹。", "Restore (single or all) on the Splash Lock page puts the locked cache folders back.")
        case "page.posterBoard":
            return LilaCopy.localized("在系统壁纸库页内移除装入的壁纸即可恢复。", "Remove the installed wallpapers on the PosterBoard page to restore.")
        case "page.liquidGlassCustom":
            return LilaCopy.localized("在本页关掉开关或点「重置全部」，恢复写入前原值后重启。", "Turn switches off or Reset All on the tool page to restore pre-write originals, then reboot.")
        case "page.duoAdaptation":
            return LilaCopy.localized("点应用名称查看恢复原设置指南，并核对旧版记录。", "Tap an app for recovery steps and a comparison with its prior record.")
        case "page.carrier5G":
            return LilaCopy.localized("在本页恢复原绑定（原绑定永久备份）后重启。", "Restore the original binding on this page (kept as a permanent backup), then reboot.")
        case "page.stageManager":
            return LilaCopy.localized("在本页关闭 iPad 模式（写前原值已备份）后重启。", "Turn iPad mode off on this page (pre-write values are backed up), then reboot.")
        case "page.watchPairing":
            return LilaCopy.localized("在本页恢复配对键的原值。", "Restore the pairing keys' original values on this page.")
        case "page.facetRespring":
            return L("No recovery needed")
        default:
            if modifiesSystem {
                return L("Restore from the Backups page.")
            }
            return L("No recovery needed")
        }
    }

    private static func pageStatusNote(
        for item: FeatureCatalogItem, status: FeatureAvailabilityStatus
    ) -> String? {
        switch status {
        case .needsDeviceCondition:
            if let page = item.preferencePage { return page.requirement }
            if item.id.hasPrefix("page.facet") || item.id == "page.appGlass" || item.id == "page.liquidGlassCustom" || item.id == "page.duoAdaptation" {
                return L("Needs the token access channel; if this iOS version has patched it, the page explains why it is unavailable.")
            }
            return L("dvt.catalog.subtitle")
        case .previewOnly:
            return item.chineseDescription
        default:
            if item.id == "page.launchArtwork" {
                return AL("iOS does not allow Aurora to read or change another app’s launch screen.")
            }
            return nil
        }
    }
}
