// SPDX-License-Identifier: GPL-3.0-only
// 美化中心 (58000049; final form 2027-01-02): ONE directory for
// the beautification features — six groups, thirty rows, each
// row a real page or a preset anchor that lands on its own
// switch. Rows stay in catalog order (no availability
// reshuffle); every row's badge is the shared
// FeatureSupportCenter state, the single source every surface
// reads — the on-open device probe (model, iOS build, sales
// region, Dynamic Island / 120 Hz / always-on hardware,
// signing identity and the measured channel verdicts) feeds
// its measured Facet / container verdicts INTO that centre
// instead of badging rows from a page-local judge. Preset
// anchors have no registry feature of their own, so their
// badges are the evaluator's verdict translated into the same
// support vocabulary by the centre. The full probe is
// expensive (it consumes saved tokens and opens channel
// connections), so re-entering the page inside the freshness
// window reuses the shared cached probe; only the manual
// re-check probes again. Wallpaper & creation live on the
// Create tab: the last group is a single row that jumps
// there instead of copying the studio's directory.
//
// The evaluation layer is pure (inputs in, badge out) so it is
// unit-tested without a device. Unknown hardware is never
// reported as unsupported, and an unreadable build is never
// reported as supported — the same discipline as VersionSentinel,
// which owns the build-based block rule (iOS 27.3 beta 1 works,
// beta 2 build 24C5049d on blocks the core mechanism).
import Foundation
import SwiftUI
import UIKit
import WatchConnectivity

// MARK: - Catalog (six groups, existing features only)

/// How an entry reaches the system. `local` never leaves the app
/// sandbox (wallpaper creation, font install, previews);
/// `mobileGestalt` stages a capability flag through the existing
/// preset flow; `hotd0g` writes through the Facet access channel;
/// `containerLease` writes another app's container under the
/// GXCustomizationAccess lease (the dialer keypad) — it needs
/// no blobswap token, so it must not badge as 需令牌.
enum BeautifyChannel: String, Sendable {
    case local
    case mobileGestalt
    case hotd0g
    case containerLease
}

/// Hardware an entry genuinely needs. `none` means no specific
/// panel/island hardware is required.
enum BeautifyHardware: String, Sendable {
    case none
    case dynamicIsland
    case alwaysOn
    case highRefresh
}

struct BeautifyEntry: Identifiable, Equatable, Sendable {
    /// Beautify-local id, unique across the page.
    let id: String
    /// Registry id of the existing page this row opens. Preset
    /// anchor entries open the preset page (`dash.presets`)
    /// with their `presetQuery` set, landing on their own
    /// switch — the same route global search takes.
    let targetID: String
    let titleZH: String
    let titleEN: String
    let symbol: String
    let channel: BeautifyChannel
    var hardware: BeautifyHardware = .none
    /// For preset anchor rows: the normalized preset name the
    /// preset page opens with (its `PresetCatalog` chineseName,
    /// which is exactly what the preset search index matches).
    /// nil for rows that open a page of their own.
    var presetQuery: String? = nil
    /// For rows whose destination is a whole tab rather than
    /// a page in this stack (the wallpaper row jumps to the
    /// Create tab). nil for ordinary rows.
    var opensCategory: LilaCategory? = nil
    /// The feature is experimental; the row's support note
    /// says so in words (the badge itself comes from the
    /// shared support centre, as for every row).
    var isExperimental: Bool = false

    var title: String { LilaCopy.localized(titleZH, titleEN) }
}

struct BeautifyGroup: Identifiable, Sendable {
    let id: String
    let titleZH: String
    let titleEN: String
    let entries: [BeautifyEntry]

    var title: String { LilaCopy.localized(titleZH, titleEN) }
}

