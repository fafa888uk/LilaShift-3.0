// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora: the single feature registry (task book §12).
//
// Every Aurora surface — the five tabs, global search, favorites,
// recent use and the home quick actions — reads THIS registry and
// nothing else. Catalog features are generated from the existing
// `FeatureCatalog` (the app's single catalog since 5.0), so a
// feature added there appears here automatically and the two lists
// can never drift apart. Features from lines that have landed
// (Network Hub 5.2.0 and the OTA Update Center 5.3.0, both
// integrated in 5.4.0) are registered as `.available` with their
// real routes; anything still in flight stays `.inDevelopment`
// with an honest status — never presented as available,
// connected or finished.
import Foundation

/// The five Aurora top-level categories (task book §4).
enum LilaCategory: String, CaseIterable, Identifiable, Sendable {
    case home
    case tools
    case network
    case studio
    case profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return AL("Home")
        case .tools: return AL("Tools")
        case .network: return AL("Network")
        case .studio: return LilaCopy.localized("创作", "Create")
        case .profile: return LilaCopy.localized("我的", "Profile")
        }
    }

    // Tab icons are all filled symbols at matching weight (design
    // plan 3.4). Exception on record: SF Symbols has no filled
    // `network` variant, so the network tab uses the filled globe
    // (`globe.americas.fill`), whose visual weight matches the
    // neighbouring filled symbols.
    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        case .network: return "globe.americas.fill"
        case .studio: return "paintpalette.fill"
        case .profile: return "person.crop.circle.fill"
        }
    }
}

/// One registered feature. `routeID` is the stable routing key:
/// a `DashboardV3Destination` raw value for catalog pages, a
/// `classic:`-prefixed tab key for classic-interface pages, or an
/// `aurora:`-prefixed key for Aurora-native pages. The detail page
/// resolves it; nothing here pretends a route exists when it does
/// not (in-development features carry `.inDevelopment` status and
/// no classic route).
struct LilaFeature: Identifiable, Equatable, Sendable {
    let id: String
    let nameZH: String
    let nameEN: String
    let summary: String
    let keywords: [String]
    /// Lowercase initials for initials search (English word initials
    /// for catalog pages, pinyin initials for Aurora-native entries,
    /// e.g. "wlzx" for 网络中心).
    let initials: String
    let category: LilaCategory
    let systemImage: String
    let routeID: String
    let status: LilaFeatureStatus
    let risk: LilaRiskLevel
    /// Short compatibility note (already localized), or nil.
    let compatibility: String?

    /// Search context is transient. Recents, favorites and shortcuts still
    /// store the single canonical catalog id, never a user's query.
    struct PresetMatch: Equatable, Sendable {
        let query: String
        let title: String
    }
    var presetMatch: PresetMatch? = nil

    var displayName: String {
        guard let presetMatch else { return nameZH }
        return LilaCopy.localized("预设 · ", "Preset · ") + presetMatch.title
    }

    fileprivate var searchTerms: [String] {
        ([displayName, nameZH, nameEN, id, initials] + keywords + LilaFeatureRegistry.synonyms(for: id))
            .map(LilaFeatureRegistry.searchKey)
    }
}

enum LilaFeatureRegistry {
    /// All registered features: catalog-generated first (in catalog
    /// order), then the Aurora-native and in-development entries.
    /// Language-keyed cache: names/summaries are localized at build
    /// time, so a manual language switch rebuilds the registry
    /// instead of serving the launch language until restart.
    private struct SearchEntry {
        let exact: Set<String>
        let terms: [String]
        var presets: [PresetSearchEntry] = []
    }

    /// Keep each preset independent. In particular, two words found in
    /// two different controls must not produce one fictional search hit.
    private struct PresetSearchEntry {
        let title: String
        let terms: [String]

        init(_ item: FeatureCatalogItem) {
            title = LilaCopy.localized(item.chineseName, item.englishTitle)
            terms = item.presetSearchTerms
        }
    }

    private struct Cache {
        var language: String?
        var all: [LilaFeature] = []
        var visible: [LilaFeature] = []
        var byID: [String: LilaFeature] = [:]
        var byCategory: [LilaCategory: [LilaFeature]] = [:]
        var searchIndex: [String: SearchEntry]? = nil
    }
    private static let cacheLock = NSLock()
    private static var cache = Cache()

    private static func refreshCacheIfNeeded() {
        let language = LilaLanguage.selected
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard cache.language != language else { return }
        let all = catalogFeatures + extraFeatures
        let visible = all.filter { aliases[$0.id] == nil }
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        cache = Cache(language: language, all: all, visible: visible, byID: byID,
                      byCategory: Dictionary(grouping: visible, by: \.category))
    }

    static var all: [LilaFeature] {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache.all
    }

    static func features(in category: LilaCategory) -> [LilaFeature] {
        byCategory[category] ?? []
    }

