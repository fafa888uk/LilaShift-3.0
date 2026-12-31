// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassCatalog.swift
//  Extensible catalog of apps whose Liquid Glass interface is gated
//  by a local experiment/rollout value that can be written through
//  LilaShift's existing cross-container channel (Facet hotd0g /
//  blobswap token). No injection, no re-signing of the target app.
//
//  Key names and file paths below were cross-checked 2026-12-19
//  against GlassForSlabs (VincentGan260), LiquidGlassHelper
//  (zhosix) and WCLab (huami1314), all GPL-3.0; see
//  THIRD_PARTY_NOTICES.md. Only entries marked `.writable` have a
//  LilaShift writer today. The rest are listed with their verified
//  key/path so the catalog can grow without pretending a switch
//  exists before its writer, backup and restore are implemented
//  and device-verified.
//

import Foundation

enum AppGlassSupport: Equatable, Sendable {
    /// LilaShift can check, enable, disable and restore this app.
    case writable
    /// Verified key/path on record; writer not implemented yet.
    /// The UI shows the facts and no toggle.
    case catalogOnly
    /// Investigated to the end and proven not achievable through
    /// local writes (server-side assignment). The UI shows the
    /// verdict and no toggle; the writer code stays in tree for
    /// re-checking after the target app changes.
    case unavailable
}

struct AppGlassTarget: Identifiable, Equatable, Sendable {
    let id: String
    /// Display name key (English source string for L()).
    let name: String
    let bundleID: String
    let symbol: String
    let support: AppGlassSupport
    /// Verified experiment/preference key(s), shown verbatim.
    let keySummary: String
    /// Verified file location inside the app's data container.
    let pathSummary: String
}

enum AppGlassCatalog {
    static let wechat = AppGlassTarget(
        id: "wechat", name: "WeChat", bundleID: "com.tencent.xin",
        symbol: "message.fill", support: .writable,
        keySummary: "clicfg_ios26_redesign_enabled",
        pathSummary: "Library/WechatPrivate/<account>/mmexpt/exptappkey.cache + exptappitem.cache")

    static let qq = AppGlassTarget(
        id: "qq", name: "QQ", bundleID: "com.tencent.mqq",
        symbol: "bubble.left.and.bubble.right.fill", support: .writable,
        keySummary: "qq_liquid_glass_enabled_<uin>",
        pathSummary: "Library/Preferences/com.tencent.mqq.plist")

    static let douyin = AppGlassTarget(
        id: "douyin", name: "Douyin", bundleID: "com.ss.iphone.ugc.Aweme",
        symbol: "music.note", support: .unavailable,
        keySummary: "ttk_tabbar_liquid_glass_config (ttk_tabbar_liquid_glass_enabled + 2 subkeys, sqlite route) · 30-key flat set (rocksdb route)",
        pathSummary: "Library/AWEStorage/UnifyStorage.sqlite · UNIFYTABLE (com.aweme.AWEStorage.foundation) · Library/AWEStorage/rocksdb")

    static let tiktok = AppGlassTarget(
        id: "tiktok", name: "TikTok", bundleID: "com.zhiliaoapp.musically",
        symbol: "music.note.list", support: .writable,
        keySummary: "ttk_tabbar_liquid_glass_config (2 subkeys)",
        pathSummary: "Library/AWEStorage/UnifyStorage.sqlite · UNIFYTABLE (com.aweme.AWEStorage.foundation) · Documents/infra-filestorage/ab_chunk/regular")

    static let taobao = AppGlassTarget(
        id: "taobao", name: "Taobao", bundleID: "com.taobao.taobao4iphone",
        symbol: "bag.fill", support: .writable,
        keySummary: "DeprecatedSystemTabV2 / enableLiquidGlassOverlayTouchPriority",
        pathSummary: "Documents/orange_storage/orange_config_*_TBUIKitConfig.json")

    static let xhs = AppGlassTarget(
        id: "xhs", name: "Xiaohongshu", bundleID: "com.xingin.discover",
        symbol: "book.fill", support: .writable,
        keySummary: "ios_liquid_glass_enable / ios_device_foldable_arr",
        pathSummary: "Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter (JSON + MMKV v3)")

    static let bilibili = AppGlassTarget(
        id: "bilibili", name: "Bilibili", bundleID: "tv.danmaku.bilianime",
        symbol: "play.tv.fill", support: .writable,
        keySummary: "dd.adaptive_layout.enabled / adaptive_layout.ios_models",
        pathSummary: "Library/Preferences/dd_core_data.plist")

