// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Groups describe the user's goal, in the fixed display order
/// 系统功能 / 应用管理 / 设备工具 / 网络工具 / 定位工具 / 个性化 /
/// 更多工具. A group with no directory members (today: 网络工具,
/// whose pages live on the Network tab, and 定位工具, whose
/// 虚拟定位 entry lives on Home — neither is duplicated here)
/// is omitted from the picker and the section list rather than shown
/// empty. Home-owned entries （核心解锁 / 签名与网络 / 定位与个性化）
/// are filed under `.home` in the registry and never appear in
/// this directory. All items remain owned by the registry and use their
/// original destination and persistence ID; every directory feature
/// belongs to exactly one group.
enum LilaToolGroup: String, CaseIterable, Identifiable, Sendable {
    case system, apps, device, network, location, personalization, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return LilaCopy.localized("系统功能", "System Features")
        case .apps: return LilaCopy.localized("应用管理", "App Management")
        case .device: return LilaCopy.localized("设备工具", "Device Tools")
        case .network: return LilaCopy.localized("网络工具", "Network Tools")
        case .location: return LilaCopy.localized("定位工具", "Location Tools")
        case .personalization: return LilaCopy.localized("个性化", "Personalization")
        case .more: return LilaCopy.localized("更多工具", "More Tools")
        }
    }

    static func group(for feature: LilaFeature) -> Self {
        switch feature.id {
        case "dash.siriAIMode", "dash.unlock",
             "page.lilaIntelligence", "dash.presets", "classic.fields",
             "page.backups", "page.modifiedValues", "page.restoreIntelligence", "dash.restore":
            return .system
        case "page.ipaAudit", "page.fileBrowser", "page.plistWorkspace":
            return .apps
        case "page.deviceDiagnostics", "page.deviceFingerprint", "page.resourceMonitor",
             "page.liveCharts", "page.healthScore", "page.intelligenceReport",
             "page.pairingFile", "page.devicePairingGuide":
            return .device
        case "extra.networkHub", "page.networkCheck", "page.egressProbe":
            return .network
        case "page.facetBackups":
            // The Facet personalization entries themselves live on
            // Home （定位与个性化）; their unified backups stay
            // reachable here without duplicating the main entries.
            return .personalization
        default:
            return .more
        }
    }
}

enum LilaToolDirectory {
    // Compact links still participate in search, custom ordering and favorites.
    static let shortLinks: Set<String> = ["dash.officialTools", "page.devicePairingGuide"]

    static func usesCard(_ feature: LilaFeature) -> Bool {
        feature.category == .tools && !shortLinks.contains(feature.id)
    }

    /// Display order follows the group order above; within a group
    /// the core entries come first and overview pages last.
    private static let displayOrder = [
        // 系统功能 (Apple Intelligence / 国行 eSIM 突破 live on Home)
        "dash.unlock", "dash.siriAIMode",
        "page.lilaIntelligence", "dash.presets", "classic.fields",
        "page.backups", "page.modifiedValues", "page.restoreIntelligence", "dash.restore",
        // 应用管理
        "page.ipaAudit", "page.fileBrowser", "page.plistWorkspace",
        // 设备工具
        "page.deviceDiagnostics", "page.deviceFingerprint", "page.resourceMonitor",
        "page.liveCharts", "page.healthScore", "page.intelligenceReport",
        "page.pairingFile", "page.devicePairingGuide",
        // 定位工具 / 网络工具 have no directory members (see group doc)
        // 个性化
        "page.facetBackups",
        // 更多工具
        "dash.diagnostics", "page.faultDiagnosis", "page.faultTranslator",
        "page.diagnosticsExpansion", "page.reportLens", "page.dependencyAnalyzer",
        "page.acceptance", "page.safePatch", "page.structuredLog", "page.sessionLog",
        "dash.officialTools", "dash.advanced",
    ]