    // Keep all original registrations for compatibility and inventory.
    // Only the canonical entry is listed; an old ID still opens that entry.
    static let aliases: [String: String] = [
        "dash.dvtLocation": "page.dvtLocation",
        "classic.backups": "page.backups",
        "extra.nodeSubscription": "extra.networkHub",
        "extra.studio": "page.wallpaperStudio",
        "page.liveCharts": "page.resourceMonitor",
        // Consolidation, not a rename (2027-01-02): the health
        // center no longer stands as its own entry — health data
        // lives inside the Watch area, whose health section hosts
        // the health page. The old id stays registered (its
        // catalog entry keeps generating it, so its search terms
        // fold into the Watch entry) and now opens the Watch hub;
        // favorites, recent use, stored shortcuts and stored
        // tool orders holding the old id land there too, never on
        // a dead route. Load-bearing: removing this line would
        // resurrect the standalone health entry in listings.
        "page.healthCenter": "page.watchPairing",
        // Consolidation (2027-01-02): the W10 wallet-card page
        // and the Facet wallet-card page are two surfaces for
        // the same job — replacing a Wallet card's artwork.
        // The Facet page is the one the directory and the
        // beautify centre list; the W10 id now resolves to it,
        // so any stored reference lands on the single wallet
        // entry instead of a second, divergent one.
        "page.walletCardSkin": "page.facetWalletCard",
    ]

    static var visible: [LilaFeature] {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache.visible
    }
    private static var byID: [String: LilaFeature] {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache.byID
    }
    private static var byCategory: [LilaCategory: [LilaFeature]] {
        refreshCacheIfNeeded()
        cacheLock.lock(); defer { cacheLock.unlock() }
        return cache.byCategory
    }
    private static var searchIndex: [String: SearchEntry] {
        refreshCacheIfNeeded()
        cacheLock.lock()
        if let index = cache.searchIndex { cacheLock.unlock(); return index }
        let captured = cache
        cacheLock.unlock()

        // Only search needs folding and synonyms. Never hold the shared
        // registry lock during indexing or block normal navigation on it.
        let aliasIDsByTarget = Dictionary(grouping: aliases.keys.sorted(), by: canonicalID)
        var index = [String: SearchEntry]()
        index.reserveCapacity(captured.visible.count)
        for feature in captured.visible {
            if Task.isCancelled { return [:] }
            let otherIDs = aliasIDsByTarget[feature.id] ?? []
            let names = [feature.displayName, feature.nameEN, feature.id] + otherIDs
            let terms = feature.searchTerms + otherIDs.compactMap { captured.byID[$0] }.flatMap(\.searchTerms)
            var entry = SearchEntry(exact: Set(names.map(searchKey)), terms: terms)
            if feature.id == "dash.presets" {
                entry.presets = FeatureCatalog.presetItems.map(PresetSearchEntry.init)
            }
            index[feature.id] = entry
        }
        cacheLock.lock()
        if cache.language == captured.language { cache.searchIndex = index }
        cacheLock.unlock()
        return index
    }

    static func canonicalID(_ id: String) -> String {
        aliases[id] ?? id
    }

    static func feature(id: String) -> LilaFeature? {
        byID[canonicalID(id)]
    }

