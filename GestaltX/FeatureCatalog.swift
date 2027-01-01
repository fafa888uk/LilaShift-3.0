// SPDX-License-Identifier: GPL-3.0-only
// Feature Catalog (Phase D + E) — ONE unified data source that backs
// the home sections, the preset pages and search.
//
// The catalog does not duplicate the preset database: every preset
// item is a view of a `PresetEntry` from `PresetCatalog` (46 entries),
// mapped onto one of the eleven feature categories below. Page items
// are the fifty non-preset destinations (diagnostics pages,
// backups, modified values, personalization, launch artwork) that
// have no `PresetEntry` of their own. Together they are the whole
// browsable surface of the app: 96 items, each with a Simplified
// Chinese name and description.
//
// The eleven categories are the task's list, in the task's order
// (used for the category filter and the home sections). The sort
// order for `.byCategory` is a different, deliberately preserved
// scale — see `categorySortRank` — so preset-only ordering stays
// identical to `PersonalizationCenter.sortedEntries` (see the
// equivalence test in FeatureCatalogTests).
//
// This layer never stages, writes, or reads the MobileGestalt cache.
// It only organizes what already exists. Unknown stays unknown:
// a page item never claims a device state, and a preset item's
// eligibility comes from the caller's device report, never from
// this file.
import Foundation

// MARK: - Categories

/// The eleven feature categories, in display order. `title` and
/// `subtitle` reuse existing localized strings wherever one already
/// says the same thing, so no duplicate keys were added for them.
enum FeatureCatalogCategory: String, CaseIterable, Identifiable, Sendable {
    // Display order (design plan 3.2): the enjoyable, visual
    // categories first, diagnostics and advanced tools last.
    // This declaration order drives the category filter, the
    // grouped search headers and the home sections; the separate
    // `.byCategory` rank scale (`categorySortRank`) is untouched.
    case personalization
    case launchArtwork
    case screenLock
    case systemSettings
    case smartUnlock
    case appleIntelligence
    case esimRegion
    case backupRestore
    case modifiedRecords
    case deviceDiagnostics
    case advancedTools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartUnlock: return L("Smart Unlock")
        case .appleIntelligence: return L("Apple Intelligence")
        case .esimRegion: return L("China eSIM Unlock")
        case .screenLock: return L("Screen & Lock Screen")
        case .systemSettings: return L("System Settings")
        case .personalization: return L("Personalization")
        case .launchArtwork: return L("App Launch Images")
        case .deviceDiagnostics: return L("Diagnostics")
        case .modifiedRecords: return L("Modified Records")
        case .backupRestore: return L("Backup & Restore")
        case .advancedTools: return L("Advanced Tools")
        }
    }

    var subtitle: String {
        switch self {
        case .smartUnlock:
            return L("Set up eSIM, region code and Apple Intelligence in one tap.")
        case .appleIntelligence:
            return L("Check device compatibility and set up intelligent features with ease")
        case .esimRegion:
            return L("Check device support and explore more ways to use eSIM")
        case .screenLock:
            return L("Lock screen display, screen brightness and display effects.")
        case .systemSettings:
            return L("Charging, buttons and device identity")
        case .personalization:
            return L("Custom presets, catalog sort and Tools page cards — saved on this device only.")
        case .launchArtwork:
            return L("Wallpapers, Lock Screen text and app launch images.")
        case .deviceDiagnostics:
            return L("Battery, app cache, connection status and the operation log — read-only.")
        case .modifiedRecords:
            return L("Fields whose current value differs from the recorded original.")
        case .backupRestore:
            return L("Backups appear here before each write. You can also make one anytime.")
        case .advancedTools:
            return L("Internal features and research settings")
        }
    }

    var symbol: String {
        switch self {
        case .smartUnlock: return "lock.open.fill"
        case .appleIntelligence: return "sparkles"
        case .esimRegion: return "simcard.fill"
        case .screenLock: return "iphone"
        case .systemSettings: return "gearshape"
        case .personalization: return "paintpalette"
        case .launchArtwork: return "photo"
        case .deviceDiagnostics: return "stethoscope"
        case .modifiedRecords: return "list.bullet"
        case .backupRestore: return "clock.arrow.circlepath"
        case .advancedTools: return "wrench.and.screwdriver"
        }
    }

    /// The `.byCategory` rank of a PAGE item in this category. Page
    /// items have no `PresetCategory`, so they sit between the
    /// preset categories on a fractional scale: after iPad (5) and
    /// before Advanced (6). Preset items never use this — their
    /// rank is their entry's `PresetCategory` index, which keeps
    /// preset-only `.byCategory` order identical to
    /// `PersonalizationCenter.sortedEntries`. Categories with no
    /// page items return 0 (unused). The one exception is
    /// `.advancedTools`: its presets already sit at rank 6, so its
    /// page sits just after them at 6.1 (before group, 7) instead
    /// of at 0, which would sort it before every preset.
    var pageSortRank: Double {
        switch self {
        case .personalization: return 5.5
        case .launchArtwork: return 5.6
        case .deviceDiagnostics: return 5.7
        case .modifiedRecords: return 5.8
        case .backupRestore: return 5.9
        case .advancedTools: return 6.1
        case .smartUnlock, .appleIntelligence, .esimRegion,
             .screenLock, .systemSettings:
            return 0
        }
    }
}

// MARK: - Item

/// One browsable item: either a preset (a view of a `PresetEntry`)
/// or a page (a non-preset destination). `categorySortRank` is the
/// `.byCategory` sort key: for presets the entry's `PresetCategory`
/// index, for pages the category's `pageSortRank`.
struct FeatureCatalogItem: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case preset
        case page
    }

    let id: String
    let kind: Kind
    let category: FeatureCatalogCategory
    /// Chinese name (preset entries) or localized title (pages).
    let chineseName: String
    let englishTitle: String
    /// Chinese description (preset entries) or localized subtitle.
    let chineseDescription: String
    /// Preset risk level; `nil` for pages, which carry no risk.
    let riskLevel: CapabilityRiskLevel?
    /// The dashboard page this item lives on. Preset items expand
    /// inline in the catalog browser; the destination is the page
    /// where the feature itself can be staged.
    let destination: DashboardV3Destination
    let symbol: String
    let categorySortRank: Double

    private static let searchLocale = Locale(identifier: "en_US_POSIX")

    static func searchKey(_ query: String) -> String {
        if query.isEmpty { return "" }
        return query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: searchLocale)
            .lowercased()
    }

    var presetSearchTerms: [String] {
        [id, chineseName, englishTitle].map(FeatureCatalogItem.searchKey)
    }

    /// Shared by directory summaries, detail cards and the preference pages.
    /// Tab placement does not determine whether a tool writes to the device.
    enum PreferencePage: String, CaseIterable, Sendable {
        case system = "page.systemAdjust"
        case camera = "page.funCameraPro"
        case hud = "page.funMetalHUD"
        case clock = "page.funClockFreeze"

        var changes: String {
            switch self {
            case .system:
                return LilaCopy.localized("写入状态栏构建号、时钟秒针及壁纸视差三项系统偏好，写入后回读校验。",
                                          "Writes the build number, clock hand and parallax preferences, verified by read-back.")
            case .camera:
                return LilaCopy.localized("写入相机偏好（直方图、长焦画中画等）。实际显示取决于机型和系统版本。",
                                          "Writes Camera preferences such as histogram and telephoto picture-in-picture. Results depend on the device and OS.")
            case .hud:
                return LilaCopy.localized("写入 Metal 性能浮层偏好，仅在使用 Metal 的应用中显示。",
                                          "Writes the performance overlay preference for Metal apps.")
            case .clock:
                return LilaCopy.localized("写入时钟图标秒针的全局偏好。",
                                          "Writes the global Clock icon second-hand preference.")
            }
        }

        var requirement: String {
            LilaCopy.localized("需要 令牌通道。", "Requires the token access channel.")
        }

        var recovery: String {
            LilaCopy.localized("在原页面点「还原原始状态」，恢复已备份的值后重启设备。",
                               "Use Restore original state on the original page, then reboot the device.")
        }

        var summary: String {
            [changes, requirement, LilaCopy.localized(
                "写入前备份，写入后回读校验，可在本页还原。重启设备生效。",
                "Backed up before writing, verified by read-back and restorable here. Reboot to apply.")]
                .joined(separator: " ")
        }
    }

    var preferencePage: PreferencePage? { PreferencePage(rawValue: id) }

    /// The preset feature id, for preset items; `nil` for pages.
    var presetFeatureID: String? { kind == .preset ? id : nil }
}

// MARK: - Catalog

/// The unified catalog includes preset items and explicit pages.
/// Built from `PresetCatalog.all` plus the explicit page table, so
/// a preset added to the catalog appears here with no extra edit,
/// and a preset dropped there disappears here (the count test fails
/// loudly if the totals drift).
enum FeatureCatalog {
    /// All items: presets first in catalog order, then pages in
    /// category order. The order here is the input order for the
    /// stable sorts — it is not itself a display order.
    // Language-keyed cache: item names/descriptions are localized at
    // build time, so a manual language switch must rebuild them
    // instead of serving the launch language until restart.
    private static let cacheLock = NSLock()
    private static var cachedLanguage: String?
    private static var cachedAll: [FeatureCatalogItem] = []
    private static var cachedByID: [String: FeatureCatalogItem] = [:]
    private static var cachedPresets: [FeatureCatalogItem] = []
    private static var cachedPages: [FeatureCatalogItem] = []