    /// Profile-owned shortcuts the directory also lists, with the
    /// same canonical IDs. The directory does not create
    /// registrations for them.
    private static let profileShortcutIDs: Set<String> = [
        "page.backups", "page.modifiedValues", "page.restoreIntelligence",
        "dash.restore", "dash.presets",
    ]

    /// Only the ID order is cached. Feature names and summaries are
    /// localized when the registry builds them, so caching the
    /// `LilaFeature` values here froze the launch language in the
    /// directory until restart; resolving the IDs on every access
    /// goes through the registry's language-keyed cache and a
    /// 中英日繁 switch applies immediately.
    private static let defaultIDs: [String] = {
        let tools = LilaFeatureRegistry.features(in: .tools)
        let shortcuts = LilaFeatureRegistry.features(in: .profile)
            .filter { profileShortcutIDs.contains($0.id) }
        let all = tools + shortcuts
        let positions = Dictionary(uniqueKeysWithValues: displayOrder.enumerated().map { ($1, $0) })
        return LilaToolGroup.allCases.flatMap { group in
            all.filter { LilaToolGroup.group(for: $0) == group }.sorted {
                positions[$0.id, default: .max] < positions[$1.id, default: .max]
            }
        }.map(\.id)
    }()

    static var defaults: [LilaFeature] {
        LilaFeatureRegistry.features(ids: defaultIDs)
    }

    static var ids: Set<String> { Set(defaultIDs) }

    /// Groups that actually have directory members, in display
    /// order. Empty groups are never offered as a category.
    static var nonEmptyGroups: [LilaToolGroup] {
        LilaToolGroup.allCases.filter { group in
            defaults.contains { LilaToolGroup.group(for: $0) == group }
        }
    }

    /// A catalog opened within the Network navigation stack must not
    /// offer a second way into its own root or other tabs' destinations.
    static func networkTools(_ query: String) -> [LilaFeature] {
        LilaFeatureRegistry.search(query, category: .network).filter { $0.auroraDestination != .networkHub }
    }

    static func ordered(_ raw: String) -> [LilaFeature] {
        let stored = LilaFeatureRegistry.features(ids: LilaUsageStore.decode(raw)).filter { ids.contains($0.id) }
        let included = Set(stored.map(\.id))
        return stored + defaults.filter { !included.contains($0.id) }
    }

    static func hiddenIDs(_ raw: String) -> Set<String> {
        Set(LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(raw))).intersection(ids)
    }

    static func visible(order: String, hidden: String, group: LilaToolGroup?) -> [LilaFeature] {
        let omitted = hiddenIDs(hidden)
        return ordered(order).filter { feature in
            !omitted.contains(feature.id) && (group == nil || LilaToolGroup.group(for: feature) == group)
        }
    }
}

private enum LilaToolScope: String, CaseIterable, Identifiable {
    case all, favorites, recent
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return LilaCopy.localized("全部", "All")
        case .favorites: return AL("Favorites")
        case .recent: return LilaCopy.localized("最近", "Recent")
        }
    }
}

struct AuroraToolsView: View {
    var networkOnly = false
    @AppStorage(LilaUsageStore.professionalModeKey) private var professional = false
    @AppStorage(LilaUsageStore.toolsOrderKey) private var order = ""
    @AppStorage(LilaUsageStore.toolsHiddenKey) private var hidden = ""
    @AppStorage(LilaUsageStore.favoritesKey) private var favorites = ""
    @AppStorage(LilaUsageStore.recentKey) private var recent = ""
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var scope: LilaToolScope = .all
    @State private var selectedGroup: LilaToolGroup?
    @State private var query = ""

    private var searching: Bool { !LilaFeatureRegistry.searchKey(query).isEmpty }