    static func canonicalIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.map(canonicalID).filter { seen.insert($0).inserted }
    }

    static func features(ids: [String]) -> [LilaFeature] {
        // Resolve one consistent language snapshot for the entire directory.
        let index = byID
        return canonicalIDs(ids).compactMap { index[$0] }
    }

    /// Hub pages are registry features themselves, and the shared
    /// favorites / recent stores legitimately contain the hub's
    /// own id (opening the hub records it). A hub assembling its
    /// child rows from those stores must never list its own
    /// route: tapping it would push the same page again without
    /// bound. Hub shortcut sections resolve through here so the
    /// rule lives in the assembly layer, not in per-page ad-hoc
    /// filters. Exclusion is by destination, so alias ids that
    /// resolve to the hub are excluded along with the hub's own
    /// id. (Same shape as the network catalog excluding its own
    /// root in `LilaToolDirectory.networkTools`.)
    static func features(ids: [String], excludingDestination destination: AuroraDestination?) -> [LilaFeature] {
        let resolved = features(ids: ids)
        guard let destination else { return resolved }
        return resolved.filter { $0.auroraDestination != destination }
    }

    fileprivate static func synonyms(for id: String) -> [String] {
        switch id {
        case "extra.networkHub":
            // Legacy initials stay searchable after the rename to
            // VPN 连接: wlzx （网络中心）, plus the old Chinese terms
            // and VPN itself, in every language.
            return ["网络", "网络中心", "订阅", "节点", "分流", "DNS", "routing",
                    "wlzx", "VPN", "vpn连接", "网络连接"]
        case "extra.otaUpdateCenter": return ["更新", "版本", "升级"]
        case "classic.about": return ["关于", "紫序", "LilaShift", "许可"]
        case "page.appearance": return ["设置", "偏好", "外观", "应用外观", "排序", "快捷", "settings", "shortcuts", "preferences"]
        case "page.backups": return ["备份", "还原", "恢复", "backup", "restore"]
        case "page.oneClickRestore": return ["一键还原", "一键恢复", "恢复原状", "全部还原", "出厂", "恢复出厂", "one-click restore", "restore all", "yjhy"]
        case "page.deviceDiagnostics": return ["本机", "设备", "设备诊断", "机型", "存储", "屏幕", "CPU", "storage", "model"]
        case "page.wallpaperStudio": return ["创作", "壁纸", "壁纸工坊", "视频壁纸", "动态壁纸", "素材", "wallpaper", "spbz"]
        case "page.camloVideo": return ["视频壁纸", "影片桌布", "视频海报帧导出", "动态壁纸", "video wallpaper", "video poster frame export"]
        case "page.camloCutout": return ["智能抠图", "AI 抠图", "AI抠图", "去背景", "cutout"]
        case "page.camloMorph": return ["上滑变身", "slide morph"]
        case "page.camloParallax": return ["3D 视差", "3D视差", "parallax"]
        case "page.camloParticles": return ["粒子流光", "particles"]
        case "page.structuredLog": return ["结构化日志"]
        case "page.ipaAudit": return ["IPA 安全审计"]
        case "page.networkProbe": return ["网络诊断", "网络探针", "Ping", "网络环境检测", "环境检测", "风控", "风控值", "纯净度", "泄露检测", "DNS泄露", "WebRTC", "ping0", "hj"]
        case "page.reportLens": return ["透明报告解码"]
        case "page.faultTranslator": return ["故障翻译器", "诊断摘要"]
        case "page.egressProbe": return ["出口与 QUIC / TLS 探针", "QUIC", "TLS"]
        case "page.fileBrowser": return ["文件浏览器"]
        case "page.intelligenceReport": return ["智能报告"]
        case "page.resourceMonitor": return ["资源监控", "内存", "流量", "CPU", "热负载", "趋势", "滚动流畅度", "卡顿", "掉帧", "FPS", "scroll responsiveness", "thermal state"]
        case "page.liveCharts": return ["实时监控图表", "资源图表", "内存", "流量", "resource charts", "live charts"]
        case "page.networkCheck": return ["网络出口检查", "公网 IP"]
        case "page.devicePairingGuide": return ["设备配对指引"]
        case "page.notificationSoundCaptureGuide": return ["通知声音捕获指引"]
        case "page.autoRestore": return ["自动恢复", "自动连接", "开机自启", "重启恢复", "解锁后自动恢复", "小火箭自动连接", "autorestore"]
        case "home.signing": return ["签名", "应用签名", "自动续签", "续签", "证书", "IPA签名", "签名增强", "120Hz", "高刷", "大内存", "改名", "换图标", "批量签名", "Info.plist", "signing", "auto-renew", "certificate", "qm", "zxq"]
        case "page.pluginInject": return ["插件注入", "注入插件", "dylib", "deb", "tweak", "ElleKit", "substrate", "framework注入", "appex", "plugin injection", "cjzr"]
        case "page.shortcutsActions": return ["快捷指令", "快捷指令动作", "自动化", "Siri", "虚拟定位动作", "刷新侧载", "侧载到期", "shortcuts", "automation", "kjzl"]
        case "page.signingHealth": return ["签名体检", "证书体检", "通配", "Siri权限", "signing check"]
        case "page.appSourceStore": return ["应用源", "应用源商店", "源商店", "AltStore", "Feather", "BatSign", "app source", "source store", "yysc", "yys"]
        case "page.healthCenter": return ["健康", "健康中心", "步数", "心率", "静息心率", "HRV", "血氧", "呼吸", "睡眠", "体重", "血压", "血糖", "锻炼", "恢复评分", "Apple Watch", "手表", "HealthKit", "jk"]
        case "page.watchPairing": return ["Apple Watch", "watchOS", "手表系统设置", "手錶系統設定", "手表设置", "手錶設定", "表盘", "錶面", "watchface", "手表", "手錶", "手表配对", "手錶配對", "跨版本配对", "跨版本配對", "苹果手表", "蘋果手錶", "watch pairing"]
        case "page.systemTweaks": return ["禁止升级", "屏蔽更新", "禁止系统升级", "系統更新", "配对通道", "ota"]
        case "page.systemAdjust": return ["系统调整", "状态栏构建号", "构建号", "秒针", "壁纸视差", "视差", "system adjust", "xttz"]
        case "page.globalRefresh": return ["全局高刷", "高刷", "120帧", "120Hz", "刷新率", "高刷新率", "ProMotion", "gq"]
        case "page.appGlass": return ["玻璃", "微信", "微信液态玻璃", "液态玻璃", "QQ", "QQ液态玻璃", "淘宝", "小红书", "哔哩哔哩", "B站", "微博", "企业微信", "X液态玻璃", "WeChat", "Liquid Glass", "wx", "wxyjtb"]
        case "page.carrier5G": return ["独立5G", "独立 5G", "5G", "VoNR", "独立通话", "运营商", "运营商包", "换绑", "CMHK", "CTM", "Standalone 5G", "carrier", "SA"]
        case "page.liquidGlassCustom": return ["液态玻璃定制", "系统玻璃", "去亮边", "Dock玻璃", "灰底", "回退材质", "高光强度", "边框透明度", "全局关闭玻璃", "liquid glass customization", "solarium", "ytbldz"]
        case "page.wechatLab": return ["微信实验室", "微信实验", "灰度", "实验开关", "双击未读", "半屏相册", "图片堆叠", "朋友圈改版", "wechat lab", "wxsy"]
        case "page.batteryPower": return ["电池功率诊断", "充电速率", "电池功率", "充电功率", "真瓦数", "ChargeSpeed", "功率诊断", "PD", "USB-PD", "充电器", "瓦", "MiniWatts", "battery power", "dcgl"]
        case "page.wallpaperCatalog": return ["壁纸目录", "已装壁纸", "动态壁纸目录", "tendies", "Placard", "wallpaper catalog", "bzml"]
        case "page.funRingtone": return ["铃声", "系统铃声", "ringtone", "ls"]
        case "page.barkPush": return ["Bark", "推送", "Bark推送", "服务器推送", "通知推送", "bark", "ts"]
        case "page.funContainers": return ["容器", "应用容器", "container", "yrq"]
        case "page.funCacheClean": return ["缓存", "清缓存", "真清缓存", "cache", "qhc"]
        case "page.funCameraPro": return ["相机", "相机调整", "相机专业", "直方图", "长焦画中画", "倒计时单拍", "星芒", "C2PA", "camera", "xjtz", "xj"]
        case "page.funMetalHUD": return ["Metal", "性能HUD", "帧率", "hud"]
        case "page.funClockFreeze": return ["时钟", "秒针", "秒针冻结", "clock"]
        case "page.funDataMigration": return ["迁移", "数据迁移", "备份迁移", "migration"]
        case "page.funDuplicates": return ["重复文件", "去重", "duplicate"]
        case "page.funWiFiShare": return ["Wi-Fi分享", "文件分享", "局域网", "wifi"]
        case "page.funCallTone": return ["通话录音", "录音提示音", "提示音静音", "call tone", "lyts"]
        case "page.funSpringBoard": return ["SpringBoard", "主屏幕调整", "系统开关", "springboard", "zpm"]
        case "page.funHomeLayout": return ["桌面布局", "布局备份", "图标布局", "layout backup", "zmbj"]
        case "page.homeOrganizer": return ["桌面", "整理", "AI整理", "主屏幕", "图标整理", "home organizer", "zmzl"]
        case "page.funFontInstaller": return ["字体", "字体安装", "font", "zt"]
        case "page.systemOverwrite": return ["自定义覆盖", "文件覆盖", "卡号尾号", "残留清理", "overwrite", "residue"]
        case "page.duoAdaptation": return ["Duo", "全屏适配", "抖音全屏", "内屏", "黑边", "duo", "qpsp"]
        case "dash.aiOnly": return ["Apple Intelligence", "Apple 智能", "国行强开", "强开 AI", "智能"]
        case "dash.esimRegion": return ["eSIM", "国行", "地区", "region"]
        case "page.personalization":
            return ["整理工具", "工具排序", "排序", "系统个性化", "个性化", "预设排序", "卡片显示",
                    "tool sorting", "organize tools", "sort", "presets"]
        case "page.facetStatusBar": return ["状态栏", "运营商", "status bar"]
        case "page.facetIconTheme": return ["自定义图标", "应用图标", "图标", "custom icons"]
        case "page.facetBadges": return ["红点角标", "角标", "红点", "badges"]
        case "page.facetWalletCard": return ["钱包卡面", "卡面", "wallet card"]
        case "page.facetRespring": return ["重新整理", "刷新主屏幕", "respring", "SpringBoard"]
        case "page.passcodeTheme": return ["锁屏密码", "密码键盘", "锁屏键盘", "passthm", "passcode theme", "spmm"]
        case "page.dialerTheme": return ["拨号键盘", "拨号盘", "电话键盘", "dialer theme", "bhjp"]
        case "page.homePreset": return ["桌面预设", "整套预设", "桌面整套", "home preset", "zmys"]
        case "page.iconThemeRepo": return ["在线图标", "图标主题源", "主题源", "cowabunga", "icon themes", "zxtb"]
        case "page.carPlayWallpaper": return ["CarPlay", "车机壁纸", "车载壁纸", "carplay wallpaper", "cpbz"]
        case "page.beautify": return ["美化", "美化中心", "一键美化", "状态栏", "壁纸", "beautify", "mh"]
        default: return []
        }
    }

    static func searchKey(_ query: String) -> String {
        FeatureCatalogItem.searchKey(query)
    }

    /// Pre-normalize names, keywords and alias terms once. Category and
    /// global search share the same index and canonical destinations.
    static func search(_ query: String, category: LilaCategory? = nil) -> [LilaFeature] {
        search(query, within: category.map { features(in: $0) } ?? visible)
    }

    /// Exact names and identifiers precede substring matches. Preserve the
    /// caller's order within each tier, including custom directory order.
    static func search(_ query: String, within candidates: [LilaFeature]) -> [LilaFeature] {
        let needle = searchKey(query)
        guard !needle.isEmpty else { return candidates }
        let index = searchIndex
        let words = needle.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var exact: [LilaFeature] = []
        var related: [LilaFeature] = []
        for feature in candidates {
            guard let entry = index[feature.id] else { continue }
            let direct = entry.presets.first { $0.terms.contains(needle) }
            let matched = direct ?? entry.presets.first { preset in
                words.allSatisfy { word in preset.terms.contains { $0.contains(word) } }
            }
            var result = feature
            result.presetMatch = matched.map { .init(query: needle, title: $0.title) }
            if entry.exact.contains(needle) || direct != nil {
                exact.append(result)
            } else if matched != nil || words.allSatisfy({ word in entry.terms.contains { $0.contains(word) } }) {
                related.append(result)
            }
        }
        return exact + related
    }

    /// Suggested home shortcuts. All use canonical registry destinations.
    static let defaultQuickActionIDs: [String] = [
        "dash.aiOnly", "dash.esimRegion", "extra.networkHub",
        "page.appGlass", "page.duoAdaptation", "page.networkProbe",
        "page.funCacheClean", "page.dvtLocation", "page.facetStatusBar",
        "page.wallpaperStudio", "page.autoRestore",
    ]

    // MARK: Catalog-generated features

    /// Keep the localized catalog keys intact for older searches. Aurora
    /// uses the same task names in Home, the picker, favorites and results.
    private static func listingTitle(for id: String) -> (zh: String, en: String)? {
        switch id {
        case "page.appGlass": ("应用液态玻璃", "App Liquid Glass")
        case "page.watchPairing": ("手表系统设置", "Watch Settings")
        case "page.networkProbe": ("网络环境检测", "Network Environment Check")
        case "page.wallpaperStudio": ("壁纸与视频壁纸", "Wallpapers & Video Wallpaper")
        case "page.camloVideo": ("视频壁纸", "Video Wallpaper")
        case "page.batteryPower": ("充电速率", "Charging Rate")
        case "page.personalization": ("整理工具", "Organize Tools")
        default: nil
        }
    }

    private static func listingSummary(_ item: FeatureCatalogItem) -> String {
        switch item.id {
        case "page.watchPairing":
            return LilaCopy.localized("检测配对、导入表盘，查看健康数据与设置指南。",
                                      "Check pairing, add watch faces and find health data and settings guides.")
        case "page.personalization":
            return LilaCopy.localized("调整全部工具的顺序与显示，或单独设置预设与卡片",
                                      "Reorder or hide tools, or configure presets and cards separately")
        case "page.wallpaperStudio":
            return LilaCopy.localized("合成分层图片，或从视频生成壁纸包。", "Layer still images or make a wallpaper package from video.")
        case "page.camloVideo":
            return LilaCopy.localized("从视频生成壁纸包或导出海报帧，系统墙纸需自行选用。",
                                      "Make a wallpaper package or poster from video. Apply the result in Settings.")
        default: return item.chineseDescription
        }
    }

    private static var catalogFeatures: [LilaFeature] {
        FeatureCatalog.pageItems.map { item in
            let title = listingTitle(for: item.id)
            return LilaFeature(
                id: item.id,
                nameZH: title.map { LilaCopy.localized($0.zh, $0.en) } ?? item.chineseName,
                nameEN: title?.en ?? item.englishTitle,
                summary: listingSummary(item),
                keywords: [item.chineseName, item.englishTitle, item.id] + (title.map { [$0.zh] } ?? []),
                initials: initials(of: item.englishTitle),
                category: category(for: item),
                systemImage: item.symbol,
                routeID: item.destination.rawValue,
                status: .available,
                risk: risk(for: item),
                compatibility: nil)
        }
    }

    /// Catalog category → Aurora category. Page-level overrides come
    /// first: the network pages belong to Network even though the
    /// legacy catalog files them under diagnostics.
    private static func category(for item: FeatureCatalogItem) -> LilaCategory {
        switch item.id {
        case "page.networkProbe", "page.dvtLocation", "page.launchArtwork",
             "page.facetStatusBar", "page.facetIconTheme", "page.facetBadges",
             "page.facetWalletCard", "page.facetRespring", "page.appGlass", "page.liquidGlassCustom", "page.wechatLab", "page.batteryPower", "page.wallpaperCatalog",
             "page.funRingtone", "page.funContainers", "page.funCacheClean",
             "page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze",
             "page.funDataMigration", "page.funDuplicates", "page.funWiFiShare", "page.funCallTone",
             "page.funSpringBoard", "page.funHomeLayout", "page.funFontInstaller",
             "page.passcodeTheme", "page.dialerTheme", "page.homePreset", "page.iconThemeRepo",
             "page.duoAdaptation", "page.globalRefresh", "page.systemTweaks", "page.systemAdjust", "page.carPlayWallpaper", "page.signingHealth", "page.appSourceStore", "page.autoRestore", "page.shortcutsActions", "page.healthCenter", "page.pluginInject":
            // Primary tab ownership is independent of Tools directory membership.
            // Home-owned entries: filed under Home so the Tools
            // directory, the network-tools catalog and the Create
            // tab no longer repeat them. Search, favorites and
            // recent use resolve by ID and are unaffected.
            return .home
        case "page.networkCheck", "page.egressProbe":
            return .network
        case "page.backups", "page.appearance", "page.personalization":
            // 整理工具 lives with the preferences (Profile →
            // 外观与偏好）, not on the Create tab where it was
            // mistaken for a personalization feature.
            return .profile
        case "page.brightnessWrite", "page.walletCardSkin",
             "page.notificationSoundCaptureGuide":
            return .studio
        case "page.facetBackups", "page.oneClickRestore":
            return .tools
        default:
            break
        }
        switch item.category {
        case .smartUnlock, .appleIntelligence, .esimRegion,
             .systemSettings, .advancedTools, .deviceDiagnostics:
            return .tools
        case .personalization, .launchArtwork, .screenLock:
            return .studio
        case .backupRestore, .modifiedRecords:
            return .profile
        }
    }

    private static func risk(for item: FeatureCatalogItem) -> LilaRiskLevel {
        if item.preferencePage != nil { return .medium }
        if let level = item.riskLevel {
            // CapabilityRiskLevel's cases are not re-declared here;
            // only the high level is singled out, everything else
            // with a stated risk reads as medium.
            return String(describing: level).lowercased().contains("high") ? .high : .medium
        }
        switch item.destination {
        case .dvtLocation, .unlock: return .medium
        default: return .low
        }
    }

    private static func initials(of englishTitle: String) -> String {
        englishTitle.split(separator: " ").compactMap { $0.first }.map {
            String($0).lowercased()
        }.joined()
    }

    // MARK: Aurora-native & in-development entries

    private static var extraFeatures: [LilaFeature] {
        var features: [LilaFeature] = []

        // The ten dashboard destinations as first-class features, so
        // the home quick actions and search can point at the same
        // pages the classic home tiles open.
        for destination in DashboardV3Destination.allCases {
            features.append(LilaFeature(
                id: "dash.\(destination.rawValue)",
                nameZH: destination.title,
                nameEN: destination.rawValue,
                summary: destination.subtitle,
                keywords: [destination.rawValue],
                initials: initials(of: destination.rawValue),
                category: category(for: destination),
                systemImage: destination.symbol,
                routeID: destination.rawValue,
                status: .available,
                risk: destination == .dvtLocation || destination == .unlock ? .medium : .low,
                compatibility: nil))
        }

        // Classic-interface tabs that are not catalog pages.
        features.append(LilaFeature(
            id: "classic.fields", nameZH: AL("MG Control"), nameEN: "MG Control",
            summary: AL("Browse and edit MobileGestalt keys."),
            keywords: ["MobileGestalt", "MG", "keys"], initials: "mgkz",
            category: .tools, systemImage: "slider.horizontal.3",
            routeID: "classic:fields", status: .available, risk: .high,
            compatibility: nil))
        features.append(LilaFeature(
            id: "classic.backups", nameZH: AL("Backups"), nameEN: "Backups",
            summary: AL("Create, verify and restore configuration backups."),
            keywords: ["backup", "restore"], initials: "bf",
            category: .profile, systemImage: "clock.arrow.circlepath",
            routeID: "classic:backups", status: .available, risk: .medium,
            compatibility: nil))
        features.append(LilaFeature(
            id: "classic.about", nameZH: LilaCopy.localized("关于紫序", "About LilaShift"), nameEN: "About LilaShift",
            summary: AL("Version, licenses, open-source credits and community links."),
            keywords: ["about", "license", "github", "telegram"], initials: "gyzx",
            category: .profile, systemImage: "info.circle",
            routeID: "classic:about", status: .available, risk: .low,
            compatibility: nil))

        // Integrated lines (Network Hub, OTA) and any line still
        // in flight. Registered so search and the category pages
        // can say, honestly, what is available and what is not — the
        // route points at the closest REAL existing page, and the
        // status is .inDevelopment, never .available.
        features.append(LilaFeature(
            id: "extra.networkHub", nameZH: LilaCopy.localized("VPN 连接", "VPN Connection"), nameEN: "VPN Connection",
            summary: LilaCopy.localized("导入订阅，一键连接，随时切换",
                                        "Import a subscription, connect in one tap, switch anytime"),
            keywords: ["network", "subscription", "proxy", "nodes", "vpn"], initials: "vpn",
            category: .network, systemImage: "network",
            routeID: "aurora:networkHub", status: .available, risk: .low,
            compatibility: nil))
        features.append(LilaFeature(
            id: "extra.nodeSubscription", nameZH: AL("Node Subscriptions"), nameEN: "Node Subscriptions",
            summary: AL("Import subscription links and manage nodes inside the Network Hub."),
            keywords: ["subscription", "vless", "clash", "nodes"], initials: "jddy",
            category: .network, systemImage: "list.bullet.rectangle",
            routeID: "aurora:networkHub", status: .available, risk: .low,
            compatibility: nil))
        features.append(LilaFeature(
            id: "extra.otaUpdateCenter", nameZH: AL("Software Update"), nameEN: "Software Update",
            summary: AL("Check for updates, read changelogs and manage OTA resources."),
            keywords: ["ota", "update", "release"], initials: "rjgx",
            category: .profile, systemImage: "arrow.down.circle",
            routeID: "aurora:otaUpdateCenter", status: .available, risk: .low,
            compatibility: nil))
        // Entries without a standalone catalog page: model
        // spoofing is a Home compact row, cloud backup lives in
        // the tool directory's backup group (and the Home status
        // card) — cloud backup has its own view, and the spoof
        // cards live on the Apple Intelligence page. Registered,
        // like the node subscription entry above, so search and
        // the directory point at the closest REAL page, honestly.
        features.append(LilaFeature(
            id: "extra.cloudBackup", nameZH: LilaCopy.localized("云备份", "Cloud Backup"), nameEN: "Cloud Backup",
            summary: LilaCopy.localized("在本机加密后上传的云端备份，恢复时验本机密钥。",
                                        "Cloud backups encrypted on-device; restore proves the device key."),
            keywords: ["cloud", "backup", "icloud"], initials: "ybf",
            category: .profile, systemImage: "icloud.and.arrow.up",
            routeID: "aurora:cloudBackup", status: .available, risk: .low,
            compatibility: nil))
        features.append(LilaFeature(
            id: "extra.modelSpoof", nameZH: LilaCopy.localized("伪装机型", "Model Spoofing"), nameEN: "Model Spoofing",
            summary: LilaCopy.localized("在 Apple 智能页暂存受支持的机型身份，开启前自动备份原始身份。",
                                        "Stage a supported model identity from the Apple Intelligence page; the original identity is backed up first."),
            keywords: ["spoof", "model", "identity"], initials: "wzjx",
            category: .tools, systemImage: "person.badge.key",
            routeID: "dash:aiOnly", status: .available, risk: .medium,
            compatibility: nil))
        // Signing & auto-renewal is a first-class registry entry
        // (58000038 P1) so search, favorites, recent use and the
        // home common-8 all point at the same page. It resolves
        // to AuroraDestination.signing (the route host renders
        // SigningView); the root also injects the same page
        // through the environment (signingDestination) for the
        // home tile. The directory reuses this same registration.
        features.append(LilaFeature(
            id: "home.signing",
            nameZH: LilaCopy.localized("签名与自动续签", "Signing & Auto-Renewal"),
            nameEN: "Signing & Auto-Renewal",
            summary: LilaCopy.localized("轻松签名，自动续签，到期提前提醒；签名前可开 120Hz、大内存、改名换图标、编辑 Info.plist 与批量签名",
                                        "Sign easily, renew automatically, get expiry reminders; before signing enable 120 Hz, increased memory, rename, re-icon, edit Info.plist or batch-sign"),
            keywords: ["signing", "certificate", "renewal", "ipa", "120hz", "memory", "plist"],
            initials: "qmyzdxq",
            category: .home,
            systemImage: "signature",
            routeID: "aurora:signing",
            status: .available, risk: .medium,
            compatibility: nil))
        // 美化中心 (58000049): the six-group beautification page
        // with the on-open device check and per-feature status
        // badges. Category .home keeps it with the other
        // home-owned entries; search, favorites and recent use
        // resolve by ID like every other feature.
        features.append(LilaFeature(
            id: "page.beautify",
            nameZH: LilaCopy.localized("美化中心", "Beautify Center"),
            nameEN: "Beautify Center",
            summary: LilaCopy.localized(
                "应用玻璃、系统外观开关、状态栏与桌面、锁屏拨号、声音字体与壁纸创作，逐项标注本机可用状态",
                "App glass, system appearance switches, status bar and home screen, lock screen and dialer, sounds, fonts and wallpaper creation, each labelled with its measured state on this device"),
            keywords: ["beautify", "appearance", "personalization"],
            initials: "mhzx",
            category: .home,
            systemImage: "paintpalette.fill",
            routeID: "aurora:beautify",
            status: .available, risk: .low,
            compatibility: nil))
        features.append(LilaFeature(
            id: "extra.studio", nameZH: AL("Wallpaper Studio"), nameEN: "Wallpaper Studio",
            summary: AL("Wallpapers, lock-screen previews and creative exports."),
            keywords: ["wallpaper", "studio", "camlo"], initials: "bzgf",
            category: .studio, systemImage: "photo.stack",
            routeID: "officialTools", status: .available, risk: .low,
            compatibility: nil))
        return features
    }

    private static func category(for destination: DashboardV3Destination) -> LilaCategory {
        switch destination {
        case .aiOnly, .esimRegion:
            // Keep the home tab as the primary destination.
            return .home
        case .unlock, .siriAIMode, .diagnostics, .advanced, .dvtLocation:
            return .tools
        case .restore, .presets:
            return .profile
        case .officialTools:
            return .tools
        }
    }
}

