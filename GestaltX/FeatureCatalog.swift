// SPDX-License-Identifier: GPL-3.0-only
// Feature Catalog (Phase D + E) — ONE unified data source that backs
// the home sections, the preset pages and search.
//
// The catalog does not duplicate the preset database: every preset
// item is a view of a `PresetEntry` from `PresetCatalog` (46 entries),
// mapped onto one of the eleven feature categories below. Page items
// are the forty-five non-preset destinations (diagnostics pages,
// backups, modified values, personalization, launch artwork) that
// have no `PresetEntry` of their own. Together they are the whole
// browsable surface of the app: 91 items, each with a Simplified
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
        case .esimRegion: return L("eSIM & Region")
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
            return L("Region and generative model capabilities")
        case .esimRegion:
            return L("eSIM options, WAPI and call audio.")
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

    /// The preset feature id, for preset items; `nil` for pages.
    var presetFeatureID: String? { kind == .preset ? id : nil }
}

// MARK: - Catalog

/// The unified catalog: 46 preset items + 45 page items = 91.
/// Built from `PresetCatalog.all` plus the explicit page table, so
/// a preset added to the catalog appears here with no extra edit,
/// and a preset dropped there disappears here (the count test fails
/// loudly if the totals drift).
enum FeatureCatalog {
    /// All items: presets first in catalog order, then pages in
    /// category order. The order here is the input order for the
    /// stable sorts — it is not itself a display order.
    static let allItems: [FeatureCatalogItem] = presetItems + pageItems

    static let presetItems: [FeatureCatalogItem] = PresetCatalog.all.map { item(for: $0) }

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