enum BeautifyCatalog {
    /// The final-form directory (2027-01-02): six groups,
    /// thirty rows. Every row is a real page of its own, a
    /// preset anchor that lands on its own switch, or the
    /// single Create-tab jump. Rows that merely re-listed
    /// another surface's directory (the wallpaper group) or
    /// pointed at a shared page's top with no anchor (the old
    /// preset look-alikes) are gone; features that never
    /// belonged to beautification (camera switches, the clock
    /// freeze, personalization backups) live in their own
    /// tool groups, not here.
    static let groups: [BeautifyGroup] = [
        BeautifyGroup(id: "appGlass", titleZH: "应用玻璃", titleEN: "App Glass", entries: [
            BeautifyEntry(id: "beauty.appGlass", targetID: "page.appGlass",
                          titleZH: "微信液态玻璃", titleEN: "WeChat Liquid Glass",
                          symbol: "message.fill", channel: .hotd0g),
            BeautifyEntry(id: "beauty.liquidGlassCustom", targetID: "page.liquidGlassCustom",
                          titleZH: "液态玻璃定制", titleEN: "Liquid Glass Customization",
                          symbol: "drop.fill", channel: .hotd0g),
            BeautifyEntry(id: "beauty.xInAppGlass", targetID: "page.xInAppGlass",
                          titleZH: "X 应用内玻璃", titleEN: "X In-App Glass",
                          symbol: "sparkles", channel: .hotd0g),
        ]),
        BeautifyGroup(id: "systemAppearance", titleZH: "系统外观开关", titleEN: "System Appearance Switches", entries: [
            BeautifyEntry(id: "beauty.dynamicIsland", targetID: "dash.presets",
                          titleZH: "灵动岛", titleEN: "Dynamic Island",
                          symbol: "capsule", channel: .mobileGestalt, hardware: .dynamicIsland,
                          presetQuery: "灵动岛"),
            BeautifyEntry(id: "beauty.aod", targetID: "dash.presets",
                          titleZH: "常亮显示", titleEN: "Always-On Display",
                          symbol: "moon.fill", channel: .mobileGestalt, hardware: .alwaysOn,
                          presetQuery: "常亮显示"),
            BeautifyEntry(id: "beauty.lockScreenText", targetID: "dash.presets",
                          titleZH: "锁屏文字", titleEN: "Lock Screen Text",
                          symbol: "textformat", channel: .mobileGestalt,
                          presetQuery: "锁屏文字"),
            BeautifyEntry(id: "beauty.parallax", targetID: "dash.presets",
                          titleZH: "壁纸视差", titleEN: "Wallpaper Parallax",
                          symbol: "move.3d", channel: .mobileGestalt,
                          presetQuery: "壁纸视差"),
            BeautifyEntry(id: "beauty.hdrPhotoDisplay", targetID: "dash.presets",
                          titleZH: "HDR 照片显示", titleEN: "HDR Photo Display",
                          symbol: "photo", channel: .mobileGestalt,
                          presetQuery: "HDR 照片显示"),
            BeautifyEntry(id: "beauty.liquidGlass", targetID: "dash.presets",
                          titleZH: "液态玻璃低功耗渲染", titleEN: "Liquid Glass Low-Power Rendering",
                          symbol: "drop.fill", channel: .mobileGestalt,
                          presetQuery: "液态玻璃低功耗渲染"),
            BeautifyEntry(id: "beauty.bootChime", targetID: "dash.presets",
                          titleZH: "开关机提示音", titleEN: "Boot Chime",
                          symbol: "speaker.wave.2", channel: .mobileGestalt,
                          presetQuery: "开关机提示音"),
            BeautifyEntry(id: "beauty.globalRefresh", targetID: "page.globalRefresh",
                          titleZH: "全局高刷", titleEN: "Global High Refresh",
                          symbol: "bolt.fill", channel: .local, hardware: .highRefresh),
            BeautifyEntry(id: "beauty.duoAdaptation", targetID: "page.duoAdaptation",
                          titleZH: "Duo 全屏适配", titleEN: "Duo Full-Screen Adaptation",
                          symbol: "rectangle.expand.vertical", channel: .hotd0g,
                          isExperimental: true),
            BeautifyEntry(id: "beauty.funSpringBoard", targetID: "page.funSpringBoard",
                          titleZH: "SpringBoard 调整", titleEN: "SpringBoard Tweaks",
                          symbol: "switch.2", channel: .hotd0g,
                          isExperimental: true),
        ]),
        BeautifyGroup(id: "statusBarHome", titleZH: "状态栏与桌面", titleEN: "Status Bar & Home Screen", entries: [
            BeautifyEntry(id: "beauty.facetStatusBar", targetID: "page.facetStatusBar",
                          titleZH: "状态栏", titleEN: "Status Bar",
                          symbol: "antenna.radiowaves.left.and.right", channel: .hotd0g),
            BeautifyEntry(id: "beauty.homePreset", targetID: "page.homePreset",
                          titleZH: "桌面整套预设", titleEN: "Home Screen Presets",
                          symbol: "square.grid.3x3.fill", channel: .hotd0g),
            BeautifyEntry(id: "beauty.facetIconTheme", targetID: "page.facetIconTheme",
                          titleZH: "自定义图标", titleEN: "Custom App Icons",
                          symbol: "app.badge", channel: .hotd0g),
            BeautifyEntry(id: "beauty.iconThemeRepo", targetID: "page.iconThemeRepo",
                          titleZH: "在线图标主题", titleEN: "Online Icon Themes",
                          symbol: "paintpalette", channel: .hotd0g),
            BeautifyEntry(id: "beauty.facetBadges", targetID: "page.facetBadges",
                          titleZH: "应用角标", titleEN: "App Badges",
                          symbol: "bell.badge", channel: .hotd0g),
            BeautifyEntry(id: "beauty.controlCenterLayout", targetID: "page.controlCenterLayout",
                          titleZH: "控制中心布局", titleEN: "Control Center Layout",
                          symbol: "switch.2", channel: .hotd0g),
            BeautifyEntry(id: "beauty.homeOrganizer", targetID: "page.homeOrganizer",
                          titleZH: "主屏幕整理", titleEN: "Home Screen Organizer",
                          symbol: "square.grid.3x3", channel: .local),
            BeautifyEntry(id: "beauty.funHomeLayout", targetID: "page.funHomeLayout",
                          titleZH: "桌面布局备份", titleEN: "Home Screen Layout Backup",
                          symbol: "square.grid.3x3", channel: .hotd0g),
            BeautifyEntry(id: "beauty.facetRespring", targetID: "page.facetRespring",
                          titleZH: "SpringBoard 整理（刷新主屏幕）", titleEN: "Refresh SpringBoard",
                          symbol: "arrow.clockwise", channel: .hotd0g),
            BeautifyEntry(id: "beauty.facetWalletCard", targetID: "page.facetWalletCard",
                          titleZH: "钱包卡面", titleEN: "Wallet Card Face",
                          symbol: "creditcard", channel: .hotd0g),
        ]),
        BeautifyGroup(id: "lockScreen", titleZH: "锁屏与拨号", titleEN: "Lock Screen & Dialer", entries: [
            BeautifyEntry(id: "beauty.passcodeTheme", targetID: "page.passcodeTheme",
                          titleZH: "锁屏密码键盘主题", titleEN: "Passcode Keypad Theme",
                          symbol: "lock.rectangle.stack", channel: .hotd0g),
            BeautifyEntry(id: "beauty.dialerTheme", targetID: "page.dialerTheme",
                          titleZH: "拨号键盘主题", titleEN: "Dialer Keypad Theme",
                          symbol: "phone.circle", channel: .containerLease),
        ]),
        BeautifyGroup(id: "soundFont", titleZH: "声音与字体", titleEN: "Sounds & Fonts", entries: [
            BeautifyEntry(id: "beauty.funRingtone", targetID: "page.funRingtone",
                          titleZH: "系统铃声导入", titleEN: "System Ringtone Import",
                          symbol: "music.note", channel: .hotd0g),
            BeautifyEntry(id: "beauty.appSounds", targetID: "page.appSounds",
                          titleZH: "应用声音文件", titleEN: "App Sound Files",
                          symbol: "speaker.wave.2.fill", channel: .local),
            BeautifyEntry(id: "beauty.funCallTone", targetID: "page.funCallTone",
                          titleZH: "通话录音提示音静音", titleEN: "Call Recording Tone",
                          symbol: "speaker.slash", channel: .hotd0g),
            BeautifyEntry(id: "beauty.funFontInstaller", targetID: "page.funFontInstaller",
                          titleZH: "字体安装", titleEN: "Font Installer",
                          symbol: "textformat", channel: .local),
        ]),
        BeautifyGroup(id: "wallpaper", titleZH: "壁纸与创作", titleEN: "Wallpapers & Creation", entries: [
            // Decision A-乙 (2027-01-02): wallpaper & creation
            // are NOT re-listed here — the Create tab owns that
            // directory. This single row jumps to the tab; its
            // targetID is the wallpaper studio page, used only
            // as the in-stack fallback where no tab jump exists.
            BeautifyEntry(id: "beauty.creationStudio", targetID: "page.wallpaperStudio",
                          titleZH: "壁纸与创作", titleEN: "Wallpapers & Creation",
                          symbol: "paintpalette.fill", channel: .local,
                          opensCategory: .studio),
        ]),
    ]

    static var allEntries: [BeautifyEntry] { groups.flatMap(\.entries) }
}

// MARK: - Hardware knowledge (known sets only; unknown stays unknown)

enum BeautifyHardwareKnowledge {
    /// Models sold with a Dynamic Island. Identifiers not listed
    /// here and not in `knownNoDynamicIsland` are unknown (for
    /// example a future Duo), never guessed either way.
    static let dynamicIslandModels: Set<String> = [
        "iPhone15,2", "iPhone15,3",                       // 14 Pro / Max
        "iPhone15,4", "iPhone15,5",                       // 15 / Plus
        "iPhone16,1", "iPhone16,2",                       // 15 Pro / Max
        "iPhone17,1", "iPhone17,2", "iPhone17,3", "iPhone17,4", // 16 family
        "iPhone18,1", "iPhone18,2", "iPhone18,3", "iPhone18,4", // 17 / Air
    ]
    static let knownNoDynamicIsland: Set<String> = [
        "iPhone14,7", "iPhone14,8",                       // 14 / Plus
        "iPhone17,5",                                     // 16e
        "iPhone18,5",                                     // 17e
    ]
    /// Models sold with an always-on (LTPO) panel.
    static let alwaysOnModels: Set<String> = [
        "iPhone15,2", "iPhone15,3",
        "iPhone16,1", "iPhone16,2",
        "iPhone17,1", "iPhone17,2",
        "iPhone18,1", "iPhone18,2", "iPhone18,3", "iPhone18,4",
    ]
    static let knownNoAlwaysOn: Set<String> = [
        "iPhone14,7", "iPhone14,8",
        "iPhone15,4", "iPhone15,5",
        "iPhone17,3", "iPhone17,4", "iPhone17,5",
        "iPhone18,5",
    ]