/// Storage keys for Aurora usage data (favorites / recent / mode).
/// Values are comma-joined registry ids in `@AppStorage` strings —
/// the same lightweight pattern the dashboard order already uses.
enum LilaUsageStore {
    static let favoritesKey = "LilaShift.aurora.favorites.v1"
    static let recentKey = "LilaShift.aurora.recent.v1"
    static let professionalModeKey = "LilaShift.aurora.professionalMode.v1"
    static let maxRecentCount = 8
    static let gridKey = "LilaShift.aurora.home.grid.v1"
    static let defaultGridEnabled = true
    static let shortcutsKey = "LilaShift.aurora.home.shortcuts.v1"
    static let essentialsOrderKey = "LilaShift.home.essentials.order"
    static let toolsOrderKey = "LilaShift.aurora.tools.order.v1"
    static let toolsHiddenKey = "LilaShift.aurora.tools.hidden.v1"
    /// Default home shortcuts. The categorized core entries are
    /// always on Home, so the defaults point at the
    /// next most useful pages instead of duplicating them.
    static let recommended = "dash.unlock,page.modifiedValues,page.watchPairing,page.appSourceStore"

    static func setFirstRunLayout(in defaults: UserDefaults) {
        if defaults.object(forKey: gridKey) == nil { defaults.set(defaultGridEnabled, forKey: gridKey) }
    }