    /// The forty-five page items. Each reuses the localized title and
    /// subtitle of the card or page it points at — no new strings,
    /// no invented descriptions.
    static let pageItems: [FeatureCatalogItem] = [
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
        // Wave 1 wiring (LilaShift 5.0.0): one page per Wave 1 view.
        // Titles and subtitles come from the Wave 1 registration
        // files (W1/W2/W3/W5/W6): each subtitle states only what
        // the page really contains. W4 adds no page: it extends
        // the MG field editor search, so it has no destination.
        page(id: "page.deviceDiagnostics", category: .deviceDiagnostics,
             title: "设备诊断",
             subtitle: "屏幕物理指标、生物识别硬件、低电量模式、屏幕亮度与可用磁盘容量——只读，来自公开 iOS API。",
             destination: .diagnostics, symbol: "iphone"),
        page(id: "page.structuredLog", category: .deviceDiagnostics,
             title: "结构化日志",
             subtitle: "本 App 本次会话的操作事件与会话日志，可按级别、关键字筛选；分享导出当前显示的条目。",
             destination: .diagnostics, symbol: "text.alignleft"),
        page(id: "page.ipaAudit", category: .deviceDiagnostics,
             title: "IPA 安全审计",
             subtitle: "导入 IPA 后做 Mach-O 与签名解析、安全拆包审查、威胁裁决与 CVE 雷达，导出审计报告；只读，不安装、不执行。",
             destination: .diagnostics, symbol: "shield"),
        page(id: "page.networkProbe", category: .deviceDiagnostics,
             title: "网络探针",
             subtitle: "Ping 测速、路由追踪与出口 ASN / BGP，均为实测值；ASN 在线时来自 RIPEstat，离线只显示本地测量。",
             destination: .diagnostics, symbol: "network"),
        // Wave 2 W7 AppleLens iOS subset (LilaShift 5.0.0): three
        // pages for one card (`W7AppleLensCard`). The merged
        // `page.intelligenceReport` is a different feature (the
        // offline Apple Intelligence report counter) and is not
        // duplicated here. All three point at `.diagnostics`, where
        // the card is hosted at the end of the page.
        page(id: "page.reportLens", category: .deviceDiagnostics,
             title: "透明报告解码",
             subtitle: "导入 Apple Intelligence 报告 JSON 或 .ips 诊断报告，只读解码为可读摘要；只数条目、不留存原文、不上传。",
             destination: .diagnostics, symbol: "doc.text.magnifyingglass"),
        page(id: "page.faultTranslator", category: .deviceDiagnostics,
             title: "故障翻译器",
             subtitle: "粘贴系统日志文本，按 8 类已知故障模式给出结构化说明与下一步建议；含 UAF 模型下载进度解析。",
             destination: .diagnostics, symbol: "text.badge.checkmark"),
        page(id: "page.egressProbe", category: .deviceDiagnostics,
             title: "出口与 QUIC / TLS 探针",
             subtitle: "实测网络出口、UDP 443 QUIC 握手与 9 个端点的 TLS 证书链；只读实测，不读系统代理配置、不判定 Fake-IP。",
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
             title: "Personalization Center",
             subtitle: "Custom presets, catalog sort and Tools page cards — saved on this device only.",
             destination: .presets, symbol: "paintpalette"),
        page(id: "page.launchArtwork", category: .launchArtwork,
             title: "App Launch Images",
             subtitle: "Wallpapers, Lock Screen text and app launch images.",
             destination: .advanced, symbol: "photo"),
        page(id: "page.fileBrowser", category: .advancedTools,
             title: "文件浏览器",
             subtitle: "浏览、多选与导入文件夹；跨应用浏览与缓存统计为只读，不清理。",
             destination: .advanced, symbol: "folder"),
        // Merge wiring (LilaShift 5.0.0): one page per merged
        // official-API feature. Titles follow the Wave 1 pattern
        // (Chinese title, L() falls back to itself). All seven
        // point at the new .officialTools destination, so every
        // destination is reached by at least one catalog item and
        // no catalog page is a dead end.
        page(id: "page.brightnessWrite", category: .screenLock,
             title: "屏幕亮度写入",
             subtitle: "用公开 API 写屏幕亮度，写后读回核对，可恢复原始亮度；切后台自动恢复。",
             destination: .officialTools, symbol: "sun.max"),
        page(id: "page.intelligenceReport", category: .deviceDiagnostics,
             title: "智能报告",
             subtitle: "读取自选的 Apple Intelligence Report JSON，只数两类请求条数，不留存原文。",
             destination: .officialTools, symbol: "doc.text.magnifyingglass"),
        page(id: "page.resourceMonitor", category: .deviceDiagnostics,
             title: "资源监控",
             subtitle: "本进程常驻内存曲线、内存压力事件与累计流量统计；只计本应用，不含其他应用。",
             destination: .officialTools, symbol: "waveform.path"),
        // Wave 2 W8 (LilaShift 5.0.0): the real-time charts page
        // on top of the merged resource monitor. One page for the
        // four chart blocks (memory curve, pressure trend,
        // cumulative traffic, app runtime); each block states its
        // scope in its footer. Same destination as resourceMonitor.
        page(id: "page.liveCharts", category: .deviceDiagnostics,
             title: "实时监控图表",
             subtitle: "自身内存实时曲线、内存压力趋势、累计流量与运行时长；只计本应用，全部标注口径。",
             destination: .officialTools, symbol: "chart.line.uptrend.xyaxis"),
        page(id: "page.networkCheck", category: .deviceDiagnostics,
             title: "网络出口检查",
             subtitle: "查 RIPEstat 观测到的公网出口 IP；不含 Ping 与路由追踪（见网络探针）。",
             destination: .officialTools, symbol: "network"),
        page(id: "page.wallpaperStudio", category: .launchArtwork,
             title: "壁纸工坊",
             subtitle: "背景加透明前景双层合成，视差位移，导出静态 PNG；不设系统壁纸。",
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
             subtitle: "在应用内副本上编辑自选 plist，逐键差异、写后读回核对、可恢复原始或上次备份；绝不改来源文件。",
             destination: .officialTools, symbol: "doc.badge.gearshape"),
        page(id: "page.sessionLog", category: .advancedTools,
             title: "会话日志",
             subtitle: "本次会话的操作日志，可按级别筛选、搜索、导出 JSON；只记本应用的操作。",
             destination: .officialTools, symbol: "list.bullet.rectangle"),
        // Wave 2 W10 (LilaShift 5.0.0): wallet card preview,
        // passcode theme preview, and pairing-file check, from
        // AirCard-iOS 1.3.2 (MIT). Preview and export only: no
        // write path exists yet, so all three point at the
        // official-tools destination, where nothing writes to
        // Wallet, the lock screen, or another app's container.
        page(id: "page.walletCardSkin", category: .personalization,
             title: "Wallet Card Skin",
             subtitle: "Choose artwork, add a nickname and a network, preview the card face, then export. Preview only — it never writes to Wallet.",
             destination: .officialTools, symbol: "creditcard.fill"),
        page(id: "page.passcodeTheme", category: .screenLock,
             title: "Passcode Theme",
             subtitle: "Slice one image across the ten lock-screen keys or cut a circle per key, then import or export a .passthm theme. Preview only — it never writes the lock screen.",
             destination: .officialTools, symbol: "lock.circle"),
        page(id: "page.pairingFile", category: .advancedTools,
             title: "Pairing File",
             subtitle: "Import a pairing file, check its structure, and export the original back. Structure only — it never proves the file works.",
             destination: .officialTools, symbol: "link"),
        // W11 (LilaShift 5.0.0 Wave 2): the appearance mode itself
        // is a catalog page, so it is searchable and reachable from
        // the catalog like every other merged feature. It points at
        // .officialTools, where the mode row lives.
        page(id: "page.appearance", category: .screenLock,
             title: "应用外观",
             subtitle: "深色、浅色或跟随系统，仅影响本应用，不会更改iOS的系统外观。",
             destination: .officialTools, symbol: "circle.lefthalf.filled"),
        // W12 pairing & capture guides (LilaShift 5.0.0;
        // rewritten 55000020): guidance pages — both now describe
        // LilaShift's own flows — pairing runs in the DVTPort
        // subsystem, capture runs from the App Audio Library.
        // Both point at .officialTools, where OfficialToolsPage
        // links the guide views.
        page(id: "page.devicePairingGuide", category: .deviceDiagnostics,
             title: "设备配对指引",
             subtitle: "在紫序内完成本机配对：先在 DVT 虚拟定位页开始配对，再到开发者模式选择紫序并输入 6 位配对码，配对记录保存在钥匙串。",
             destination: .officialTools, symbol: "link"),
        page(id: "page.notificationSoundCaptureGuide", category: .deviceDiagnostics,
             title: "通知声音捕获指引",
             subtitle: "在紫序 App 声音库内采集通知音：先配对、再接通 LocalDevVPN 回环隧道；采集页会依次检测配对、隧道与日志服务，日志通道未就绪时会在页面明示，不会假装已采集。",
             destination: .officialTools, symbol: "dot.radiowaves.left.and.right"),
        // DVT port (5.1.0): one page for developer simulation
        // over the LocalDevVPN loopback. Fixed pin only in v1.
        // DVT is the only virtual-location route: the former
        // Reloc page (MFi accessory GPS) retired in 5.1.2
        // stage 2.
        page(id: "page.dvtLocation", category: .advancedTools,
             title: "dvt.catalog.title",
             subtitle: "dvt.catalog.subtitle",
             destination: .dvtLocation, symbol: "mappin.circle"),
    ]

    private static func page(
        id: String, category: FeatureCatalogCategory,
        title: String, subtitle: String,
        destination: DashboardV3Destination, symbol: String
    ) -> FeatureCatalogItem {
        FeatureCatalogItem(
            id: id, kind: .page, category: category,
            chineseName: L(title), englishTitle: title,
            chineseDescription: L(subtitle), riskLevel: nil,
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
        return items.filter { item in
            item.chineseName.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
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
        case .moreTools: return L("All tools")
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