    /// `true` known present, `false` known absent, `nil` unknown.
    static func dynamicIsland(identifier: String?) -> Bool? {
        guard let identifier else { return nil }
        if dynamicIslandModels.contains(identifier) { return true }
        if knownNoDynamicIsland.contains(identifier) { return false }
        return nil
    }

    static func alwaysOn(identifier: String?) -> Bool? {
        guard let identifier else { return nil }
        if alwaysOnModels.contains(identifier) { return true }
        if knownNoAlwaysOn.contains(identifier) { return false }
        return nil
    }
}

// MARK: - Availability evaluation (pure)

/// Everything the evaluator may look at. The probe fills this from
/// real readings; tests fill it by hand.
struct BeautifyEnvironment: Equatable, Sendable {
    /// iOS build string (e.g. "24C5049d"); nil when unreadable.
    var osBuild: String?
    /// `true`/`false` known, `nil` unknown.
    var dynamicIsland: Bool?
    var alwaysOn: Bool?
    /// Panel maximum refresh rate; nil when unreadable.
    var maximumRefreshRate: Int?
    /// A blobswap token is saved, or the package is unsandboxed.
    var tokenReady: Bool
    /// Wildcard certificate, or the signed bundle id matches this
    /// package — Facet works directly, no token needed.
    var directChannel: Bool
    /// Whether the actual MobileGestalt lease was granted when
    /// the probe ran (worse_query, or the GX D-layer route behind
    /// it): `true` granted, `false` denied, `nil` not probed.
    /// Only MobileGestalt-channel entries consult it — see
    /// `BeautifyEvaluator.availability`.
    var mgAccessAvailable: Bool? = nil
    /// Whether the Facet (hotd0g) channel actually granted a
    /// representative target when the probe ran (60000010, fix
    /// 3; probe corrected in 60000011): `true` granted, `false`
    /// measured failing, `nil` not probed. The measurement is
    /// FacetToolHost's own probe — a real `Hotd0g.grant` of the
    /// default probe path (Library/SpringBoard) — because that
    /// is the gate every Facet tool page itself applies.
    /// Hotd0g-channel entries consult it the same way
    /// MobileGestalt entries consult `mgAccessAvailable` —
    /// measured access, not the build number, is the verdict
    /// on iOS 27 builds.
    var facetAccessAvailable: Bool? = nil
    /// Whether the cross-app container route actually worked
    /// when the probe ran (60000011): a grant + listing of
    /// `/private/var/mobile/Containers/Data/Application`, the
    /// exact root AppGlass and the container tools open first.
    /// Container-lease entries consult this verdict. The
    /// 60000010 probe listed the bare `Containers` node instead
    /// — a directory no feature ever opens — and its failure
    /// on iOS 27.3.1 stamped every hotd0g/container entry
    /// system-blocked while the features themselves worked
    /// (device-verified: AppGlass opened, WeChat glass wrote).
    var containerAccessAvailable: Bool? = nil

    static let unchecked = BeautifyEnvironment(
        osBuild: nil, dynamicIsland: nil, alwaysOn: nil,
        maximumRefreshRate: nil, tokenReady: false, directChannel: false)
}

enum BeautifyAvailability: Equatable, Sendable {
    case available
    case needsToken(reason: String)
    case deviceUnsupported(reason: String)
    case systemBlocked(reason: String)

    var isAvailable: Bool { self == .available }

    var badgeTitle: String {
        switch self {
        case .available: return LilaCopy.localized("可用", "Available")
        case .needsToken: return LilaCopy.localized("需令牌", "Token Needed")
        case .deviceUnsupported: return LilaCopy.localized("设备不支持", "Unsupported Device")
        case .systemBlocked: return LilaCopy.localized("系统封堵", "Blocked by iOS")
        }
    }

    var reason: String? {
        switch self {
        case .available: return nil
        case .needsToken(let reason), .deviceUnsupported(let reason),
             .systemBlocked(let reason):
            return reason
        }
    }
}

