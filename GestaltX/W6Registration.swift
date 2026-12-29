// SPDX-License-Identifier: GPL-3.0-only
// W6 registration (LilaShift 5.0.0 Wave 1, W6) — catalog metadata
// for the five file-browser features, so the coordinator can wire
// them into the app without touching `FeatureCatalog.swift` or
// `ContentView.swift`. This file only declares data: ids, Chinese
// titles, categories and which W6 view each feature opens. It
// stages, writes or reads nothing.
//
// Feature → view mapping: the batch-selection bar and the folder
// import both live in `W6FileBrowserView` (import is an action in
// the browser's menu); cross-app browsing, splash-ad paths and
// cross-app cache statistics each have their own view.
import Foundation

/// Which W6 view a feature opens. The coordinator switches on
/// this to present the view; the views themselves live in
/// `W6FileBrowserViews.swift`.
enum W6ViewKind: String, Equatable, Sendable {
    /// `W6FileBrowserView` (also hosts folder import).
    case fileBrowser
    /// Line G1 pages in `W6FileOrganizationViews.swift`.
    case goToPath
    case recentlyDeleted
    case safetyBackups
    case fileSettings
    /// `W6CrossAppBrowserView`.
    case crossAppBrowser
    /// `W6SplashAdPathsView`.
    case splashAdPaths
    /// `W6CrossAppCacheView`.
    case crossAppCache
}

/// Catalog metadata for one W6 feature: the stable id, the
/// Chinese title shown in the catalog, the existing catalog
/// category it belongs to, the view it opens, and a one-line
/// description of what it does (and does not do).
struct W6FeatureRegistration: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let category: FeatureCatalogCategory
    let viewKind: W6ViewKind
    let detail: String
}

/// The five W6 features, in task order. Ids are stable:
/// renaming one breaks the coordinator wiring and the record.
enum W6Registration {
    static let all: [W6FeatureRegistration] = [
        W6FeatureRegistration(
            id: "w6-batch-selection",
            title: "文件浏览器多选批量操作",
            category: .advancedTools,
            viewKind: .fileBrowser,
            detail: "多选文件与文件夹，全选 / 取消全选 / 反选，底部操作栏分享与打包 ZIP；不含批量删除。"),
        W6FeatureRegistration(
            id: "w6-folder-import",
            title: "导入文件夹递归复制",
            category: .advancedTools,
            viewKind: .fileBrowser,
            detail: "流式递归复制整个文件夹，重名时保留两者自动编号、覆盖或跳过；拒绝符号链接与受保护项。"),
        W6FeatureRegistration(
            id: "w6-splash-ad-paths",
            title: "开屏广告缓存路径识别",
            category: .deviceDiagnostics,
            viewKind: .splashAdPaths,
            detail: "23 个应用 66 条开屏广告缓存路径表（可更新），逐条标注待核实；此页只识别，锁死与恢复在「开屏广告缓存锁死」页。"),
        W6FeatureRegistration(
            id: "w6-cross-app-browse",
            title: "跨应用文件浏览",
            category: .advancedTools,
            viewKind: .crossAppBrowser,
            detail: "只读浏览其他应用容器，上限 iOS 27.3 beta 1；27.3 beta 2 起底座封堵，显示版本指引。"),
        W6FeatureRegistration(
            id: "w6-cross-app-cache",
            title: "跨应用缓存占用统计",
            category: .deviceDiagnostics,
            viewKind: .crossAppCache,
            detail: "只读统计各应用 Library/Caches 与 tmp 占用及开屏广告路径字节数；不清理。"),
    ]

    /// Line G1 additions (file operations & organisation).
    static let lineG1: [W6FeatureRegistration] = [
        W6FeatureRegistration(
            id: "w6-g1-scope-goto",
            title: "打开范围扩展与路径直达",
            category: .advancedTools,
            viewKind: .goToPath,
            detail: "应用包、系统分组逐个试名与手动加名、系统数据只读列目录；任意绝对路径直达，剪贴板路径可直接粘贴打开。"),
        W6FeatureRegistration(
            id: "w6-g1-favorites-recents",
            title: "文件收藏与最近访问",
            category: .advancedTools,
            viewKind: .fileBrowser,
            detail: "文件夹长按收藏、首页第一屏列出；收藏按应用身份存，重装换容器后自动跟随新容器；最近目录上限 15 条。"),
        W6FeatureRegistration(
            id: "w6-g1-file-operations",
            title: "文件操作全集",
            category: .advancedTools,
            viewKind: .fileBrowser,
            detail: "新建文件夹/文件、重命名、删除、多选批量、跨应用移动与原地复制；同名永不覆盖，移动先复制校验再把原件送最近删除。"),
        W6FeatureRegistration(
            id: "w6-g1-safety-net",
            title: "安全备份与最近删除",
            category: .advancedTools,
            viewKind: .recentlyDeleted,
            detail: "删除默认进最近删除可恢复，覆写前先入安全备份；彻底删除只在最近删除页经明确操作执行。"),
        W6FeatureRegistration(
            id: "w6-g1-file-settings",
            title: "文件与浏览器设置",
            category: .advancedTools,
            viewKind: .fileSettings,
            detail: "删除总开关、快捷指令读写双开关、恢复前保留数据、重开上次文件夹、条目数/文件夹大小、inode 显示、列表样式与字号。"),
    ]

    static func registration(for id: String) -> W6FeatureRegistration? {
        (all + lineG1).first { $0.id == id }
    }
}