    private static func refreshCacheIfNeeded() {
        let language = LilaLanguage.selected
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard cachedLanguage != language else { return }
        cachedPresets = PresetCatalog.all.map { item(for: $0) }
        cachedPages = buildPageItems()
        cachedAll = cachedPresets + cachedPages
        cachedByID = Dictionary(cachedAll.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cachedLanguage = language
    }

    static func lookup(_ id: String) -> FeatureCatalogItem? {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cachedByID[id]
    }

    static var allItems: [FeatureCatalogItem] {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cachedAll
    }

    static var presetItems: [FeatureCatalogItem] {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cachedPresets
    }

    /// Every catalog id, for validating stored custom orders,
    /// hidden ids and recent-use lists.
    static let knownIDs: Set<String> = Set(allItems.map(\.id))

    /// The category of one preset entry. Feature id wins over the
    /// entry's `PresetCategory`: eSIM, region code and WAPI are
    /// eSIM & region even though the catalog files them under
    /// device/intelligence, the four groups map to their own
    /// categories, and the model-number virtual entry is an
    /// advanced tool, not an intelligence feature.
    static func category(for entry: PresetEntry) -> FeatureCatalogCategory {
        if entry.kind == .group {
            switch entry.featureID {
            case "preset.oneTap": return .smartUnlock
            case "preset.aiOnly": return .appleIntelligence
            case "preset.siriAIMode": return .appleIntelligence
            case "preset.esimRegion": return .esimRegion
            default: return .smartUnlock
            }
        }
        switch entry.featureID {
        case FeatureEligibilityEvaluator.esimFeatureID,
             FeatureEligibilityEvaluator.regionCodeFeatureID,
             FeatureEligibilityEvaluator.wapiFeatureID:
            return .esimRegion
        case "modelNumber":
            return .advancedTools
        default:
            break
        }
        if ChinaUnlock.aiCapabilityIDs.contains(entry.featureID) {
            return .appleIntelligence
        }
        switch entry.category {
        case .intelligence: return .appleIntelligence
        case .display: return .screenLock
        case .device, .ipad: return .systemSettings
        case .advanced: return .advancedTools
        case .esim, .region: return .esimRegion
        case .group: return .smartUnlock
        }
    }

    /// The dashboard page where a preset can be staged. Each of
    /// the four one-tap family groups has its own page (Stage 14):
    /// one-tap on `.unlock`, AI-only on `.aiOnly`, Siri AI Mode on
    /// `.siriAIMode`, eSIM & region on `.esimRegion`. Individual AI
    /// capabilities stage on the AI page (Siri AI Mode on its own
    /// page); eSIM / region / WAPI on the eSIM page. Backup &
    /// restore presets stage on `.restore`, diagnostics on
    /// `.diagnostics`, and the rest on the tools page (`.advanced`),
    /// where their ToolGroup lives — see
    /// `ToolGroup.init(for: FeatureCatalogCategory)`, which must
    /// agree with this mapping: a category with a tool group always
    /// stages on `.advanced`, and a category without one stages on
    /// its own page (for `.systemSettings` that is still the tools
    /// page, since its presets live across three groups there).
    /// The group feature id wins over the category, so
    /// a group never lands on another group's page.
    static func destination(for entry: PresetEntry) -> DashboardV3Destination {
        switch entry.featureID {
        case "preset.oneTap": return .unlock
        case "preset.aiOnly": return .aiOnly
        case "preset.siriAIMode": return .siriAIMode
        case "preset.esimRegion": return .esimRegion
        default: break
        }
        let category = category(for: entry)
        // Categories with a Tools-page group stage on the tools
        // page — this is the single mapping, shared with
        // `ToolGroup.init(for:)` (see the agreement test in
        // ToolGroupMappingTests). The rest stage on their own page.
        if ToolGroup(for: category) != nil { return .advanced }
        switch category {
        case .smartUnlock: return .unlock
        case .appleIntelligence:
            return entry.featureID == "siriAIMode" ? .siriAIMode : .aiOnly
        case .esimRegion: return .esimRegion
        case .deviceDiagnostics: return .diagnostics
        case .modifiedRecords: return .unlock
        case .backupRestore: return .restore
        case .screenLock, .systemSettings, .personalization,
             .launchArtwork, .advancedTools:
            // Unreachable: every one of these has a tool group
            // (see the check above). Kept for exhaustiveness.
            return .advanced
        }
    }

    private static func item(for entry: PresetEntry) -> FeatureCatalogItem {
        let rank = Double(PresetCategory.allCases.firstIndex(of: entry.category)
                            ?? PresetCategory.allCases.count)
        // `chineseName`/`chineseDescription` stay the Chinese
        // source data, exactly as on `PresetEntry`: search matches
        // Chinese queries in every UI language, and name/frequency
        // ordering must agree with the catalog card
        // (`PersonalizationCenter.sortedEntries`), which sorts by
        // `entry.chineseName`. Localizing these fields to the
        // English title broke both in English locales (and made
        // the row show the English title twice). Display already
        // pairs the Chinese name with `englishTitle` underneath,
        // the same as the preset catalog rows.
        return FeatureCatalogItem(
            id: entry.featureID,
            kind: .preset,
            category: category(for: entry),
            chineseName: entry.chineseName,
            englishTitle: entry.englishTitle,
            chineseDescription: entry.chineseDescription,
            riskLevel: entry.riskLevel,
            destination: destination(for: entry),
            symbol: category(for: entry).symbol,
            categorySortRank: rank)
    }

    /// The fifty page items. Each reuses the localized title and
    /// subtitle of the card or page it points at — no new strings,
    /// no invented descriptions.
    ///
    /// Built fresh on every access instead of served from the
    /// language-keyed cache above: `page(...)` resolves its strings
    /// through `L`/`AL` at build time, so a manual language switch
    /// takes effect immediately with no cache to invalidate. The
    /// only production caller is the registry's own language-keyed
    /// cache refresh, so the rebuild cost is paid once per language
    /// change, not per render. Keeping this slice free of the cache
    /// members also keeps it self-contained for the presentation
    /// test staging, which extracts `pageItems` + `buildPageItems`
    /// without `PresetCatalog` or the cache state.
    static var pageItems: [FeatureCatalogItem] {
        buildPageItems()
    }

    private static func buildPageItems() -> [FeatureCatalogItem] { [
        page(id: "page.lilaIntelligence", category: .deviceDiagnostics,
             title: "Lila Intelligence",
             subtitle: "Personalized recommendations for this device, generated locally from real readings.",
             destination: .diagnostics, symbol: "brain"),
        page(id: "page.safePatch", category: .deviceDiagnostics,
             title: "SafePatch Simulator",
             subtitle: "See what a change would do before you enable it. Simulation only — nothing is written.",
             destination: .diagnostics, symbol: "shield.checkered"),
        page(id: "page.healthScore", category: .deviceDiagnostics,
             title: "System Health Score",
             subtitle: "Cache, compatibility, backup and modification risk, from real readings only.",
             destination: .diagnostics, symbol: "heart.text.square"),
        page(id: "page.dependencyAnalyzer", category: .deviceDiagnostics,
             title: "Dependency Analyzer",
             subtitle: "Dependencies, conflicts and duplicates for a proposal, before you stage it.",
             destination: .diagnostics, symbol: "point.3.connected.trianglepath.dotted"),
        page(id: "page.deviceFingerprint", category: .deviceDiagnostics,
             title: "Device Capability Fingerprint",
             subtitle: "This device's real capabilities and build, recorded locally with a SHA-256 digest.",
             destination: .diagnostics, symbol: "cpu"),
        page(id: "page.acceptance", category: .deviceDiagnostics,
             title: "Post-Modification Acceptance",
             subtitle: "Re-read the device after a restart and check what actually stuck.",
             destination: .diagnostics, symbol: "checkmark.seal"),
        page(id: "page.faultDiagnosis", category: .deviceDiagnostics,
             title: "Smart Fault Diagnosis",
             subtitle: "What went wrong, why, and what to try — from real readings only.",
             destination: .diagnostics, symbol: "stethoscope"),
        page(id: "page.diagnosticsExpansion", category: .deviceDiagnostics,
             title: "Diagnostics Expansion",
             subtitle: "Battery, app cache, connection status and the operation log — read-only.",
             destination: .diagnostics, symbol: "waveform.path.ecg"),
        page(id: "page.accessProbe", category: .deviceDiagnostics,
             title: "Access Probe",
             subtitle: "One tap runs a real access attempt and reports every channel: signing, route, token layer, App Groups and the cache read. Results land in the session log.",
             destination: .diagnostics, symbol: "stethoscope"),
        // Wave 1 wiring (LilaShift 5.0.0): one page per Wave 1 view.
        // Titles and subtitles come from the Wave 1 registration
        // files (W1/W2/W3/W5/W6): each subtitle states only what
        // the page really contains. W4 adds no page: it extends
        // the MG field editor search, so it has no destination.
        page(id: "page.deviceDiagnostics", category: .deviceDiagnostics,
             title: "Device Diagnostics",
             subtitle: "Check the display, biometric hardware, power mode and free storage.",
             destination: .diagnostics, symbol: "iphone"),
        page(id: "page.structuredLog", category: .deviceDiagnostics,
             title: "Structured Log",
             subtitle: "Filter activity from this session and export the visible entries.",
             destination: .diagnostics, symbol: "text.alignleft"),
        page(id: "page.ipaAudit", category: .deviceDiagnostics,
             title: "IPA Review",
             subtitle: "Review metadata for a file you choose. The app does not install or run it.",
             destination: .diagnostics, symbol: "shield"),
        page(id: "page.networkProbe", category: .deviceDiagnostics,
             title: "Network Diagnostics",
             subtitle: "Check the network in one tap and pinpoint connection issues",
             destination: .diagnostics, symbol: "network"),
        // Wave 2 W7 AppleLens iOS subset (LilaShift 5.0.0): three
        // pages for one card (`W7AppleLensCard`). The merged
        // `page.intelligenceReport` is a different feature (the
        // offline Apple Intelligence report counter) and is not
        // duplicated here. All three point at `.diagnostics`, where
        // the card is hosted at the end of the page.
        page(id: "page.reportLens", category: .deviceDiagnostics,
             title: "Report Reader",
             subtitle: "Summarize a selected JSON or IPS report on this device. The original stays private.",
             destination: .diagnostics, symbol: "doc.text.magnifyingglass"),
        page(id: "page.faultTranslator", category: .deviceDiagnostics,
             title: "Diagnostic Summary",
             subtitle: "Read a plain-language explanation of recognized messages in a pasted log.",
             destination: .diagnostics, symbol: "text.badge.checkmark"),
        page(id: "page.egressProbe", category: .deviceDiagnostics,
             title: "Network Endpoint Checks",
             subtitle: "View the results of your connection checks for network egress, QUIC and TLS.",
             destination: .diagnostics, symbol: "network.badge.shield.half.filled"),
        page(id: "page.restoreIntelligence", category: .backupRestore,
             title: "Restore Intelligence",
             subtitle: "Modification timeline and precise restore, from trusted records only.",
             destination: .restore, symbol: "clock.arrow.circlepath"),
        page(id: "page.backups", category: .backupRestore,
             title: "Backups",
             subtitle: "Backups appear here before each write. You can also make one anytime.",
             destination: .restore, symbol: "externaldrive"),
        page(id: "page.modifiedValues", category: .modifiedRecords,
             title: "Modified Values",
             subtitle: "Fields whose current value differs from the recorded original.",
             destination: .unlock, symbol: "list.bullet"),
        page(id: "page.personalization", category: .personalization,
             title: "System Personalization",
             subtitle: "Customize the system look and experience",
             destination: .presets, symbol: "paintpalette"),
        page(id: "page.launchArtwork", category: .launchArtwork,
             title: "App Launch Images",
             subtitle: "Customize the first screen when an app opens",
             destination: .advanced, symbol: "photo"),
        page(id: "page.fileBrowser", category: .advancedTools,
             title: "File Browser",
             subtitle: "Browse files and review selected folders. Storage figures are for reference only.",
             destination: .advanced, symbol: "folder"),
        // Line F2: one data-driven page renders every preference-key
        // batch (software update, Photos, Settings, Phone, Developer
        // and the remaining system groups); writes go through
        // PlistStore with per-key backup and read-back display.
        page(id: "page.keyCatalog", category: .advancedTools,
             title: "Preference Key Catalog",
             subtitle: "Grouped preference-key batches with original-value backup, per-group restore and read-back values on every row. Internal diagnostics groups start collapsed.",
             destination: .advanced, symbol: "list.bullet.rectangle"),
        // Line F2 (S-25): the Settings & Phone hidden-options list
        // is a preset group filter over the same catalog page —
        // no second write path.
        page(id: "page.keyCatalogSettingsPhone", category: .advancedTools,
             title: "Settings & Phone Hidden Options",
             subtitle: "The Settings and Phone key batches from the preference key catalog, as one filtered list.",
             destination: .advanced, symbol: "phone.badge.waveform"),
        // Erosion-CN port (58000061): the write half of the W6
        // splash-ad path table. Sentinel-gated in the page itself:
        // on iOS 27.3 beta 2+ the container channel is blocked and
        // the page says so instead of offering dead actions.
        page(id: "page.adLock", category: .advancedTools,
             title: "Splash Ad Cache Lock",
             subtitle: "Clear and lock other apps' splash-ad cache folders so ad SDKs cannot rebuild them; restore anytime. Needs the container access channel (through iOS 27.3 beta 1); locally cached ads only.",
             destination: .officialTools, symbol: "lock.shield"),
        // Experimental kernel channel (milestone 1): a temporary,
        // session-based kernel read/write channel for
        // iOS 27.0–27.2.1. The window is the only hard gate;
        // recorded device/build pairs are the measured ones and
        // unrecorded pairs open labelled untested. Off by
        // default; the page itself carries the risk gate, the
        // three-state capability verdict and the undo journal.
        page(id: "page.kernelLab", category: .advancedTools,
             title: "Kernel Channel Lab",
             subtitle: "Experimental, temporary kernel session on iOS 27.0–27.2.1; recorded device/build pairs are measured, unrecorded pairs open labelled untested. Off by default and risk-gated; everything it changes ends with the session or a reboot.",
             chineseTitle: "内核实验通道",
             chineseSubtitle: "实验性质的临时内核会话，支持 iOS 27.0–27.2.1；已收录的机型/构建组合有实测记录，未收录的组合可开启但会标注未实测；默认关闭、开启前有风险确认，它做的改动随会话结束或设备重启失效。",
             destination: .officialTools, symbol: "cpu"),
        // Guided eSIM wizard (58000061): the settled A3718
        // flow as a step-by-step flow with a device
        // self-check and capability label up front. Filed under
        // the eSIM category so it sits with the other eSIM
        // entries on Home.
        page(id: "page.esimWizard", category: .esimRegion,
             title: "eSIM Setup Wizard (China 18 Pro Max)",
             subtitle: "Step-by-step card writing for the China-mainland iPhone 18 Pro Max (A3718): self-check first, six guided steps, read-back verification. On iOS 27.3+, availability follows the new channel's actual access result.",
             chineseTitle: "国行 eSIM 写卡向导（18 Pro Max）",
             chineseSubtitle: "国行 iPhone 18 Pro Max（A3718）分步写卡：先自检打标，再六步引导，写完回读校验；iOS 27.3 起以新通道实际访问结果为准。",
             destination: .officialTools, symbol: "simcard.fill"),
        // Standalone 5G (60000016): per-slot carrier bundle
        // rebinding over the Facet access layer. The first
        // backup of each slot is kept permanently as the
        // restore-default original; targets are verified
        // before writing and read back afterwards.
        page(id: "page.carrier5G", category: .systemSettings,
             title: "Standalone 5G",
             subtitle: "Rebind each SIM slot to a carrier bundle already on the device (CMCC, CMHK, CTM, NonPublicNetwork) so the target bundle's own standalone 5G and VoNR switches appear after a restart. Original binding backed up permanently, every write read back and verified.",
             chineseTitle: "独立 5G",
             chineseSubtitle: "把每张卡换绑到设备已有的运营商包（移动、CMHK、CTM、NonPublicNetwork），重启后由目标包自身的配置显示独立 5G 与 VoNR 开关；原绑定永久备份，每次写入回读校验。",
             destination: .officialTools, symbol: "antenna.radiowaves.left.and.right"),
        // Localizable contains the shared translations. Short catalog
        // descriptions added in 5.6 are provided by the Aurora table.
        page(id: "page.brightnessWrite", category: .screenLock,
             title: "屏幕亮度写入",
             subtitle: "Adjust screen brightness and confirm the result. Leaving the app restores the original level.",
             destination: .officialTools, symbol: "sun.max"),
        page(id: "page.intelligenceReport", category: .deviceDiagnostics,
             title: "Apple Intelligence Report",
             subtitle: "Count requests in a selected report without retaining its contents.",
             destination: .officialTools, symbol: "doc.text.magnifyingglass"),
        page(id: "page.resourceMonitor", category: .deviceDiagnostics,
             title: "Resource Monitor",
             subtitle: "See memory use, pressure events and measured traffic for this app.",
             destination: .officialTools, symbol: "waveform.path"),
        // Wave 2 W8 (LilaShift 5.0.0): the real-time charts page
        // on top of the merged resource monitor. One page for the
        // four chart blocks (memory curve, pressure trend,
        // cumulative traffic, app runtime); each block states its
        // scope in its footer. Same destination as resourceMonitor.
        page(id: "page.liveCharts", category: .deviceDiagnostics,
             title: "Resource Charts",
             subtitle: "Track this app’s memory, traffic and runtime in charts.",
             destination: .officialTools, symbol: "chart.line.uptrend.xyaxis"),
        page(id: "page.networkCheck", category: .deviceDiagnostics,
             title: "Public IP Check",
             subtitle: "See the public IP address observed by RIPEstat.",
             destination: .officialTools, symbol: "network"),
        page(id: "page.wallpaperStudio", category: .launchArtwork,
             title: "Wallpaper Studio",
             subtitle: "Combine a background and transparent foreground, preview the layers and export a static PNG.",
             destination: .officialTools, symbol: "photo.stack"),
        // Wave 2 Camlo creation subset (LilaShift 5.0.0, W9 Camlo):
        // nine creation pages from Kianuni/Camlo 1.3.4. All nine
        // live on the official-tools page and only export files;
        // none writes PosterBoard or the system Lock Screen.
        page(id: "page.camloMorph", category: .launchArtwork,
             title: "上滑变身工坊",
             subtitle: "2–3张图合成变身方案，导出静态PNG；不直写锁屏。",
             destination: .officialTools, symbol: "square.stack.3d.up"),
        page(id: "page.camloParallax", category: .launchArtwork,
             title: "裸眼3D视差",
             subtitle: "陀螺仪视差，立体深度25%–100%可调；导出静态PNG。",
             destination: .officialTools, symbol: "move.3d"),
        page(id: "page.camloCutout", category: .launchArtwork,
             title: "AI 抠图破框",
             subtitle: "端侧Vision抠出主体，透明PNG可作视差前景。",
             destination: .officialTools, symbol: "person.crop.circle"),
        page(id: "page.camloParticles", category: .launchArtwork,
             title: "粒子流光",
             subtitle: "8款粒子流光，熄屏自动休眠；渲染为静态PNG。",
             destination: .officialTools, symbol: "sparkles"),
        page(id: "page.camloVideo", category: .launchArtwork,
             title: "视频海报帧导出",
             subtitle: "按12/18/24FPS与150帧预算规划，导出海报帧PNG。",
             destination: .officialTools, symbol: "film"),
        page(id: "page.camloDayNight", category: .launchArtwork,
             title: "昼夜双生",
             subtitle: "一对昼夜壁纸与双生清单，分别导出PNG。",
             destination: .officialTools, symbol: "moon.stars"),
        page(id: "page.camloPreview", category: .launchArtwork,
             title: "试穿预览",
             subtitle: "手指拖动试穿变身与视差；仅为预览，不宣称帧率。",
             destination: .officialTools, symbol: "eye"),
        page(id: "page.camloInstalled", category: .launchArtwork,
             title: "已导入壁纸管理",
             subtitle: "管理本App已导入的壁纸包，可批量删除本地副本。",
             destination: .officialTools, symbol: "square.stack"),
        page(id: "page.camloXray", category: .launchArtwork,
             title: "X-Ray 透视/导出",
             subtitle: "透视.tendies包结构与清单，检查路径安全，导出原包。",
             destination: .officialTools, symbol: "doc.text.magnifyingglass"),
        page(id: "page.plistWorkspace", category: .advancedTools,
             title: "本地plist工作区",
             subtitle: "Edit an imported copy, review differences and restore a prior version. The source is unchanged.",
             destination: .officialTools, symbol: "doc.badge.gearshape"),
        page(id: "page.sessionLog", category: .advancedTools,
             title: "会话日志",
             subtitle: "Search this session’s app activity, filter by level and export JSON.",
             destination: .officialTools, symbol: "list.bullet.rectangle"),
        // Wave 2 W10 (LilaShift 5.0.0): wallet card preview,
        // passcode theme preview, and pairing-file check, from
        // AirCard-iOS 1.3.2 (MIT). Preview and export only: no
        // write path exists yet, so all three point at the
        // official-tools destination, where nothing writes to
        // Wallet, the lock screen, or another app's container.
        // This ID is retained for existing favorites. The destination
        // is the same preferences screen linked from Home and Profile.
        page(id: "page.appearance", category: .screenLock,
             title: "Appearance & Preferences",
             subtitle: "Customize shortcuts, organize your tools or back up preferences. The app uses a light lavender theme.",
             destination: .officialTools, symbol: "circle.lefthalf.filled"),
        // W12 pairing & capture guides (LilaShift 5.0.0;
        // rewritten 55000020): guidance pages — both now describe
        // LilaShift's own flows — pairing runs in the DVTPort
        // subsystem, capture runs from the App Audio Library.
        // Both point at .officialTools, where OfficialToolsPage
        // links the guide views.
        // DVT port (5.1.0): one page for developer simulation
        // over the LocalDevVPN loopback. Fixed pin only in v1.
        // DVT is the only virtual-location route: the former
        // Reloc page (MFi accessory GPS) retired in 5.1.2
        // stage 2.
        // Facet optional module (v0.2.3, GPL-3.0, huami): four
        // personalization tools over the sandbox token channel plus
        // their unified in-place backups. Optional by design — if a
        // future iOS patches the escape, each page shows why it is
        // unavailable and the rest of LilaShift is unaffected.
        page(id: "page.facetStatusBar", category: .personalization,
             title: "Status Bar",
             subtitle: "Override the carrier name, clock, battery and signal bars, or hide status icons. Needs the token access channel; originals are backed up in place.",
             destination: .officialTools, symbol: "antenna.radiowaves.left.and.right"),
        page(id: "page.facetIconTheme", category: .personalization,
             title: "Custom App Icons",
             subtitle: "Replace Home Screen app icons with your own images via WebClips. Needs the token access channel; the original layout is backed up in place.",
             destination: .officialTools, symbol: "app.badge"),
        page(id: "page.facetBadges", category: .personalization,
             title: "App Badges",
             subtitle: "Set, change or clear the red notification badge on any app. Needs the token access channel; current badges are backed up before every change.",
             destination: .officialTools, symbol: "bell.badge"),
        page(id: "page.facetWalletCard", category: .personalization,
             title: "Wallet Card Face",
             subtitle: "Replace the artwork of a real Wallet card. Needs the token access channel; the original artwork is backed up in place before writing.",
             destination: .officialTools, symbol: "creditcard"),
        page(id: "page.facetRespring", category: .personalization,
             title: "Refresh SpringBoard",
             subtitle: "Reload the Home Screen so status bar, icon, badge and other system changes take effect. This does not restart your device.",
             destination: .officialTools, symbol: "arrow.clockwise"),
        page(id: "page.appGlass", category: .personalization,
             title: "WeChat Liquid Glass",
             subtitle: "Turn on the Liquid Glass interface inside WeChat and other apps by writing each app's own local experiment switch. Needs the token access channel; the original state is backed up before the first write.",
             destination: .officialTools, symbol: "message.fill"),
        page(id: "page.liquidGlassCustom", category: .personalization,
             title: "Liquid Glass Customization",
             subtitle: "System-level Liquid Glass switches written to the global preference domain: gray fallback material, per-surface rim highlights, Dock and Lock Screen glass, forcing glass in older apps, highlight and border opacity, with original-value backup, read-back verification and reset-all. Needs the token access channel; reboot to apply.",
             destination: .officialTools, symbol: "drop.fill"),
        page(id: "page.wechatLab", category: .personalization,
             title: "WeChat Lab",
             subtitle: "Grouped WeChat experiment switches (interface, chats, Moments, tools) written to WeChat's local experiment cache, with per-feature backup, restore-all and config import/export. Needs the token access channel; fully quit WeChat first.",
             destination: .officialTools, symbol: "testtube.2"),
        page(id: "page.batteryPower", category: .deviceDiagnostics,
             title: "Battery Power Diagnostics",
             subtitle: "Adapter rated power, negotiated ceiling and USB-PD profile menu from powerd, plus cell-side power, true health, temperature and in-page sampling history from the read-only powerlog. Ceiling is not live input power.",
             destination: .officialTools, symbol: "bolt.batteryblock.fill"),
        page(id: "page.wallpaperCatalog", category: .launchArtwork,
             title: "Wallpaper Catalog & Installed List",
             subtitle: "Read-only inventory of installed PosterBoard wallpapers, plus a user-configured HTTPS wallpaper catalog source (off by default) whose .tendies packs are validated before saving. No third-party packs are bundled.",
             destination: .officialTools, symbol: "photo.stack"),
        page(id: "page.funRingtone", category: .personalization,
             title: "System Ringtone Import",
             subtitle: "Import audio as a ringtone file, verify it, and manage imported tones. Needs the token access channel; appearance in Settings is not guaranteed.",
             destination: .officialTools, symbol: "music.note"),
        page(id: "page.barkPush", category: .advancedTools,
             title: "Bark Push",
             subtitle: "Send pushes to a Bark-compatible server (public service or self-hosted) and keep the call format for your own scripts. The key stays in the keychain; receiving stays with the Bark app.",
             destination: .officialTools, symbol: "paperplane"),
        page(id: "page.funContainers", category: .advancedTools,
             title: "App Container Manager",
             subtitle: "Browse verified app data containers, measure cache, and clear only cache folders with confirmation.",
             destination: .officialTools, symbol: "shippingbox"),
        page(id: "page.funCacheClean", category: .deviceDiagnostics,
             title: "True Cache Cleaner",
             subtitle: "Ranked storage analysis of every app's cache, tiered real cleaning with read-back freed-space reports, and crash-log cleanup. Spotlight, Keychain, CloudKit and system data are never touched.",
             destination: .officialTools, symbol: "trash"),
        page(id: "page.funCameraPro", category: .personalization,
             title: "Camera Adjust",
             subtitle: "Camera histogram, telephoto PIP, pro indicators, timer single-shot, preserve settings, night starburst mitigation, C2PA provenance and orientation overlay. Backs up first; reboot to apply.",
             destination: .officialTools, symbol: "camera"),
        page(id: "page.funMetalHUD", category: .advancedTools,
             title: "Metal Performance HUD",
             subtitle: "Force the Metal performance overlay on Metal apps. Backs up first; reboot to apply.",
             destination: .officialTools, symbol: "gauge"),
        page(id: "page.funClockFreeze", category: .personalization,
             title: "Freeze Clock Second Hand",
             subtitle: "Stop the live second hand on the Clock app icon. Backs up first; reboot to apply.",
             destination: .officialTools, symbol: "clock"),
        page(id: "page.funDataMigration", category: .backupRestore,
             title: "App Data Migration",
             subtitle: "Export an app's Documents and preferences to a verified archive and restore it with rollback backup.",
             destination: .officialTools, symbol: "arrow.left.arrow.right.square"),
        page(id: "page.funDuplicates", category: .advancedTools,
             title: "Duplicate File Finder",
             subtitle: "Find identical files by size and SHA-256 in a folder you pick, then delete extras with confirmation.",
             destination: .officialTools, symbol: "doc.on.doc"),
        page(id: "page.funWiFiShare", category: .advancedTools,
             title: "Wi-Fi File Sharing",
             subtitle: "Share and receive files over your local Wi-Fi with a one-time PIN. Stops when you leave the page.",
             destination: .officialTools, symbol: "wifi"),
        page(id: "page.funCallTone", category: .personalization,
             title: "Call Recording Tone",
             subtitle: "Silence the call-recording start/stop tones with same-duration silence. Originals are backed up and restorable. Needs the token access channel.",
             destination: .officialTools, symbol: "speaker.slash"),
        page(id: "page.funSpringBoard", category: .personalization,
             title: "SpringBoard Tweaks",
             subtitle: "SpringBoard and system preference switches with original-value backup and restore. Needs the token access channel; reboot to apply.",
             destination: .officialTools, symbol: "switch.2"),
        page(id: "page.funHomeLayout", category: .backupRestore,
             title: "Home Screen Layout Backup",
             subtitle: "Back up and restore Home Screen icon layouts in named slots, with export and import. Needs the token access channel.",
             destination: .officialTools, symbol: "square.grid.3x3"),
        page(id: "page.systemOverwrite", category: .advancedTools,
             title: "System Overwrite & Cleanup",
             subtitle: "Overwrite a file under /private/var/mobile with a chosen source (snapshot first, read-back verified, restorable), edit wallet pass number suffixes, and clean known jailbreak-tool residue in Library. Targets outside the file channel are refused, not faked.",
             chineseTitle: "系统覆盖与清理",
             chineseSubtitle: "把所选源文件覆盖到 /private/var/mobile 下的目标（先快照、写后回读、可还原），编辑钱包卡号尾号，清理 Library 内已知越狱残留。文件通道之外的目标如实拒绝，不假做。",
             destination: .officialTools, symbol: "doc.badge.gearshape"),
        page(id: "page.funFontInstaller", category: .personalization,
             title: "Font Installer",
             subtitle: "Preview TTF, OTF and TTC files. Install individual document fonts through Settings. The system interface font stays unchanged.",
             destination: .officialTools, symbol: "textformat"),
        page(id: "page.duoAdaptation", category: .personalization,
             title: "Duo Full-Screen Adaptation",
             subtitle: "duo.compatibility.detail",
             destination: .officialTools, symbol: "rectangle.expand.vertical"),
        page(id: "page.facetBackups", category: .backupRestore,
             title: "Personalization Backups",
             subtitle: "Restore the in-place backups of the status bar, custom icons, app badges and wallet card faces — they survive reinstalling the app.",
             destination: .officialTools, symbol: "clock.arrow.circlepath"),
        page(id: "page.oneClickRestore", category: .backupRestore,
             title: "One-Tap Restore",
             subtitle: "Write back every change LilaShift recorded an original for — device parameters and personalization alike. Not a factory reset: changes without a recorded original are listed, not hidden.",
             chineseTitle: "一键还原",
             chineseSubtitle: "把紫序留了原值备份的改动一次全部写回，含设备参数与个性化。不是恢复出厂：没留备份的改动会明确列出。",
             destination: .officialTools, symbol: "arrow.uturn.backward.circle"),
        page(id: "page.globalRefresh", category: .advancedTools,
             title: "Global High Refresh",
             subtitle: "A tiny transparent Picture in Picture that lets scenes capped near 80 Hz return to the panel adaptive maximum, up to 120 Hz. Does not lock 120 fps and cannot help 60 fps-locked apps.",
             destination: .officialTools, symbol: "bolt.fill"),
        // Custom rendering resolution (experimental, clean-room):
        // writes canvas_width / canvas_height through the token
        // channel with a pre-write backup, a 50%–150% native band
        // guard and a post-apply confirmation watchdog. Filed
        // next to Global High Refresh (refresh rate / resolution
        // pair) in the same category.
        page(id: "page.customResolution", category: .advancedTools,
             title: "Custom Resolution",
             subtitle: "Change the system rendering canvas size with model presets or a custom size. Experimental: the original preferences file is backed up first, sizes must stay within 50%–150% of native, and an unconfirmed apply restores the native size automatically.",
             chineseTitle: "自定义分辨率",
             chineseSubtitle: "用机型预设或自定义尺寸修改系统渲染画布。实验功能：写前备份原文件，尺寸必须在原生的 50%–150% 内，应用后未确认会自动恢复原生。",
             destination: .officialTools, symbol: "aspectratio"),
        // Stage Manager / iPadOS mode as its own page: the
        // capability only existed as a row on the main preset page
        // and in the Preset Lab, under two different titles, and
        // users could not find it. The dedicated page hosts the
        // single capability through the existing stage/apply flow
        // and is pinned to Home's Common section.
        page(id: "page.stageManager", category: .advancedTools,
             title: "Stage Manager",
             subtitle: "Enable iPadOS mode on iPhone: floating and resizable windows, Stage Manager and iPad app support. Experimental: writes the full seven-key set plus the guarded CacheData device-class patch, backs the originals up first, and needs a device restart. Guard failure writes nothing.",
             chineseTitle: "多任务小窗",
             chineseSubtitle: "在 iPhone 上启用 iPadOS 模式：浮动小窗、台前调度与 iPad 应用支持。实验功能：写入完整七键并修补带多重守卫的 CacheData 设备类别标记，写前备份原值，需重启生效；守卫不过不写任何字节。",
             destination: .officialTools, symbol: "ipad.landscape"),
        page(id: "page.systemTweaks", category: .advancedTools,
             title: "System Updates & Pairing",
             subtitle: "Manage software update preferences and check the pairing channel.",
             chineseTitle: "系统更新与配对",
             chineseSubtitle: "管理系统更新偏好，检查配对文件和连接通道。",
             destination: .officialTools, symbol: "arrow.triangle.2.circlepath.circle"),
        page(id: "page.signingHealth", category: .advancedTools,
             title: "Signing Health Check",
             subtitle: "Check whether the signing identity matches this Bundle ID, whether the certificate is wildcard, and whether Siri and container entitlements are present, with plain failure reasons.",
             destination: .officialTools, symbol: "stethoscope"),
        page(id: "page.autoRestore", category: .advancedTools,
             title: "Auto Restore After Unlock",
             subtitle: "After a reboot, opening LilaShift runs your restore sequence once: open apps (including Shadowrocket connect), shortcuts, URLs and waits, in order. iOS does not allow silent auto-launch after unlock.",
             destination: .officialTools, symbol: "arrow.clockwise.circle.fill"),
        page(id: "page.shortcutsActions", category: .advancedTools,
             title: "Shortcuts Actions",
             subtitle: "Four Shortcuts actions wired to the real engines: set virtual location, stop virtual location, refresh all sideloaded apps and check sideload expiry. Run them from Shortcuts, Siri or an automation beside Auto Restore After Unlock.",
             destination: .officialTools, symbol: "square.stack.3d.up.fill"),
        page(id: "page.healthCenter", category: .deviceDiagnostics,
             title: "Health Center",
             subtitle: "Steps, heart rate, HRV, sleep stages, workouts and a recovery trend from HealthKit, read on this device only. Needs a certificate with the HealthKit entitlement; Watch data is labelled by source.",
             destination: .officialTools, symbol: "heart.text.square.fill"),
        page(id: "page.systemAdjust", category: .personalization,
             title: "System Adjust",
             subtitle: "Status-bar build number, Clock second-hand freeze and wallpaper parallax switches with original-value backup, read-back verification and restore. Items without a reliable iOS 27 write path are labelled not wired. Needs the token access channel; reboot to apply.",
             destination: .officialTools, symbol: "slider.horizontal.3"),
        page(id: "page.pluginInject", category: .advancedTools,
             title: "Plugin Injection",
             subtitle: "Import dylib, deb, framework, bundle and appex plugins into a library with dependency checks (ElleKit and friends), then inject the selected ones into other apps while signing. Missing dependencies block signing unless the weak-link downgrade is explicitly on.",
             destination: .officialTools, symbol: "puzzlepiece.extension.fill"),
        page(id: "page.appSourceStore", category: .advancedTools,
             title: "App Source Store",
             subtitle: "Subscribe to AltStore-format sources, browse apps, and one-tap download, sign and install. Enable auto-update and auto-renewal to check for newer versions before expiry.",
             destination: .officialTools, symbol: "storefront.fill"),
        page(id: "page.carPlayWallpaper", category: .personalization,
             title: "CarPlay Wallpaper",
             subtitle: "Replace cached CarPlay Light and Dark wallpapers with your own photos. Originals are backed up first and can be restored in one tap. Needs the token access channel; connect to your car first to generate the cache.",
             destination: .officialTools, symbol: "car.fill"),
        page(id: "page.dvtLocation", category: .advancedTools,
             title: "dvt.catalog.title",
             subtitle: "dvt.catalog.subtitle",
             destination: .dvtLocation, symbol: "mappin.circle"),
        // Samae beautification increment: passcode keypad theme
        // (real write path), dialer keypad theme, whole-desktop
        // presets, online icon-theme sources.
        page(id: "page.passcodeTheme", category: .personalization,
             title: "Passcode Theme",
             subtitle: "Slice a photo or import a .passthm pack, then write the ten digit images into the lock-screen passcode keypad cache with originals backed up and one-tap restore. Needs the token access channel.",
             chineseTitle: "锁屏密码键盘主题",
             chineseSubtitle: "切图或导入 .passthm 主题包，把十个数字图真实写进锁屏密码键盘缓存，原图先备份、可一键恢复。需要 令牌通道。",
             destination: .officialTools, symbol: "lock.rectangle.stack"),
        page(id: "page.dialerTheme", category: .personalization,
             title: "Dialer Skin",
             subtitle: "Replace the Phone app dialpad key artwork per key or from a theme zip, with originals backed up beside themselves and restorable. Writes the Phone container TelephonyUI cache through the container lease.",
             chineseTitle: "拨号键盘主题",
             chineseSubtitle: "逐键换图或导入主题包，替换电话拨号键盘按键图，原图就地备份可恢复。经容器授权写电话容器 TelephonyUI 缓存。",
             destination: .officialTools, symbol: "phone.circle"),
        page(id: "page.homePreset", category: .personalization,
             title: "Home Screen Presets",
             subtitle: "Save the whole desktop — layout plus applied custom-icon theme — under a name, switch between saved looks, and restore the original desktop. Switching auto-saves the current desktop first. Needs the token access channel.",
             chineseTitle: "桌面整套预设",
             chineseSubtitle: "整套保存桌面布局与当前图标主题，命名后随时切换，也可恢复原状；切换前自动保存当前桌面。需要 令牌通道。",
             destination: .officialTools, symbol: "square.grid.3x3.fill"),
        page(id: "page.iconThemeRepo", category: .personalization,
             title: "Online Icon Themes",
             subtitle: "Browse online icon-theme sources, download a theme, and apply it to apps on this home screen with the original layout backed up. Clock and Calendar are skipped by default. Icon folders of Bundle-ID-named PNGs can also be imported in bulk.",
             chineseTitle: "在线图标主题",
             chineseSubtitle: "浏览在线图标主题源，下载后应用到本机桌面已有应用，原布局先备份可恢复；时钟与日历默认跳过。也可按 Bundle ID 命名批量导入 PNG 图标文件夹。",
             destination: .officialTools, symbol: "paintpalette"),
        page(id: "page.sideloadUpdates", category: .advancedTools,
             title: "Sideload Updates",
             subtitle: "Track GitHub releases for apps you sideloaded, compare them against the installed version you recorded, and get a badge and a local notification when a real update lands. Installed versions come only from you, an imported IPA or a manifest — never a guess.",
             chineseTitle: "侧载更新追踪",
             chineseSubtitle: "追踪你侧载应用的 GitHub 发布，与你登记的已装版本对比，有真更新时以角标和本地通知提醒。已装版本只来自手填、导入的 IPA 或清单，绝不猜测。",
             destination: .officialTools, symbol: "arrow.down.app"),
        page(id: "page.probeMode", category: .advancedTools,
             title: "Probe Mode",
             subtitle: "Scan other apps' own config files for liquid-glass related keys, flip verified boolean hits transactionally, and run clearly labelled experimental guessed writes. Nothing counts as supported before a verified scan hit.",
             chineseTitle: "探查模式",
             chineseSubtitle: "扫描其他应用自己的配置文件寻找液态玻璃相关键，命中的布尔值可事务化翻转；另有明确标注的实验猜测写。没有经验证的扫描命中，就不算已支持。",
             destination: .officialTools, symbol: "magnifyingglass.circle"),
        page(id: "page.posterBoard", category: .launchArtwork,
             title: "PosterBoard Wallpapers",
             subtitle: "Import .tendies wallpaper packs and short video wallpapers into the system Lock Screen wallpaper store. Collections wallpapers go to the single active provider only, and everything installed can be removed again.",
             chineseTitle: "系统壁纸库",
             chineseSubtitle: "把 .tendies 壁纸包与短视频壁纸导入系统锁屏壁纸库。收藏类壁纸只写当前活跃的单一提供方，装入的壁纸可全部移除恢复。",
             destination: .officialTools, symbol: "photo.artframe"),
        page(id: "page.installedWallpapers", category: .launchArtwork,
             title: "Installed Wallpapers",
             subtitle: "Browse every wallpaper installed on the device: preview Lock Screen and Home Screen snapshots plus the newest version's original artwork, save images to Photos or share the original files. Read-only.",
             chineseTitle: "已装壁纸画廊",
             chineseSubtitle: "浏览设备上全部已装壁纸：预览锁屏与主屏快照和最新版原图，可存相册或分享原图文件。只读不改。",
             destination: .officialTools, symbol: "photo.on.rectangle.angled"),
        page(id: "page.controlCenterLayout", category: .launchArtwork,
             title: "Control Center Layout",
             subtitle: "Preview and reorder Control Center controls, apply presets and toggle legacy modules. The original plists are snapshotted before the first write, every write is verified by read-back, and the snapshot restores in one tap.",
             chineseTitle: "控制中心布局",
             chineseSubtitle: "预览并重排控制中心控件、用预设排序、开关旧版模块。原 plist 首次写入前先快照，每次写入回读校验，可一键恢复快照。",
             destination: .officialTools, symbol: "switch.2"),
        page(id: "page.profilesTool", category: .advancedTools,
             title: "Profile Switches & Lock Screen Footnote",
             subtitle: "Edit configuration-profile restriction switches and the Lock Screen footnote in the profiles container, with originals backed up first and restorable. UserSettings changes need a restart.",
             chineseTitle: "描述文件开关与锁屏脚注",
             chineseSubtitle: "编辑描述文件容器里的限制开关与锁屏脚注，原文件先备份可恢复。UserSettings 改动需重启生效。",
             destination: .officialTools, symbol: "person.text.rectangle"),
        page(id: "page.otaBlock", category: .advancedTools,
             title: "OTA Update Block",
             subtitle: "Block system OTA updates in two layers: the software-update preference switch and the internal device flags. Each layer shows its read-back state and can be toggled separately.",
             chineseTitle: "OTA 更新阻断",
             chineseSubtitle: "双层阻断系统 OTA 更新：软件更新偏好开关与设备内部标志。两层分别显示回读状态、可分别开关。",
             destination: .officialTools, symbol: "arrow.down.circle.slash"),
        page(id: "page.screenTime", category: .advancedTools,
             title: "Disable Screen Time",
             subtitle: "Move the Screen Time agent preference files aside into a backup so the agent stays inactive, and restore them at any time. State is read back from disk.",
             chineseTitle: "停用屏幕使用时间",
             chineseSubtitle: "把屏幕使用时间代理的偏好文件移开备份使其保持停用，随时可恢复。状态以磁盘回读为准。",
             destination: .officialTools, symbol: "hourglass"),
        page(id: "page.airDrop", category: .advancedTools,
             title: "AirDrop Everyone Always On",
             subtitle: "Keep AirDrop discoverable by everyone past the 10-minute fallback, including on China-model devices. Effective immediately, no restart needed.",
             chineseTitle: "隔空投送所有人常开",
             chineseSubtitle: "让隔空投送保持所有人可发现、超过 10 分钟不回退，国行机型同样适用。即时生效，不需重启。",
             destination: .officialTools, symbol: "airplayaudio"),
        page(id: "page.watchPairing", category: .advancedTools,
             title: "Watch Cross-Version Pairing",
             subtitle: "Relax the Watch pairing compatibility bounds: pair a Watch on a newer watchOS, or a retired older Watch, without updating this iPhone. Originals are snapshotted per key and restorable.",
             chineseTitle: "手表跨版本配对",
             chineseSubtitle: "放宽手表配对的兼容界限：不用升级 iPhone 即可配对更高版本的新表或停更的老表。原值逐键备份、可还原。",
             destination: .officialTools, symbol: "applewatch"),
        page(id: "page.uiKitKeys", category: .advancedTools,
             title: "UIKit Private Keys",
             subtitle: "Write private UIKit preference keys for all apps, one system app, or one third-party app container, with per-key value editors and read-back verification.",
             chineseTitle: "UIKit 私有键",
             chineseSubtitle: "按全局、系统 App 或第三方 App 容器三种作用域写 UIKit 私有偏好键，逐键编辑、回读校验。",
             destination: .officialTools, symbol: "rectangle.3.group"),
        page(id: "page.systemApps", category: .advancedTools,
             title: "System Apps",
             subtitle: "Open built-in apps that are hidden from the Home Screen, or add a launcher icon for them. Launcher icons use the same WebClip mechanism as icon themes, recorded under their own source.",
             chineseTitle: "系统 App 入口",
             chineseSubtitle: "打开被隐藏的内置系统 App，或为它添加主屏幕启动图标。启动图标与图标主题同机制、来源单独标记。",
             destination: .officialTools, symbol: "app.badge"),
        page(id: "page.xInAppGlass", category: .advancedTools,
             title: "X In-App Glass",
             subtitle: "Flip the Liquid Glass redesign switch inside the X app itself (feature-switch override archive and persisted gate). Separate from the X container glass in the glass catalog.",
             chineseTitle: "X 应用内玻璃",
             chineseSubtitle: "切换 X 应用内部的功能开关归档与持久化门闩。与玻璃目录里的 X 容器玻璃是不同层，分开注册。",
             destination: .officialTools, symbol: "sparkles"),
        page(id: "page.homeOrganizer", category: .personalization,
             title: "Home Screen Organizer",
             subtitle: "Sort apps by name, dissolve folders, keep layout snapshots, or ask your own AI endpoint for a plan. Every change is previewed first and verified for app and widget conservation after writing.",
             chineseTitle: "主屏幕整理",
             chineseSubtitle: "按名称排序、解散文件夹、保存布局快照，或用自备 AI 端点生成方案。所有改动先预览，写后复验 App 与小组件守恒。",
             destination: .officialTools, symbol: "square.grid.3x3"),
        page(id: "page.appSounds", category: .personalization,
             title: "App Sound Files",
             subtitle: "Preview, replace and restore the sound files apps keep in their containers. Files are format-checked and backed up before any change.",
             chineseTitle: "应用声音文件",
             chineseSubtitle: "试听、替换与恢复应用容器内的声音文件。替换前校验格式并备份原文件。",
             destination: .officialTools, symbol: "speaker.wave.2"),
        page(id: "page.siriAISpoof", category: .advancedTools,
             title: "Siri AI Device Identity",
             subtitle: "Two-stage device identity for the Siri AI route: back up the original identity, stage a supported spoof target, then restore only the identity keys after the model download.",
             chineseTitle: "Siri AI 设备身份",
             chineseSubtitle: "Siri AI 路线的两阶段设备身份：先备份原始身份，再暂存受支持的伪装目标，模型下载完成后只恢复身份键。",
             destination: .officialTools, symbol: "person.badge.key"),
        // page.watchGestalt (Apple Watch System Settings) is
        // deliberately NOT listed: the watch-side helper app does
        // not exist and the face-patch offset table was never
        // loaded, so the page was a read-only catalog no entry on
        // which could ever be used. It stays in the source
        // (WatchGestalt/) and returns to this catalog only when
        // the helper answers on a real watch and a verified
        // offset table is loaded.
    ] }

    private static func page(
        id: String, category: FeatureCatalogCategory,
        title: String, subtitle: String,
        chineseTitle: String? = nil, chineseSubtitle: String? = nil,
        destination: DashboardV3Destination, symbol: String
    ) -> FeatureCatalogItem {
        func text(_ key: String) -> String {
            let translated = L(key)
            return translated == key ? AL(key) : translated
        }
        return FeatureCatalogItem(
            id: id, kind: .page, category: category,
            chineseName: chineseTitle.map {
                LilaCopy.localized($0, title)
            } ?? text(title),
            englishTitle: title,
            chineseDescription: FeatureCatalogItem.PreferencePage(rawValue: id)?.summary ?? chineseSubtitle.map {
                LilaCopy.localized($0, subtitle)
            } ?? text(subtitle),
            riskLevel: nil,
            destination: destination, symbol: symbol,
            categorySortRank: category.pageSortRank)
    }

    // MARK: Search and filter

    /// Case-insensitive substring search over the Chinese name,
    /// English title, id and Chinese description. An empty or blank
    /// query returns all entries. No fuzzy guessing: only real
    /// substring matches are returned. Same semantics as
    /// `PresetCatalog.search`, extended to page items.
    static func search(_ query: String, in items: [FeatureCatalogItem] = allItems) -> [FeatureCatalogItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let words = FeatureCatalogItem.searchKey(trimmed).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return items.filter { item in
            if item.kind == .preset, !words.isEmpty {
                let terms = item.presetSearchTerms
                if words.allSatisfy({ word in terms.contains { $0.contains(word) } }) { return true }
            }
            return item.chineseName.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || item.englishTitle.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || item.id.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || item.chineseDescription.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// Category-scoped search (W11): the same substring match as
    /// `search`, restricted to one category. An empty or blank
    /// query returns every item in the category. The catalog
    /// browser combines this with the category picker; the grouped
    /// view below is the same result shown under its headers.
    static func search(
        _ query: String,
        category: FeatureCatalogCategory,
        in items: [FeatureCatalogItem] = allItems
    ) -> [FeatureCatalogItem] {
        filtered(search(query, in: items), category: category)
    }

    /// One category's share of a grouped search result: the
    /// category and its matching items, in display order. A
    /// struct (not a tuple) so views and tests can key-path into
    /// it (`\.category`).
    struct SearchGroup: Equatable, Sendable {
        let category: FeatureCatalogCategory
        let items: [FeatureCatalogItem]
    }

    /// Groups items by category in display order (`allCases`
    /// order), omitting empty categories. Used by the catalog
    /// browser to show search results under one header per
    /// category, so a match also shows which part of the catalog
    /// it lives in. Every input item appears exactly once.
    static func groupByCategory(
        _ items: [FeatureCatalogItem]
    ) -> [SearchGroup] {
        let grouped = Dictionary(grouping: items, by: \.category)
        return FeatureCatalogCategory.allCases.compactMap { category in
            grouped[category].map { SearchGroup(category: category, items: $0) }
        }
    }

    /// Stable recent-use float (design plan 3.2): items whose id
    /// appears in `recentIDs` (most-recent first) move to the
    /// front in recent order; every other item keeps its relative
    /// order, so the list never reshuffles between visits.
    static func floatingRecent(
        _ items: [FeatureCatalogItem], recentIDs: [String]
    ) -> [FeatureCatalogItem] {
        guard !recentIDs.isEmpty else { return items }
        let rank = Dictionary(uniqueKeysWithValues: recentIDs.enumerated().map { ($0.element, $0.offset) })
        return items.enumerated()
            .sorted { left, right in
                let leftRank = rank[left.element.id] ?? Int.max
                let rightRank = rank[right.element.id] ?? Int.max
                if leftRank != rightRank { return leftRank < rightRank }
                return left.offset < right.offset
            }
            .map(\.element)
    }

    /// Filters by category and risk level. Page items carry no risk
    /// level, so a risk filter excludes them — a page is not a
    /// preset and has nothing risky to rank.
    static func filtered(
        _ items: [FeatureCatalogItem],
        category: FeatureCatalogCategory? = nil,
        riskLevel: CapabilityRiskLevel? = nil
    ) -> [FeatureCatalogItem] {
        items.filter { item in
            if let category, item.category != category { return false }
            if let riskLevel, item.riskLevel != riskLevel { return false }
            return true
        }
    }

    // MARK: One pipeline

    /// The one pipeline every catalog surface uses: hidden items
    /// out, then search, then category and risk filters, then the
    /// single ordering rule (`HomeSorting.sortCatalogItems`). The
    /// home common-features section, the catalog browser and the
    /// preset pages all call this — no per-page ad-hoc ordering.
    /// The use counts travel with the settings, so the
    /// `.byFrequency` sort reads real recorded use.
    static func apply(
        _ items: [FeatureCatalogItem],
        query: String,
        category: FeatureCatalogCategory?,
        riskLevel: CapabilityRiskLevel?,
        settings: FeatureCatalogSettings,
        catalogSort: CatalogSort,
        favoritesFirst: Bool,
        favoriteIDs: Set<String>
    ) -> [FeatureCatalogItem] {
        let visible = items.filter { !settings.hiddenIDs.contains($0.id) }
        let searched = search(query, in: visible)
        let filteredItems = filtered(searched, category: category, riskLevel: riskLevel)
        return HomeSorting.sortCatalogItems(
            filteredItems, by: catalogSort, favoritesFirst: favoritesFirst,
            favoriteIDs: favoriteIDs, customOrder: settings.customOrder,
            recentIDs: settings.recentIDs, useCounts: settings.useCounts)
    }

    /// Records one use for recency and frequency: most recent
    /// first, duplicates removed, capped at ten — and the item's
    /// use count incremented by one, so the `.byFrequency` sort
    /// ranks by real recorded use. Unknown ids are ignored — a
    /// stored recent list never resurrects a removed feature.
    static func recordingUse(_ id: String, in settings: FeatureCatalogSettings) -> FeatureCatalogSettings {
        guard knownIDs.contains(id) else { return settings }
        var recent = settings.recentIDs.filter { $0 != id }
        recent.insert(id, at: 0)
        var updated = settings
        updated.recentIDs = Array(recent.prefix(FeatureCatalogSettings.maxRecentCount))
        updated.useCounts[id, default: 0] += 1
        return updated
    }
}

// MARK: - Catalog settings (custom order, hidden, recent)

/// The user's catalog settings: a custom item order (drag reorder),
/// the hidden item ids, and the recent-use list (most recent
/// first). Sort and favorites-first are NOT duplicated here — they
/// stay in `PersonalizationSettings` (`catalogSort`,
/// `favoritesFirst`), the single source for those two settings.
/// Favorites themselves stay in `PresetFavoritesStore`.
/// Use counts back the `.byFrequency` sort (task book §4.3):
/// every recorded use increments the item's count, so the most
/// used features sort first.
/// All fields are optional-tolerant on decode: a settings file
/// written before a field existed decodes with that field at its
/// default, so upgrades preserve existing user config.
struct FeatureCatalogSettings: Codable, Equatable, Sendable {
    /// Item ids in the user's preferred order; an empty array
    /// means the default order. Unknown ids are ignored by the
    /// sorter; items missing from a stored order are appended in
    /// default order, so an item added in a later version still
    /// appears.
    var customOrder: [String] = []
    /// Item ids the user hid. Unknown ids are ignored.
    var hiddenIDs: Set<String>
    /// Recently used item ids, most recent first, capped at
    /// `maxRecentCount`. Unknown ids are ignored.
    var recentIDs: [String]
    /// Recorded use counts per item id, for the `.byFrequency`
    /// sort. Unknown ids are ignored by the sorter; counts are
    /// never reset by a sort change.
    var useCounts: [String: Int]

    static let maxRecentCount = 10

    static let defaults = FeatureCatalogSettings(
        customOrder: [], hiddenIDs: [], recentIDs: [], useCounts: [:])

    init(customOrder: [String] = [], hiddenIDs: Set<String> = [],
         recentIDs: [String] = [], useCounts: [String: Int] = [:]) {
        self.customOrder = customOrder
        self.hiddenIDs = hiddenIDs
        self.recentIDs = recentIDs
        self.useCounts = useCounts
    }
}

/// What loading the catalog settings produced. A missing file loads
/// the defaults with no error; a bad file loads the defaults with
/// an error — the store never crashes and never trusts a bad file.
struct FeatureCatalogSettingsLoad: Equatable, Sendable {
    let settings: FeatureCatalogSettings
    let error: String?
}

/// Posted on the default notification center whenever the catalog
/// settings are saved successfully, so the catalog browser and the
/// home reload them without polling.
extension Notification.Name {
    static let featureCatalogSettingsDidChange =
        Notification.Name("LilaShift.featureCatalogSettingsDidChange")
}

/// Local-only catalog settings, persisted in the app's own history
/// directory as a versioned JSON envelope with a SHA-256 sidecar
/// (the same pattern as `PersonalizationSettingsStore`). Settings
/// never touch the MobileGestalt cache and never affect staging.
struct FeatureCatalogSettingsStore: Sendable {
    static let fileName = "feature-catalog-settings.json"
    static let currentVersion = 1

    let directory: URL
    let deviceID: String

    private var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// Loads the settings. A missing file loads the defaults; a
    /// digest mismatch, an undecodable file, an envelope newer than
    /// this version, or an envelope for another device loads the
    /// defaults with an error.
    func load() -> FeatureCatalogSettingsLoad {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return FeatureCatalogSettingsLoad(settings: .defaults, error: nil)
        }
        do {
            let envelope = try HistoryJournal.readVerifiedJSON(
                HistoryEnvelope<FeatureCatalogSettings>.self, from: fileURL)
            guard envelope.version <= Self.currentVersion else {
                return FeatureCatalogSettingsLoad(
                    settings: .defaults,
                    error: L("These settings use a newer format this version cannot read."))
            }
            guard envelope.deviceID == deviceID else {
                return FeatureCatalogSettingsLoad(
                    settings: .defaults,
                    error: L("These settings belong to a different device."))
            }
            guard let settings = envelope.records.first else {
                return FeatureCatalogSettingsLoad(
                    settings: .defaults,
                    error: L("The settings could not be read. Defaults are used."))
            }
            return FeatureCatalogSettingsLoad(settings: settings, error: nil)
        } catch {
            return FeatureCatalogSettingsLoad(
                settings: .defaults,
                error: L("The settings could not be read. Defaults are used."))
        }
    }

    /// Saves the settings as a v1 envelope with a SHA-256 sidecar,
    /// verified by a read-back, and posts
    /// `.featureCatalogSettingsDidChange` so the UI reloads them.
    func save(_ settings: FeatureCatalogSettings) throws {
        do {
            try HistoryJournal.writeVerifiedJSON(
                HistoryEnvelope(version: Self.currentVersion, deviceID: deviceID,
                                records: [settings]),
                to: fileURL)
        } catch {
            throw GestaltFailure("The settings could not be saved and verified. No system changes were made.")
        }
        NotificationCenter.default.post(
            name: .featureCatalogSettingsDidChange, object: nil)
    }
}

// MARK: - Home sections

/// The eight home sections (Phase D). The raw value is the stable
/// id; the order on screen follows the user's dashboard-destination
/// order (`DashboardV3Destination.resolvedOrder`), so a stored
/// order from an older build keeps working and a destination added
/// in a later version gets its sections appended. Device overview
/// and common features are always first: they are summaries, not
/// destinations.
enum HomeSectionID: String, CaseIterable, Identifiable, Sendable {
    case deviceOverview
    case commonFeatures
    case chinaUnlock
    case appleIntelligenceEsim
    case securityDiagnosis
    case backupRestore
    case presetManagement
    case moreTools
    // Merge (LilaShift 5.0.0): the merged official-API tools get
    // their own home section. New cases go at the end so stored
    // section orders never shift.
    case officialTools
    // DVT port (5.1.0): developer simulation gets its own home
    // section. New cases go at the end so stored section orders
    // never shift. (The former .virtualLocation section — Reloc
    // MFi route — retired in 5.1.2 stage 2.)
    case dvtLocation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deviceOverview: return L("Device Overview")
        case .commonFeatures: return L("Common Features")
        case .chinaUnlock: return L("One-Tap Unlock")
        case .appleIntelligenceEsim: return L("Apple Intelligence & eSIM")
        case .securityDiagnosis: return L("Security Diagnosis")
        case .backupRestore: return L("Backup & Restore")
        case .presetManagement: return L("Preset Management")
        case .moreTools: return L("More Tools")
        case .officialTools: return L("Official API Tools")
        case .dvtLocation: return L("dvt.page.title")
        }
    }