    private var items: [LilaFeature] {
        if networkOnly { return LilaToolDirectory.networkTools(query) }
        if searching { return LilaFeatureRegistry.search(query) }
        switch scope {
        case .all:
            return LilaToolDirectory.visible(order: order, hidden: hidden, group: selectedGroup)
        case .favorites:
            return LilaFeatureRegistry.features(ids: LilaUsageStore.decode(favorites))
        case .recent:
            return LilaFeatureRegistry.features(ids: LilaUsageStore.decode(recent))
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                if !networkOnly && !searching {
                    if textSize.isAccessibilitySize || textSize >= .xxxLarge {
                        scopePicker.pickerStyle(.menu)
                    } else {
                        scopePicker.pickerStyle(.segmented)
                    }
                    if scope == .all { groupPicker }
                }
                let results = items
                if results.isEmpty {
                    empty
                } else if !networkOnly && !searching && scope == .all && selectedGroup == nil && order.isEmpty {
                    ForEach(LilaToolGroup.allCases) { group in
                        let members = results.filter { LilaToolGroup.group(for: $0) == group }
                        if !members.isEmpty {
                            LilaSectionHeader(title: group.title)
                                .padding(.top, LilaSpacing.small)
                            rows(members)
                        }
                    }
                } else {
                    rows(results)
                }
            }
            .padding(.horizontal, LilaSpacing.large)
            .padding(.vertical, LilaSpacing.small)
            .lilaContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .lilaPageBackground()
        .navigationTitle(networkOnly ? AL("Network Tools Catalog") : LilaCategory.tools.title)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: AL("Search Features"))
        .toolbar {
            if !networkOnly {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        AuroraToolsCustomization()
                    } label: {
                        Label(LilaCopy.localized("整理工具", "Organize Tools"), systemImage: "slider.horizontal.3")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityIdentifier("aurora-tools-organize")
                }
            }
        }
    }

    private var scopePicker: some View {
        Picker(LilaCategory.tools.title, selection: $scope) {
            ForEach(LilaToolScope.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .accessibilityIdentifier("aurora-tools-scope")
    }

    private var groupPicker: some View {
        let stacked = textSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: LilaSpacing.xSmall))
            : AnyLayout(HStackLayout(spacing: LilaSpacing.medium))
        return layout {
            Menu {
                Picker(AL("All Categories"), selection: $selectedGroup) {
                    Text(AL("All Categories")).tag(nil as LilaToolGroup?)
                    ForEach(LilaToolDirectory.nonEmptyGroups) { group in
                        Text(group.title).tag(Optional(group))
                    }
                }
            } label: {
                Label(selectedGroup?.title ?? AL("All Categories"), systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: LilaSpacing.minTapTarget)
            }
            if !stacked { Spacer(minLength: 0) }
            Text(LilaCopy.localized("长按收藏或查看详情", "Hold for favorites or details"))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(stacked ? .leading : .trailing)
        }
    }

    @ViewBuilder
    private func rows(_ features: [LilaFeature]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.medium, alignment: .top),
                                 count: LilaLayout.rowColumns(horizontalSizeClass, accessibility: textSize.isAccessibilitySize)),
                  spacing: LilaSpacing.medium) {
        ForEach(features) { feature in
            AuroraFeatureLink(feature: feature) {
                VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                    if feature.category == .network || LilaToolDirectory.usesCard(feature) {
                        LilaFeatureCard(feature: feature)
                    } else {
                        HStack(spacing: LilaSpacing.small) {
                            Image(systemName: feature.systemImage.replacingOccurrences(of: ".fill", with: ""))
                                .foregroundStyle(LilaColors.indigo).frame(width: 26)
                            Text(feature.displayName).foregroundStyle(LilaColors.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(LilaColors.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    if professional {
                        Text(verbatim: feature.id)
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, LilaSpacing.small)
                    }
                }
            }
            .accessibilityIdentifier("aurora-catalog-feature.\(feature.id)")
            .accessibilityHint(LilaCopy.localized("长按可收藏或查看详情", "Touch and hold to save or see details"))
        }
        }
    }

    @ViewBuilder
    private var empty: some View {
        if searching {
            ContentUnavailableView.search(text: query)
        } else if networkOnly {
            ContentUnavailableView(AL("No Results"), systemImage: "network")
        } else if scope == .favorites {
            LilaEmptyState(title: LilaCopy.localized("还没有收藏", "No favorites yet"),
                           message: LilaCopy.localized("长按工具，选择添加到收藏。", "Touch and hold a tool to add it to Favorites."),
                           systemImage: "star")
        } else if scope == .recent {
            LilaEmptyState(title: LilaCopy.localized("还没有使用记录", "Nothing opened yet"),
                           message: LilaCopy.localized("打开过的功能会显示在这里。", "Tools you open will appear here."),
                           systemImage: "clock")
        } else {
            LilaEmptyState(title: LilaCopy.localized("此分类下没有可见工具", "No visible tools"),
                           message: LilaCopy.localized("换一个分类，或在整理工具中重新显示。", "Choose another category or show hidden tools in Organize Tools."),
                           systemImage: "eye.slash")
            NavigationLink(LilaCopy.localized("整理工具", "Organize Tools")) { AuroraToolsCustomization() }
                .buttonStyle(LilaAuroraSecondaryButtonStyle())
        }
    }
}