enum BeautifyEvaluator {
    /// Precedence: a system block beats everything (no channel
    /// works), then known-missing hardware, then a missing token.
    /// Local entries are never blocked by the iOS build — wallpaper
    /// creation and font install keep working on 27.3 beta 2+.
    ///
    /// The build sentinel classifies the legacy worse_query
    /// mechanism. A MobileGestalt entry writes through the
    /// GestaltManager lease chain, where the D-layer fallback
    /// makes the actual lease the real check: on a gated build
    /// such an entry is blocked only when the probe could not
    /// grant live access either. The hotd0g and container-lease
    /// channels get the same measured treatment, each through
    /// its own route's probe (60000010, fix 3; routes separated
    /// in 60000011): hotd0g entries consult the Facet grant
    /// probe, container-lease entries the Data/Application
    /// listing. A gated build blocks an entry only when its
    /// own route was measured failing, and an unmeasured route
    /// says so in its reason instead of borrowing the legacy
    /// mechanism's verdict.
    static func availability(
        for entry: BeautifyEntry, in environment: BeautifyEnvironment
    ) -> BeautifyAvailability {
        // The measured verdict of the entry's OWN route.
        let routeMeasured: Bool?
        switch entry.channel {
        case .hotd0g: routeMeasured = environment.facetAccessAvailable
        case .containerLease: routeMeasured = environment.containerAccessAvailable
        case .local, .mobileGestalt: routeMeasured = nil
        }
        let routeWorks = (entry.channel == .hotd0g || entry.channel == .containerLease)
            && routeMeasured == true
        let sentinelBlocks = entry.channel != .local
            && VersionSentinel.gatesFunction(forBuild: environment.osBuild)
            && !(entry.channel == .mobileGestalt && environment.mgAccessAvailable == true)
            && !routeWorks
        if sentinelBlocks {
            switch VersionSentinel.state(forBuild: environment.osBuild) {
            case .blocked(let build):
                if (entry.channel == .hotd0g || entry.channel == .containerLease),
                   routeMeasured == nil {
                    return .systemBlocked(reason: LilaCopy.localized(
                        "当前系统构建 \(build) 已封堵旧访问通道，美化通道尚未实测，暂按不可用处理。",
                        "Build \(build) blocks the legacy access channel and the beautify channel has not been measured yet, so this is treated as unavailable for now."))
                }
                return .systemBlocked(reason: LilaCopy.localized(
                    "当前系统构建 \(build) 已封堵旧写入机制，且当前通道实测不可用。",
                    "Build \(build) blocks the legacy write mechanism, and the current access route was measured unavailable."))
            case .unknownBuild:
                return .systemBlocked(reason: LilaCopy.localized(
                    "未能读取系统构建号，无法确认写入机制是否被封堵，已按不可用处理。",
                    "The iOS build could not be read, so the write mechanism cannot be confirmed."))
            case .supported:
                break
            }
        }
        // The entry's own route was measured failing: the
        // badge must say so even when the build sentinel does
        // not gate this build. Falling through to .available
        // here is the badge/content split the glass page was
        // caught on — one verdict for the label, another for
        // the write path.
        if (entry.channel == .hotd0g || entry.channel == .containerLease),
           routeMeasured == false {
            return .systemBlocked(reason: LilaCopy.localized(
                "本条目使用的文件通道已实测不可用，写入不会生效。",
                "The file route this entry uses was measured unavailable; writes will not take effect."))
        }
        switch entry.hardware {
        case .none:
            break
        case .dynamicIsland:
            if environment.dynamicIsland == false {
                return .deviceUnsupported(reason: LilaCopy.localized(
                    "本机没有灵动岛硬件，开启能力标记也不会出现灵动岛。",
                    "This device has no Dynamic Island hardware."))
            }
        case .alwaysOn:
            if environment.alwaysOn == false {
                return .deviceUnsupported(reason: LilaCopy.localized(
                    "本机屏幕不支持常亮显示（无 LTPO 面板），开启标记效果未经验证。",
                    "This display has no always-on (LTPO) panel."))
            }
        case .highRefresh:
            if let rate = environment.maximumRefreshRate, rate < 120 {
                return .deviceUnsupported(reason: LilaCopy.localized(
                    "本机屏幕最高 \(rate)Hz，没有 120Hz 高刷可恢复。",
                    "This panel tops out at \(rate) Hz; there is no 120 Hz to restore."))
            }
        }
        if entry.channel == .hotd0g, !environment.tokenReady, !environment.directChannel {
            return .needsToken(reason: LilaCopy.localized(
                "需要先贴入 blobswap 令牌（随机包名证书），或改用通配/包名匹配证书直接使用。",
                "Paste a blobswap token first, or use a wildcard / matching-bundle certificate."))
        }
        return .available
    }

    /// What the detection card's core-write banner may say
    /// (60000010, fix 1). The old banner keyed only on
    /// `VersionSentinel.gatesFunction` — the legacy worse_query
    /// verdict — and printed "core writes are blocked" in red
    /// on builds where the GX route was measured working on
    /// the same page (27.3.1 device report: reads and writes
    /// succeeded under the red banner). Same merged discipline
    /// as `DiagnosticsEngine.diagnoseSentinel`: the build gate
    /// describes the legacy mechanism only; when a live route
    /// was measured, the measurement is the verdict; when it
    /// was not measured, the banner says unverified instead of
    /// borrowing the blocked verdict.
    enum CoreWriteBanner: Equatable, Sendable {
        /// Build does not gate the legacy mechanism: no banner.
        case none
        /// Gated build, live access measured working.
        case liveRouteWorks
        /// Gated build, live access measured failing.
        case measuredBlocked
        /// Gated build, live access not probed.
        case unverified
    }

    static func coreWriteBanner(in environment: BeautifyEnvironment) -> CoreWriteBanner {
        guard VersionSentinel.gatesFunction(forBuild: environment.osBuild) else {
            return .none
        }
        switch environment.mgAccessAvailable {
        case .some(true): return .liveRouteWorks
        case .some(false): return .measuredBlocked
        case .none: return .unverified
        }
    }

    /// Available first, unavailable sunk to the bottom; relative
    /// order inside each half is the catalog order (stable), so
    /// the page never reshuffles between visits.
    static func sorted(
        _ entries: [BeautifyEntry], in environment: BeautifyEnvironment
    ) -> [(entry: BeautifyEntry, availability: BeautifyAvailability)] {
        let evaluated = entries.enumerated().map { index, entry in
            (index: index, entry: entry,
             availability: availability(for: entry, in: environment))
        }
        return evaluated.sorted { left, right in
            if left.availability.isAvailable != right.availability.isAvailable {
                return left.availability.isAvailable
            }
            return left.index < right.index
        }.map { (entry: $0.entry, availability: $0.availability) }
    }

    /// Case-insensitive substring search over both titles and ids.
    static func matches(_ entry: BeautifyEntry, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return entry.titleZH.contains(needle)
            || entry.titleEN.range(of: needle, options: .caseInsensitive) != nil
            || entry.id.contains(needle)
            || entry.targetID.contains(needle)
    }
}

// MARK: - Display & signing classification (pure, unit-tested)

/// Which display the app is currently on, from the real screen
/// size. A Duo inner display is large and near-square; a Duo outer
/// display is indistinguishable from an ordinary phone screen, so
/// `phoneLike` never claims "not a Duo" — it says exactly that.
enum BeautifyDisplayKind: String, Equatable, Sendable {
    case innerLike
    case phoneLike
    case unknown

    var label: String {
        switch self {
        case .innerLike:
            return LilaCopy.localized("疑似 Duo 内屏（展开）", "Likely Duo inner display")
        case .phoneLike:
            return LilaCopy.localized("外屏或普通直板屏（无法区分）",
                                      "Outer or ordinary phone display")
        case .unknown:
            return LilaCopy.localized("无法确认", "Unknown")
        }
    }

    static func classify(width: Double, height: Double) -> BeautifyDisplayKind {
        guard width > 0, height > 0 else { return .unknown }
        let short = min(width, height)
        let long = max(width, height)
        // Inner displays: short side at iPad-mini scale and a
        // near-square aspect. Ordinary phones stay well under
        // 500 pt on the short side with a tall aspect.
        if short >= 600, long / short <= 1.45 { return .innerLike }
        if short < 500, long / short >= 1.6 { return .phoneLike }
        return .unknown
    }
}

/// Certificate classification from the signed entitlements, pure
/// so every certificate combination is unit-tested: wildcard,
/// matching bundle, random bundle, unreadable — each with and
/// without the HealthKit entitlement (health features need
/// `com.apple.developer.healthkit`; a random-bundle certificate
/// usually lacks it, which must read as 证书无健康权限， never as
/// available).
struct BeautifySigningClassification: Equatable, Sendable {
    var kind: String
    var bundleMatches: Bool?
    var directChannel: Bool
    var healthKitEntitlement: Bool?

    var healthKitLabel: String {
        switch healthKitEntitlement {
        case .some(true):
            return LilaCopy.localized("可用（证书含健康权限）",
                                      "Available (HealthKit entitlement present)")
        case .some(false):
            return LilaCopy.localized("证书无健康权限（健康功能不可用）",
                                      "No HealthKit entitlement on this certificate")
        case .none:
            return LilaCopy.localized("无法确认（签名信息未读取到）", "Unknown")
        }
    }
}