    static let bilibiliIntl = AppGlassTarget(
        id: "bilibiliIntl", name: "Bilibili International", bundleID: "com.bilibili.inter",
        symbol: "play.tv", support: .writable,
        keySummary: "dd.adaptive_layout.enabled / adaptive_layout.ios_models",
        pathSummary: "Library/Preferences/dd_core_data.plist")

    static let weibo = AppGlassTarget(
        id: "weibo", name: "Weibo", bundleID: "com.sina.weibo",
        symbol: "text.bubble.fill", support: .writable,
        keySummary: "p_current_liquidGlass_tab_enable / feature_use_liquidGlass_tab_disable",
        pathSummary: "Library/Preferences/<uid>_WBAB2Configuration.plist")

    static let x = AppGlassTarget(
        id: "x", name: "X", bundleID: "com.atebits.Tweetie2",
        symbol: "xmark", support: .writable,
        keySummary: "ios_liquid_glass_redesign_enabled (overrideConfig)",
        pathSummary: "Documents/com.twitter.TFSFeatureSwitches.config/app.featureswitches.4.<account>")

    static let dianping = AppGlassTarget(
        id: "dianping", name: "Dianping", bundleID: "com.dianping.dpscope",
        symbol: "star.fill", support: .writable,
        keySummary: "enable_home_liquid_tabbar (frozen after write)",
        pathSummary: "Documents/com.cipstorage.archiver/public/dp_halo_config_storage/com.tumblr.TMDiskCache./Halo_cip_key_newparam")

    static let jd = AppGlassTarget(
        id: "jd", name: "JD", bundleID: "com.360buy.jdmobile",
        symbol: "cart.fill", support: .writable,
        keySummary: "GlassEffectAdapter.Switch.enable / JDTabBar_theme_nextNavType",
        pathSummary: "Library/Caches/JDUCTheme + Library/Caches/JDMobileConfig + Library/Preferences/com.360buy.jdmobile.plist")

    static let facebook = AppGlassTarget(
        id: "facebook", name: "Facebook", bundleID: "com.facebook.Facebook",
        symbol: "f.circle.fill", support: .writable,
        keySummary: "80843: enable_floating_tab_bar_infra / use_native_tab_bar",
        pathSummary: "Shared AppGroup mobileconfig/mc_overrides.json")

    static let instagram = AppGlassTarget(
        id: "instagram", name: "Instagram", bundleID: "com.burbn.instagram",
        symbol: "camera.fill", support: .writable,
        keySummary: "98398: tab_bar_style (2 = system native)",
        pathSummary: "Shared AppGroup Documents/mobileconfig/<account>.data/mc_overrides.json")

    static let messenger = AppGlassTarget(
        id: "messenger", name: "Messenger", bundleID: "com.facebook.Messenger",
        symbol: "bubble.left.fill", support: .writable,
        keySummary: "102680: floating_tab_bar_interactions (interactions only, not full glass)",
        pathSummary: "Shared AppGroup mobileconfig/mc_overrides.json")

    static let wecom = AppGlassTarget(
        id: "wecom", name: "WeCom", bundleID: "com.tencent.ww",
        symbol: "briefcase.fill", support: .writable,
        keySummary: "WWKLegacyUIKitAppearanceForceEnabled",
        pathSummary: "Documents/MMappedKV/mmkv.default")

    static let youtube = AppGlassTarget(
        id: "youtube", name: "YouTube", bundleID: "com.google.ios.youtube",
        symbol: "play.rectangle.fill", support: .writable,
        keySummary: "enableLiquidGlassEffect (player components only)",
        pathSummary: "Library/Application Support/com.youtube.AppScoped.BlobStore/[coldConfigGroup]data")

    /// Display order per the 2026-12-26 integration ordering
    /// (checklist section 10, group 2): WeChat, TikTok,
    /// QQ, Taobao, JD, Xiaohongshu, Bilibili, Bilibili Intl,
    /// Weibo, X, WeCom, Dianping, Facebook, Instagram,
    /// Messenger, YouTube. Douyin left the list on 2027-01-01:
    /// its tab-bar glass is handed out server-side per account
    /// and cannot be switched locally (see the Douyin section
    /// note in AppGlassView), so it no longer appears in the
    /// beautify list or the batch check. The target and its
    /// store code stay for the restore paths.
    static let all: [AppGlassTarget] = [
        wechat, tiktok, qq, taobao, jd, xhs, bilibili, bilibiliIntl, weibo, x, wecom, dianping, facebook, instagram, messenger, youtube,
    ]

    static func target(id: String) -> AppGlassTarget? {
        all.first { $0.id == id }
    }
}