struct AuroraToolsCustomization: View {
    @AppStorage(LilaUsageStore.toolsOrderKey) private var order = ""
    @AppStorage(LilaUsageStore.toolsHiddenKey) private var hidden = ""
    @State private var resetting = false

    var body: some View {
        let tools = LilaToolDirectory.ordered(order)
        let omitted = LilaToolDirectory.hiddenIDs(hidden)
        List {
            Section {
                Button(LilaCopy.localized("恢复默认排列和显示", "Reset Order & Visibility")) { resetting = true }
                    .disabled(hidden.isEmpty && order.isEmpty)
                    .confirmationDialog(LilaCopy.localized("恢复默认工具列表？", "Reset the tool list?"),
                                        isPresented: $resetting, titleVisibility: .visible) {
                        Button(LilaCopy.localized("恢复默认", "Reset"), role: .destructive) {
                            order = ""
                            hidden = ""
                        }
                    } message: {
                        Text(LilaCopy.localized("所有工具会按分类显示，收藏和首页不受影响。", "Show all tools by category. Your favorites and Home stay unchanged."))
                    }
            } footer: {
                Text(LilaCopy.localized(
                    "点按眼睛即可隐藏或显示。编辑排序后按你的顺序平铺。隐藏只影响全部工具，搜索、收藏和首页仍可打开。",
                    "Tap an eye to show or hide a tool. Reordering makes a single custom list. Hiding affects All only. Search, Favorites and Home keep working."))
            }
            Section {
                ForEach(tools) { feature in
                    let isHidden = omitted.contains(feature.id)
                    Button {
                        var updated = LilaToolDirectory.hiddenIDs(hidden)
                        if updated.contains(feature.id) { updated.remove(feature.id) } else { updated.insert(feature.id) }
                        hidden = LilaUsageStore.encode(updated.sorted())
                    } label: {
                        HStack(spacing: LilaSpacing.medium) {
                            Label(feature.displayName, systemImage: feature.systemImage)
                                .foregroundStyle(LilaColors.ink)
                            Spacer(minLength: 0)
                            Image(systemName: isHidden ? "eye.slash" : "eye")
                                .foregroundStyle(isHidden ? LilaColors.muted : LilaColors.brand)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(feature.displayName)
                    .accessibilityValue(isHidden ? LilaCopy.localized("已隐藏", "Hidden") : LilaCopy.localized("已显示", "Visible"))
                    .accessibilityIdentifier("aurora-tool-visible.\(feature.id)")
                }
                .onMove { from, target in
                    var ids = tools.map(\.id)
                    ids.move(fromOffsets: from, toOffset: target)
                    order = LilaUsageStore.encode(ids)
                }
            }
        }
        .navigationTitle(LilaCopy.localized("整理工具", "Organize Tools"))
        .navigationBarTitleDisplayMode(.inline)
        .lilaPageBackground()
        .toolbar { EditButton() }
    }
}