enum BeautifySigningClassifier {
    static func classify(
        bundleID: String,
        applicationIdentifier: String?,
        entitlementsReadable: Bool,
        healthKitEntitlement: Bool?,
        unsandboxed: Bool
    ) -> BeautifySigningClassification {
        let signedBundle = applicationIdentifier.flatMap { value -> String? in
            guard let dot = value.firstIndex(of: ".") else { return nil }
            return String(value[value.index(after: dot)...])
        }
        let wildcard = signedBundle?.contains("*") ?? false
        let matches = signedBundle.map { $0 == bundleID || wildcard }
        let kind: String
        if !entitlementsReadable || signedBundle == nil {
            kind = LilaCopy.localized("未读取到签名信息", "Signing info unread")
        } else if wildcard {
            kind = LilaCopy.localized("通配证书，可直接使用", "Wildcard certificate")
        } else if matches == true {
            kind = LilaCopy.localized("包名匹配证书，可直接使用",
                                      "Matching-bundle certificate")
        } else {
            kind = LilaCopy.localized(
                "随机包名证书（签名属于 \(signedBundle ?? "—")），需令牌",
                "Random-bundle certificate; token needed")
        }
        return BeautifySigningClassification(
            kind: kind,
            bundleMatches: matches,
            directChannel: wildcard || matches == true || unsandboxed,
            healthKitEntitlement: entitlementsReadable ? healthKitEntitlement : nil)
    }
}

// MARK: - Device probe (real readings only; unknown stays unknown)

struct BeautifyProbe: Equatable, Sendable {
    var environment: BeautifyEnvironment = .unchecked
    var modelName: String = ""
    var modelIdentifier: String?
    var systemVersion: String = ""
    var osBuild: String?
    var salesRegion: String?
    var maximumRefreshRate: Int?
    /// Signing summary lines, already localized.
    var certificateKind: String = ""
    var bundleMatches: Bool?
    var siriEntitlement: Bool?
    var packetTunnelEntitlement: Bool?
    /// Facet channel verdict from FacetToolHost's own probe —
    /// a real grant of the default probe path (60000010, fix 4;
    /// probe corrected in 60000011, see
    /// `BeautifyEnvironment.containerAccessAvailable`).
    /// `nil` = not probed.
    var facetAccessAvailable: Bool?
    /// Cross-app container route verdict: a grant + listing of
    /// the Data/Application root the container tools open
    /// (60000011). Drives the detection card's container mark
    /// and the container-lease catalog entries. `nil` = not
    /// probed.
    var containerAccessAvailable: Bool?
    /// HealthKit entitlement on the signing certificate; health
    /// features are unavailable without it.
    var healthKitEntitlement: Bool?
    var healthKitLabel: String = ""
    /// Current display size in points and its Duo inner/outer
    /// classification from the real screen bounds.
    var displayWidth: Double = 0
    var displayHeight: Double = 0
    var displayKind: BeautifyDisplayKind = .unknown
    var tokenSaved: Bool = false
    var channelConnected: Bool?
    var localDevVPNInstalled: Bool?
    var localDevVPNTunnelAnswers: Bool?
    /// Apple Watch pairing via WatchConnectivity (health module
    /// reads watch heart rate / HRV / sleep through HealthKit
    /// next stage; a Watch app/complication is signing-limited
    /// and labelled as such there).
    var watchPaired: Bool?

    var isProbed: Bool { !modelName.isEmpty }

    /// No verdict from the default placeholder. In particular, an unknown
    /// build before the first measurement is not a measured OS restriction.
    func showsVerdict(for entry: BeautifyEntry) -> Bool {
        isProbed || (entry.channel == .local && entry.hardware == .none)
    }
}

enum BeautifyProber {
    /// Reads everything the detection card shows. Runs off the
    /// main actor except the URL-scheme queries and screen read,
    /// which hop back. No writes anywhere: token consumption is
    /// the same read the Facet pages already perform on open.
    @MainActor
    static func probe(salesRegion: String?) async -> BeautifyProbe {
        let identity = LilaDeviceIdentity.current
        var result = BeautifyProbe()
        result.modelName = identity.marketingName
        result.modelIdentifier = identity.modelIdentifier
        result.systemVersion = identity.systemVersion
        // `systemBuild` falls back to a localized "Unavailable"
        // label; only a parseable Apple build token counts as a
        // reading, anything else is unknown (never supported).
        result.osBuild = VersionSentinel.parse(identity.systemBuild) == nil
            ? nil : identity.systemBuild
        result.salesRegion = salesRegion
        let rate = UIScreen.main.maximumFramesPerSecond
        result.maximumRefreshRate = rate > 0 ? rate : nil
        let bounds = UIScreen.main.bounds
        result.displayWidth = Double(bounds.width)
        result.displayHeight = Double(bounds.height)
        result.displayKind = BeautifyDisplayKind.classify(
            width: result.displayWidth, height: result.displayHeight)
        // The only useful signal here is the loopback endpoint itself.
        async let loopback = DVTLoopbackProbe.probe()
        // isPaired is only valid after activation; the health
        // page activates the session. Before that, unknown —
        // never a guessed false.
        result.watchPaired = WCSession.isSupported()
            && WCSession.default.activationState == .activated
            ? WCSession.default.isPaired : nil

        let signing = await Task.detached(priority: .utility) { readSigning() }.value
        guard !Task.isCancelled else { return result }
        result.certificateKind = signing.kind
        result.bundleMatches = signing.bundleMatches
        result.siriEntitlement = signing.siri
        result.packetTunnelEntitlement = signing.packetTunnel
        result.healthKitEntitlement = signing.classification.healthKitEntitlement
        result.healthKitLabel = signing.classification.healthKitLabel
        result.tokenSaved = !Hotd0g.savedTokenStrings.isEmpty
        let channel = await Task.detached(priority: .utility) { () -> Bool in
            Hotd0g.consumeSavedTokens()
            return Hotd0g.connect()
        }.value
        result.channelConnected = channel
        guard !Task.isCancelled else { return result }

        // The actual MobileGestalt lease verdict, probed off the
        // main actor like the other channel checks: on a
        // sentinel-gated build this is what releases the
        // MobileGestalt-channel badges (and only those).
        let mgAccess = await Task.detached(priority: .utility) {
            DeviceAccessProvider.liveAccessAvailable
        }.value
        // The Facet channel verdict (60000010, fix 3/4; probe
        // corrected in 60000011): FacetToolHost's own probe —
        // a real grant of the default probe path
        // (Library/SpringBoard), the same gate every Facet
        // tool page applies on open. The 60000010 probe listed
        // the bare Containers node instead: no feature opens
        // that directory, its listing fails on iOS 27.3.1 for
        // reasons unrelated to the Facet grant, and the false
        // verdict stamped every hotd0g/container catalog entry
        // system-blocked on devices where the Facet pages
        // themselves opened and wrote fine.
        let probePath = FacetModuleModel.defaultProbePath
        let facetAccess = await Task.detached(priority: .utility) { () -> Bool in
            do {
                try Hotd0g.grant(probePath)
                return true
            } catch {
                return false
            }
        }.value
        result.facetAccessAvailable = facetAccess
        // The container route verdict (60000011): a grant +
        // listing of the Data/Application root — the exact
        // first step AppGlass and the container tools perform
        // (AppGlassStore.containersRoot). Drives the
        // container-lease catalog entries and the detection
        // card's container mark.
        let containerAccess = await Task.detached(priority: .utility) { () -> Bool in
            Hotd0g.listDirectoryDetailed(
                "/private/var/mobile/Containers/Data/Application").error == nil
        }.value
        result.containerAccessAvailable = containerAccess
        result.localDevVPNTunnelAnswers = await loopback
        result.environment = BeautifyEnvironment(
            osBuild: result.osBuild,
            dynamicIsland: BeautifyHardwareKnowledge.dynamicIsland(
                identifier: identity.modelIdentifier),
            alwaysOn: BeautifyHardwareKnowledge.alwaysOn(
                identifier: identity.modelIdentifier),
            maximumRefreshRate: result.maximumRefreshRate,
            tokenReady: result.tokenSaved || Hotd0g.isUnsandboxed,
            directChannel: signing.directChannel,
            mgAccessAvailable: mgAccess,
            facetAccessAvailable: facetAccess,
            containerAccessAvailable: containerAccess)
        return result
    }