    /// Custom quick actions, de-duplicated before counting:
    /// stored duplicates (including alias IDs), entries fixed in
    /// the first-screen essentials or service card and
    /// unroutable entries never consume one of the four slots,
    /// so the customization count always matches what Home
    /// actually shows. Entries that merely also appear in a
    /// categorized Home section (配置备份， 国行AI, ...) are kept:
    /// filtering those silently discarded stored user shortcuts
    /// and made preference backups containing them invalid.
    static func shortcuts(_ raw: String) -> [LilaFeature] {
        Array(LilaFeatureRegistry.features(ids: decode(raw))
            .filter {
                $0.status != .inDevelopment
                    && $0.auroraDestination != nil
                    && !AuroraHomeCore.fixedDisplayedIDs.contains($0.id)
            }.prefix(4))
    }

    static func decode(_ raw: String) -> [String] {
        raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func encode(_ ids: [String]) -> String {
        ids.joined(separator: ",")
    }

    /// Records a use: most-recent first, de-duplicated, capped.
    static func recordingUse(of id: String, in raw: String) -> String {
        guard let canonical = LilaFeatureRegistry.feature(id: id)?.id else { return raw }
        var ids = LilaFeatureRegistry.features(ids: decode(raw)).map(\.id).filter { $0 != canonical }
        ids.insert(canonical, at: 0)
        return encode(Array(ids.prefix(maxRecentCount)))
    }

    static func togglingFavorite(_ id: String, in raw: String) -> String {
        guard let canonical = LilaFeatureRegistry.feature(id: id)?.id else { return raw }
        var ids = LilaFeatureRegistry.features(ids: decode(raw)).map(\.id)
        if let index = ids.firstIndex(of: canonical) {
            ids.remove(at: index)
        } else {
            ids.append(canonical)
        }
        return encode(ids)
    }
}