    /// The one-line description under the section title. Every
    /// section has one, in Simplified Chinese via the catalog.
    /// Device overview has none: the card itself is the summary.
    var subtitle: String? {
        switch self {
        case .deviceOverview: return nil
        case .commonFeatures: return L("Most-used presets at a glance.")
        case .chinaUnlock: return L("Set up eSIM, region code and Apple Intelligence in one tap.")
        case .appleIntelligenceEsim: return L("Region code and Apple Intelligence features.")
        case .securityDiagnosis: return L("Health, simulation and recorded changes at a glance. Details are on the pages below.")
        case .backupRestore: return L("Backups appear here before each write. You can also make one anytime.")
        case .presetManagement: return L("Search, filter and save presets — from the catalog only.")
        case .moreTools: return L("Explore more practical features")
        case .officialTools: return L("Brightness, reports, resource monitoring, wallpaper studio and local plist workspace — official APIs only.")
        case .dvtLocation: return L("dvt.page.subtitle")
        }
    }

    var symbol: String {
        switch self {
        case .deviceOverview: return "iphone"
        case .commonFeatures: return "star.fill"
        case .chinaUnlock: return "lock.open.fill"
        case .appleIntelligenceEsim: return "sparkles"
        case .securityDiagnosis: return "stethoscope"
        case .backupRestore: return "clock.arrow.circlepath"
        case .presetManagement: return "books.vertical"
        case .moreTools: return "slider.horizontal.3"
        case .officialTools: return "hammer"
        case .dvtLocation: return "mappin.circle"
        }
    }