    private struct SigningReading: Sendable {
        var classification: BeautifySigningClassification
        var siri: Bool?
        var packetTunnel: Bool?
        var kind: String { classification.kind }
        var bundleMatches: Bool? { classification.bundleMatches }
        var directChannel: Bool { classification.directChannel }
    }

    /// Same entitlement reading as the signing health check,
    /// summarized for the detection card: certificate kind
    /// （通配 / 包名匹配 / 随机包名）, bundle-id consistency, and the
    /// Siri / packet-tunnel / HealthKit entitlements. Container
    /// access is NOT read from entitlements — no signing carries
    /// a key for it — it is measured by the Facet probe instead
    /// (60000010, fix 4). Classification itself is the pure,
    /// unit-tested `BeautifySigningClassifier`.
    private static func readSigning() -> SigningReading {
        var entitlements: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable, options: .mappedIfSafe) {
            entitlements = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        let classification = BeautifySigningClassifier.classify(
            bundleID: Bundle.main.bundleIdentifier ?? "",
            applicationIdentifier: entitlements?["application-identifier"] as? String,
            entitlementsReadable: entitlements != nil,
            healthKitEntitlement: entitlements == nil ? nil
                : (entitlements?["com.apple.developer.healthkit"] as? Bool ?? false),
            unsandboxed: Hotd0g.isUnsandboxed)
        let networkExtension = entitlements?[
            "com.apple.developer.networking.networkextension"] as? [String]
        return SigningReading(
            classification: classification,
            siri: entitlements?["com.apple.developer.siri"] as? Bool,
            packetTunnel: entitlements == nil ? nil
                : (networkExtension?.contains("packet-tunnel-provider") ?? false))
    }
}

// MARK: - Shared probe cache (cross-open freshness)

/// The full probe is expensive — it consumes saved tokens
/// and opens channel connections — so re-entering the page
/// must not re-run it every time (the previous page probed
/// on every open and held its 20-second cache in per-instance
/// state, which died with the page). The last measured probe
/// is shared process-wide with a freshness window; inside
/// the window the page adopts it as-is, and only the manual
/// re-check (or a stale cache) probes again.
@MainActor
enum BeautifyProbeStore {
    static var cachedProbe: BeautifyProbe?
    static var cachedUptime: TimeInterval?
    /// Ten minutes: long enough that hopping in and out of
    /// the page never re-probes, short enough that a channel
    /// change is picked up on a later visit without a manual
    /// re-check.
    static let freshnessWindow: TimeInterval = 600

    static func freshProbe(now: TimeInterval) -> BeautifyProbe? {
        guard let cachedProbe, let cachedUptime,
              now - cachedUptime < freshnessWindow else { return nil }
        return cachedProbe
    }

    static func store(_ probe: BeautifyProbe, at uptime: TimeInterval) {
        cachedProbe = probe
        cachedUptime = uptime
    }
}

// MARK: - Page

struct AuroraBeautifyView: View {
    @EnvironmentObject private var model: GestaltManager
    @EnvironmentObject private var supportCenter: FeatureSupportCenter
    @Environment(\.auroraSelectCategory) private var selectCategory
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @State private var probe = BeautifyProbe()
    @State private var probing = false
    @State private var lastProbeTime: TimeInterval?
    @State private var probeRequest = UUID()
    @State private var query = ""
    /// Evaluated rows per group, recomputed only when the probe
    /// or the search query changes — never per render or scroll
    /// frame. The page itself is one LazyVStack of plain rows
    /// inside a single glass panel per group (no per-row glass,
    /// no images to decode), so scrolling stays cheap.
    @State private var evaluated: [String: [(entry: BeautifyEntry,
                                              availability: BeautifyAvailability)]] = [:]