    /// The dashboard page this section opens, or `nil` for the two
    /// inline summary sections. One-tap unlock opens the unlock
    /// page; Apple Intelligence & eSIM opens the AI-only page
    /// (Stage 14: the AI readiness checkup lives there now, not on
    /// the unlock page). The eSIM & Siri AI Mode groups have no
    /// home section of their own — they are reached from the
    /// common-features tiles and the catalog.
    var destination: DashboardV3Destination? {
        switch self {
        case .deviceOverview, .commonFeatures: return nil
        case .chinaUnlock: return .unlock
        case .appleIntelligenceEsim: return .aiOnly
        case .securityDiagnosis: return .diagnostics
        case .backupRestore: return .restore
        case .presetManagement: return .presets
        case .moreTools: return .advanced
        case .officialTools: return .officialTools
        case .dvtLocation: return .dvtLocation
        }
    }

    /// The home sections for a destination order: device overview
    /// and common features first, then one or two sections per
    /// destination in the user's order.
    static func sections(for destinations: [DashboardV3Destination]) -> [HomeSectionID] {
        var sections: [HomeSectionID] = [.deviceOverview, .commonFeatures]
        for destination in destinations {
            switch destination {
            case .unlock:
                sections.append(.chinaUnlock)
            case .aiOnly:
                sections.append(.appleIntelligenceEsim)
            case .siriAIMode, .esimRegion:
                break
            case .diagnostics:
                sections.append(.securityDiagnosis)
            case .restore:
                sections.append(.backupRestore)
            case .presets:
                sections.append(.presetManagement)
            case .advanced:
                sections.append(.moreTools)
            case .officialTools:
                sections.append(.officialTools)
            case .dvtLocation:
                sections.append(.dvtLocation)
            }
        }
        return sections
    }

    /// The home sections for a stored destination order string:
    /// the same migration-safe resolution as the destinations
    /// themselves (unknown ids ignored, duplicates dropped, new
    /// destinations appended), mapped to sections.
    static func resolvedSections(_ raw: String) -> [HomeSectionID] {
        sections(for: DashboardV3Destination.resolvedOrder(raw))
    }
}