    private func reevaluate() {
        var next: [String: [(entry: BeautifyEntry,
                              availability: BeautifyAvailability)]] = [:]
        for group in BeautifyCatalog.groups {
            let visible = group.entries.filter {
                BeautifyEvaluator.matches($0, query: query)
            }
            // Static catalog order, always: the final-form page
            // never reshuffles rows by availability (an
            // unavailable row greys in place with its badge
            // instead of sinking), and before the first probe
            // lands the unchecked environment's fail-closed
            // verdicts must not reorder anything either. The
            // per-entry availability is still computed — the
            // preset anchors' badges are translated from it.
            next[group.id] = visible.map {
                (entry: $0,
                 availability: BeautifyEvaluator.availability(for: $0, in: probe.environment))
            }
        }
        evaluated = next
    }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.large) {
                detectionCard
                if !searching {
                    favoritesSection
                    recentSection
                }
                ForEach(BeautifyCatalog.groups) { group in
                    groupSection(group)
                }
            }
            .padding(LilaSpacing.large)
            .lilaContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .lilaRefreshRateHint()
        .lilaPageBackground()
        .navigationTitle(LilaCopy.localized("美化中心", "Beautify Center"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query,
                    prompt: LilaCopy.localized("搜索美化功能", "Search beautify features"))
        .onChange(of: query) { _, _ in reevaluate() }
        .task(id: probeRequest) {
            if evaluated.isEmpty { reevaluate() }
            if probe.isProbed {
                // A re-check tap cleared lastProbeTime: that is
                // the one path that always probes again.
                if lastProbeTime == nil { await refreshProbe() }
                return
            }
            // First open in this page instance: adopt the
            // shared cached probe while it is fresh instead of
            // running the full probe again (probe-frequency
            // rule: entering and leaving the page never
            // re-probes inside the freshness window).
            if let cached = BeautifyProbeStore.freshProbe(
                now: ProcessInfo.processInfo.systemUptime) {
                probe = cached
                lastProbeTime = BeautifyProbeStore.cachedUptime
                feedSupportCenter()
                reevaluate()
                return
            }
            await refreshProbe()
        }
    }

    private func refreshProbe() async {
        guard !probing else { return }
        probing = true
        // The sales region is the value as read from the device
        // snapshot, never the staged preview (which reads LL once
        // an unlock is staged).
        let region = model.snapshot?.document.extra[GestaltKeys.regionCode] as? String
        let measured = await BeautifyProber.probe(salesRegion: region)
        probing = false
        guard !Task.isCancelled else { return }
        probe = measured
        lastProbeTime = ProcessInfo.processInfo.systemUptime
        if let lastProbeTime {
            BeautifyProbeStore.store(measured, at: lastProbeTime)
        }
        feedSupportCenter()
        reevaluate()
    }

    /// The probe's measured channel verdicts go INTO the
    /// shared support centre, whose states are the one badge
    /// source every surface (this page's rows included) reads.
    private func feedSupportCenter() {
        supportCenter.noteBeautifyProbe(
            facetAccessAvailable: probe.environment.facetAccessAvailable,
            containerAccessAvailable: probe.environment.containerAccessAvailable)
    }

    // MARK: Detection card

    private var detectionCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.small) {
                HStack(spacing: LilaSpacing.small) {
                    LilaSectionHeader(title: LilaCopy.localized("设备检测", "Device Check"))
                    if probing {
                        ProgressView().controlSize(.small)
                    }
                    Button {
                        lastProbeTime = nil
                        probeRequest = UUID()
                    } label: {
                        Label(LilaCopy.localized("重新检测", "Re-check"),
                              systemImage: "arrow.clockwise")
                            .font(.subheadline)
                            .frame(minHeight: LilaSpacing.minTapTarget)
                    }
                    .accessibilityIdentifier("beautify-recheck")
                    .disabled(probing)
                }
                if probe.isProbed {
                    // Status band (final form): ONE summary
                    // line — model, system, the channel verdict
                    // and the container mark — plus the
                    // core-write banner and a details link to
                    // the device page. The old disclosure list
                    // (sales region, hardware, display,
                    // certificate, HealthKit, Watch, loopback,
                    // installed apps) duplicated the device
                    // detail page and other features' homes;
                    // it is not repeated here.
                    detectionRow(LilaCopy.localized("设备摘要", "Summary"),
                                 statusSummary)
                    coreWriteBannerView
                    if let diagnostics = LilaFeatureRegistry.feature(id: "page.deviceDiagnostics") {
                        AuroraFeatureLink(feature: diagnostics, pressKind: .row) {
                            Label(LilaCopy.localized("查看明细", "View details"),
                                  systemImage: "list.bullet.rectangle")
                                .font(.subheadline.weight(.medium))
                                .frame(minHeight: LilaSpacing.minTapTarget)
                        }
                        .accessibilityIdentifier("beautify-status-details")
                    }
                } else {
                    Text(LilaCopy.localized("正在检测设备…", "Checking this device…"))
                        .font(.subheadline)
                        .foregroundStyle(LilaColors.muted)
                }
            }
        }
        .accessibilityIdentifier("beautify-detection-card")
    }

    /// The core-write banner, driven by the pure
    /// `BeautifyEvaluator.coreWriteBanner` verdict (60000010,
    /// fix 1): measured live access outranks the build-number
    /// verdict, and an unmeasured route reads "unverified",
    /// never "blocked".
    @ViewBuilder
    private var coreWriteBannerView: some View {
        switch BeautifyEvaluator.coreWriteBanner(in: probe.environment) {
        case .none:
            EmptyView()
        case .liveRouteWorks:
            Label(LilaCopy.localized(
                "旧写入机制已被此系统构建封堵，但新通道实测可用，核心写入正常。",
                "The legacy write mechanism is blocked on this build, but the current access route was measured working; core writes are available."),
                systemImage: "checkmark.shield")
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
        case .measuredBlocked:
            Label(LilaCopy.localized(
                "当前系统已封堵旧写入机制，且新通道实测不可用。写入类功能暂不可用，本地创作类不受影响。",
                "This iOS build blocks the legacy write mechanism, and the current access route was measured unavailable. Write features are unavailable for now; local creation is unaffected."),
                systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(LilaColors.error)
                .fixedSize(horizontal: false, vertical: true)
        case .unverified:
            Label(LilaCopy.localized(
                "核心写入通道未验证：旧机制已被此系统构建封堵，新通道尚未实测，写入是否可用以各功能页的实测结果为准。",
                "Core write access is unverified: the legacy mechanism is blocked on this build and the current route has not been measured yet; each feature page's own measurement decides."),
                systemImage: "questionmark.circle")
                .font(.subheadline)
                .foregroundStyle(LilaColors.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detectionRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.medium) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
                .frame(width: 132, alignment: .leading)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(LilaColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func yesNoUnknown(_ value: Bool?, yes: String, no: String) -> String {
        switch value {
        case .some(true): return yes
        case .some(false): return no
        case .none: return LilaCopy.localized("无法确认", "Unknown")
        }
    }

    private func mark(_ value: Bool?) -> String {
        yesNoUnknown(value, yes: "✓", no: "✗")
    }

    /// The status band's one summary line: model · system ·
    /// the channel verdict (the same core-write banner
    /// verdict the banner below renders) · the container
    /// mark. The container mark is the container route's
    /// measured verdict (60000011): a grant + listing of the
    /// Data/Application root the container tools open —
    /// three-state: ✓ measured working, ✗ measured failing,
    /// 无法确认 when the probe has not run. (60000010's fix 4
    /// sourced it from the Facet verdict, which was itself
    /// the bare-Containers listing; both are now measured on
    /// their own routes.)
    private var statusSummary: String {
        let build = probe.osBuild
            ?? LilaCopy.localized("构建号未读取到", "build unread")
        let channel: String
        switch BeautifyEvaluator.coreWriteBanner(in: probe.environment) {
        case .none:
            channel = LilaCopy.localized("核心写入通道正常", "core write channel normal")
        case .liveRouteWorks:
            channel = LilaCopy.localized("新通道实测可用", "current route measured working")
        case .measuredBlocked:
            channel = LilaCopy.localized("写入通道实测不可用", "write route measured unavailable")
        case .unverified:
            channel = LilaCopy.localized("写入通道未验证", "write route unverified")
        }
        return "\(probe.modelName) · iOS \(probe.systemVersion)（\(build)） · \(channel) · "
            + LilaCopy.localized("容器", "Container") + " \(mark(probe.containerAccessAvailable))"
    }

    // MARK: Favorites / recent (shared stores, beautify-filtered)

    /// The beautify directory's own target set. The hub's
    /// shortcut sections resolve the SHARED stores, so without
    /// this filter they would list every feature the user ever
    /// favorited or opened anywhere in the app; the sections
    /// show only this directory's targets. (The hub's own id
    /// resolves to page.beautify, which is not a target, and
    /// the destination exclusion below drops it regardless.)
    private static let beautifyTargetIDs = Set(BeautifyCatalog.allEntries.map(\.targetID))

    @ViewBuilder
    private var favoritesSection: some View {
        // This page is the beautify hub (page.beautify): the
        // shared stores can contain the hub itself, which must
        // never appear as its own child row — the assembly-layer
        // exclusion in the registry handles it. On top of that
        // exclusion the rows are filtered to this directory's
        // own targets.
        let favorites = LilaFeatureRegistry.features(
            ids: LilaUsageStore.decode(favoritesRaw),
            excludingDestination: .beautify)
            .filter { Self.beautifyTargetIDs.contains($0.id) }
        if !favorites.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: LilaCopy.localized("收藏", "Favorites"))
                featureRows(favorites)
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        // Same hub rule as favorites above: opening this page
        // records page.beautify in the recent store, so without
        // the exclusion the hub would list itself here and push
        // another copy of this page on every tap. Same
        // beautify-only filter as favorites, on the same
        // exclusion entry point.
        let recent = LilaFeatureRegistry.features(
            ids: LilaUsageStore.decode(recentRaw),
            excludingDestination: .beautify)
            .filter { Self.beautifyTargetIDs.contains($0.id) }
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: LilaCopy.localized("最近使用", "Recent"))
                featureRows(recent)
            }
        }
    }

    private func featureRows(_ features: [LilaFeature]) -> some View {
        LilaGlassCard {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                    AuroraFeatureLink(feature: feature, pressKind: .row) {
                        HStack(spacing: LilaSpacing.medium) {
                            LilaFeatureGlyph(symbol: feature.systemImage, size: 32)
                            Text(feature.displayName)
                                .font(LilaTypography.body)
                                .foregroundStyle(LilaColors.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .font(.footnote)
                                .foregroundStyle(LilaColors.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget,
                               alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("beautify-shortcut.\(feature.id)")
                    if index < features.count - 1 {
                        Divider().padding(.leading, 44)
                    }
                }
            }
        }
    }

    // MARK: Groups

    @ViewBuilder
    private func groupSection(_ group: BeautifyGroup) -> some View {
        let rows = evaluated[group.id] ?? []
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: group.title)
                LilaGlassCard {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.entry.id) { index, row in
                            entryRow(row.entry, availability: row.availability)
                            if index < rows.count - 1 {
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                }
            }
            .accessibilityIdentifier("beautify-group.\(group.id)")
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: BeautifyEntry,
                          availability: BeautifyAvailability) -> some View {
        if let category = entry.opensCategory, let selectCategory {
            // Tab-jump row (the wallpaper row): its destination
            // is the Create tab itself, not a page in this
            // stack.
            Button {
                selectCategory(category)
            } label: {
                entryContent(entry, availability: availability)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("beautify-entry.\(entry.id)")
        } else if let feature = LilaFeatureRegistry.feature(id: entry.targetID) {
            // Preset anchors carry their presetMatch so the
            // link lands on their own switch on the preset
            // page — the same route global search takes.
            AuroraFeatureLink(feature: linkedFeature(feature, for: entry),
                              pressKind: .row) {
                entryContent(entry, availability: availability)
            }
            .accessibilityIdentifier("beautify-entry.\(entry.id)")
        } else {
            entryContent(entry, availability: availability)
                .accessibilityIdentifier("beautify-entry.\(entry.id)")
        }
    }

    /// The feature a row links to, with the row's preset
    /// anchor attached when it carries one. Computed by a
    /// plain function, outside the view builder: a builder
    /// branch may only produce views, so the mutation that
    /// prepares the link target cannot live inside one.
    private func linkedFeature(_ feature: LilaFeature,
                               for entry: BeautifyEntry) -> LilaFeature {
        var linked = feature
        if let query = entry.presetQuery {
            linked.presetMatch = LilaFeature.PresetMatch(
                query: query, title: entry.titleZH)
        }
        return linked
    }

    private func entryContent(_ entry: BeautifyEntry,
                              availability: BeautifyAvailability) -> some View {
        HStack(alignment: .top, spacing: LilaSpacing.medium) {
            LilaFeatureGlyph(symbol: entry.symbol, size: 32)
            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                HStack(spacing: LilaSpacing.small) {
                    Text(entry.title)
                        .font(LilaTypography.body.weight(.medium))
                        .foregroundStyle(LilaColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if entry.opensCategory != nil {
                        // A tab jump, not a feature: no badge.
                        EmptyView()
                    } else if entry.presetQuery != nil {
                        // Anchor rows: the centre translates the
                        // evaluator's measured verdict into the
                        // shared support state; before the probe
                        // lands the row says 检查中 instead.
                        if probe.showsVerdict(for: entry) {
                            FeatureSupportBadgeView(state: FeatureSupportResolver.state(
                                forBeautifyAvailability: availability))
                        } else {
                            Text(LilaCopy.localized("检测中", "Checking")).font(.caption)
                                .foregroundStyle(LilaColors.muted)
                        }
                    } else {
                        // The single badge source: the shared
                        // support centre's state for the target,
                        // exactly as Home and the tool directory
                        // render it.
                        FeatureSupportBadgeView(featureID: entry.targetID)
                    }
                }
                Text(supportNote(for: entry))
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.medium))
                .foregroundStyle(LilaColors.muted)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
        .padding(.vertical, LilaSpacing.small)
        .contentShape(Rectangle())
        .opacity(entry.presetQuery != nil && probe.showsVerdict(for: entry)
                 && !availability.isAvailable ? 0.82 : 1)
    }

    /// The row's fixed subtitle: support scope + channel, in
    /// small print — what the feature rides and what hardware
    /// it needs, never a verdict (verdicts live in the badge).
    private func supportNote(for entry: BeautifyEntry) -> String {
        var parts: [String] = []
        switch entry.channel {
        case .local:
            parts.append(LilaCopy.localized("本地功能", "On-device"))
        case .mobileGestalt:
            parts.append(LilaCopy.localized("系统预设开关", "System preset switch"))
        case .hotd0g:
            parts.append(LilaCopy.localized("文件通道", "File channel"))
        case .containerLease:
            parts.append(LilaCopy.localized("文件通道 · 应用容器", "File channel · app container"))
        }
        switch entry.hardware {
        case .dynamicIsland:
            parts.append(LilaCopy.localized("需要灵动岛机型", "Needs a Dynamic Island model"))
        case .alwaysOn:
            parts.append(LilaCopy.localized("需要常亮显示机型", "Needs an always-on display model"))
        case .highRefresh:
            parts.append(LilaCopy.localized("需要高刷屏幕", "Needs a high-refresh display"))
        case .none:
            break
        }
        if entry.presetQuery != nil {
            parts.append(LilaCopy.localized("点按直达对应开关", "Opens its own switch"))
        }
        if entry.opensCategory != nil {
            parts.append(LilaCopy.localized("前往创作页", "Goes to the Create tab"))
        }
        if entry.isExperimental {
            parts.append(LilaCopy.localized("实验功能", "Experimental"))
        }
        return parts.joined(separator: " · ")
    }
}
