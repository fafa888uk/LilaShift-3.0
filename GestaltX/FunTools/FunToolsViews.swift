// SPDX-License-Identifier: GPL-3.0-only
// Fun Tools pages. Each page states its real reach up front
// (what it writes, what it cannot), backs up before writing,
// confirms before deleting, and reports verified results only.
import Combine
import SwiftUI
import UniformTypeIdentifiers

private func ft(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

private struct FunPage<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        List {
            Section {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
            }
            content()
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FunStatusText: View {
    let text: String?
    var body: some View {
        if let text, !text.isEmpty {
            Section { Text(text).font(.subheadline) }
        }
    }
}

/// Runs blocking work off the main actor and reports the result.
@MainActor
private final class FunRunner: ObservableObject {
    @Published var busy = false
    @Published var status: String?
    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                          done: @escaping @MainActor (T) -> Void,
                          onFailure: (@MainActor (Error) -> Void)? = nil) {
        guard !busy else {
            status = ft("上一项还在处理中，请等它完成后再试，本次操作未执行。",
                        "The previous item is still processing; wait for it to finish. This action was not run.")
            return
        }
        busy = true
        Task {
            let result: Result<T, Error> = await Task.detached(priority: .userInitiated) {
                do { return .success(try work()) } catch { return .failure(error) }
            }.value
            busy = false
            switch result {
            case .success(let value): done(value)
            case .failure(let error):
                status = PickedFileFeedback.describe(error)
                onFailure?(error)
            }
        }
    }
}

// MARK: - 1. System ringtone import

struct FunRingtoneView: View {
    @StateObject private var runner = FunRunner()
    @State private var tones: [FunRingtone] = []
    @State private var picking = false
    @State private var name = ""
    @State private var pendingDelete: FunRingtone?
    @State private var exportURL: URL?

    var body: some View {
        FunPage(title: ft("系统铃声导入", "System Ringtone Import"),
                note: ft("导入 30 秒内音频，转为 .m4r 写入系统铃声目录并回读校验。需要 令牌通道。注意：文件会真实写入，但「设置」是否列出取决于系统媒体库，本工具不改媒体库数据库、不保证出现；也可导出 .m4r 用其他方式导入。",
                         "Imports audio under 30s, converts to .m4r, writes it to the system ringtone folder and verifies by read-back. Needs the token channel. Note: the file really lands, but whether Settings lists it depends on the media library, which this tool does not rewrite — appearance is not guaranteed. You can also export the .m4r.")) {
            Section {
                TextField(ft("铃声名称", "Ringtone name"), text: $name)
                Button {
                    picking = true
                } label: {
                    Label(ft("选择音频并导入", "Pick audio and import"), systemImage: "music.note")
                }
                .disabled(runner.busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { refresh() } label: {
                    Label(ft("刷新已导入铃声", "Refresh imported tones"), systemImage: "arrow.clockwise")
                }
                .disabled(runner.busy)
            }
            if !tones.isEmpty {
                Section(ft("系统铃声目录中的 .m4r", ".m4r files in the ringtone folder")) {
                    ForEach(tones) { tone in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(tone.name)
                                Text(FunToolsPaths.bytes(tone.size))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) { pendingDelete = tone } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel(ft("删除", "Delete"))
                        }
                    }
                }
            }
            if let exportURL {
                Section {
                    ShareLink(item: exportURL) {
                        Label(ft("分享导出的 .m4r", "Share exported .m4r"), systemImage: "square.and.arrow.up")
                    }
                }
            }
            FunStatusText(text: runner.status)
        }
        .task { refresh() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
            let url: URL
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择铃声音频", englishAction: "Picking ringtone audio") {
                    runner.status = message
                }
                return
            case .success(let picked):
                if let message = PickedFileFeedback.validate(
                    picked, chineseAction: "导入铃声", englishAction: "Ringtone import",
                    allowedExtensions: ["wav", "caf", "aif", "aiff", "m4a", "mp3", "aac", "flac"]) {
                    runner.status = message
                    return
                }
                url = picked
            }
            let toneName = name
            runner.run({
                let data = try FunToolsPaths.readPicked(url)
                let tone = try FunRingtones.importTone(
                    data: data, sourceExtension: url.pathExtension.lowercased(),
                    displayName: toneName)
                let exported = try? FunRingtones.exportTone(
                    data: data, sourceExtension: url.pathExtension.lowercased(),
                    displayName: toneName)
                return (tone, exported)
            }) { pair in
                exportURL = pair.1
                runner.status = ft("已写入并校验：\(pair.0.name)（\(FunToolsPaths.bytes(pair.0.size))）。重启后到设置 > 声音与触感查看；若未出现，说明系统媒体库未收录，可用下方导出文件另行导入。",
                                   "Written and verified: \(pair.0.name) (\(FunToolsPaths.bytes(pair.0.size))). Reboot, then check Settings > Sounds. If absent, the media library did not register it; use the exported file instead.")
                refresh()
            }
        }
        .confirmationDialog(ft("删除这个铃声？", "Delete this ringtone?"),
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            if let tone = pendingDelete {
                Button(ft("删除（先备份）", "Delete (back up first)"), role: .destructive) {
                    pendingDelete = nil
                    runner.run({ try FunRingtones.delete(tone); return tone.name }) { (deleted: String) in
                        runner.status = ft("已删除 \(deleted)，备份在紫序文档/FunToolsBackups。",
                                           "Deleted \(deleted); backup kept in Documents/FunToolsBackups.")
                        refresh()
                    }
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) { pendingDelete = nil }
        }
    }

    private func refresh() {
        runner.run({ FunRingtones.list() }) { tones = $0 }
    }
}

// MARK: - 2. App container manager

struct FunContainersView: View {
    @StateObject private var runner = FunRunner()
    @State private var containers: [FunContainer] = []
    @State private var search = ""

    private var shown: [FunContainer] {
        containers.filter {
            search.isEmpty || $0.bundleID.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        FunPage(title: ft("应用容器管理", "App Container Manager"),
                note: ft("列出能核实身份的应用数据容器（元数据 plist 标识），查看顶层目录与缓存占用。清理只动 Library/Caches 与 tmp，删除前二次确认。能否列出其他应用取决于签名分档：通配/绑定包名/免费签走自授权通道，随机包名证书需要令牌；列不全时页面会写明卡在哪一步。",
                         "Lists app data containers whose identity is verified from metadata, with top-level folders and cache size. Cleaning only touches Library/Caches and tmp, with confirmation. Whether other apps can be listed depends on the signing tier — wildcard / bound-bundle / free-dev use the self-grant channel, random-bundle certificates need a token — and the page names the exact step when listing falls short.")) {
            Section {
                TextField(ft("搜索 Bundle ID", "Search Bundle ID"), text: $search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Button { load() } label: {
                    Label(ft("重新扫描容器", "Rescan containers"), systemImage: "arrow.clockwise")
                }
                .disabled(runner.busy)
                if runner.busy { ProgressView() }
            }
            Section(ft("应用容器（\(shown.count)）", "App containers (\(shown.count))")) {
                ForEach(shown) { container in
                    NavigationLink {
                        FunContainerDetailView(container: container)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(container.bundleID).lineLimit(1)
                            Text(container.isOwn
                                 ? ft("本应用容器（无需通道即可列出）", "This app's own container (listed without any channel)")
                                 : container.shortID)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                if let scanProblem {
                    Text(scanProblem)
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            FunStatusText(text: runner.status)
        }
        .task { if containers.isEmpty { load() } }
    }

    @State private var scanProblem: String?

    private func load() {
        runner.run({ FunContainers.scan() }) { scan in
            containers = scan.containers
            scanProblem = scan.problem
            runner.status = scan.problem == nil
                ? ft("读到 \(scan.containers.count) 个已核实容器。", "Read \(scan.containers.count) verified containers.")
                : ft("读到 \(scan.containers.count) 个容器，但枚举不完整，原因见列表下方橙色说明。",
                     "Read \(scan.containers.count) containers, but enumeration is incomplete — see the orange note under the list.")
        }
    }
}

private struct FunContainerDetailView: View {
    let container: FunContainer
    @StateObject private var runner = FunRunner()
    @State private var topLevel: [String] = []
    @State private var cache: FunCacheReport?
    @State private var confirmsClean = false
    @State private var largest: [FunFileEntry] = []

    var body: some View {
        FunPage(title: container.bundleID,
                note: ft("容器：\(container.path)。清理仅限 Library/Caches 与 tmp 内的非保护文件。",
                         "Container: \(container.path). Cleaning is limited to unprotected files in Library/Caches and tmp.")) {
            Section(ft("顶层目录", "Top-level folders")) {
                ForEach(topLevel, id: \.self) { name in
                    Label(name, systemImage: "folder")
                }
                if topLevel.isEmpty && !runner.busy {
                    Text(ft("未读到目录（通道不可用或容器为空）。",
                            "No folders read (channel unavailable or empty container)."))
                        .foregroundStyle(.secondary)
                }
            }
            Section(ft("缓存", "Cache")) {
                if let cache {
                    LabeledContent(ft("可清理", "Cleanable"),
                                   value: "\(cache.entries.count) · \(FunToolsPaths.bytes(cache.deletableBytes))")
                    LabeledContent(ft("受保护跳过", "Protected, skipped"),
                                   value: "\(cache.protectedCount)")
                    if cache.truncated {
                        Text(ft("扫描达到上限，结果不完整。", "Scan hit its limit; results are partial."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Button(role: .destructive) { confirmsClean = true } label: {
                        Label(ft("清理这个应用的缓存", "Clean this app's cache"), systemImage: "trash")
                    }
                    .disabled(cache.entries.isEmpty || runner.busy)
                } else {
                    Button { measure() } label: {
                        Label(ft("测量缓存占用", "Measure cache"), systemImage: "gauge")
                    }
                    .disabled(runner.busy)
                }
                if runner.busy { ProgressView() }
            }
            Section(ft("最大文件（下钻）", "Largest files")) {
                Button { loadLargest() } label: {
                    Label(ft("扫描容器文件", "Scan container files"), systemImage: "doc.text.magnifyingglass")
                }
                .disabled(runner.busy)
                ForEach(largest.prefix(50)) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.relativePath).font(.caption).lineLimit(2)
                        Text(FunToolsPaths.bytes(entry.size))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            FunStatusText(text: runner.status)
        }
        .task {
            runner.run({ FunContainers.topLevel(in: container) }) { topLevel = $0 }
        }
        .confirmationDialog(ft("清理 \(container.bundleID) 的缓存？",
                               "Clean cache of \(container.bundleID)?"),
                            isPresented: $confirmsClean, titleVisibility: .visible) {
            Button(ft("确认清理", "Clean now"), role: .destructive) {
                guard let cache else { return }
                let entries = cache.entries
                runner.run({ FunCacheCleaner.delete(entries, in: container) }) { report in
                    runner.status = report.summary
                    self.cache = nil
                    measure()
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(ft("只删除已测量的 Library/Caches 与 tmp 文件，聊天/登录类受保护文件不动。删除不可恢复，应用会按需重建缓存。",
                    "Only measured Library/Caches and tmp files are deleted; protected chat/login-like files stay. Deletion is permanent; the app rebuilds cache as needed."))
        }
    }

    private func measure() {
        runner.run({ FunCacheCleaner.measure(container) }) { cache = $0 }
    }
    private func loadLargest() {
        runner.run({ FunContainers.files(in: container, relative: "").entries }) {
            largest = $0
            runner.status = ft("扫描到 \($0.count) 个文件，按大小排序。",
                               "Scanned \($0.count) files, sorted by size.")
        }
    }
}

// MARK: - 3. True cache cleaner

struct FunCacheCleanView: View {
    @StateObject private var runner = FunRunner()
    @State private var ownReport: CacheReport?
    @State private var containers: [FunContainer] = []
    @State private var scanProblem: String?
    @State private var measured: [String: FunCacheReport] = [:]
    @State private var confirmsOwn = false
    @State private var pendingApp: FunContainer?

    var body: some View {
        FunPage(title: ft("真清缓存", "True Cache Cleaner"),
                note: ft("真实删除并核实文件已消失，报告实际释放量。本应用缓存走 CacheAnalysis 保护规则；其他应用只清 Library/Caches 与 tmp，聊天/登录类文件受保护不删。其他应用能否列出取决于签名分档（随机包名证书才需要令牌），扫不到时本页会写明卡在哪一步。",
                         "Really deletes and verifies files are gone, reporting actual freed space. This app's cache uses CacheAnalysis protection; other apps only Library/Caches and tmp, with chat/login-like files protected. Whether other apps can be listed depends on the signing tier (only random-bundle certificates need a token), and this page names the exact step when a scan falls short.")) {
            // Ranked storage analysis, tiered per-app cleaning
            // and crash-log cleaning (CacheCleanEngine, WQ Files
            // design reference). The sections below keep the
            // earlier own-cache and per-container tools.
            CacheCleanSections()
            Section(ft("紫序自身缓存", "LilaShift's own cache")) {
                if let ownReport {
                    LabeledContent(ft("可清理", "Cleanable"),
                                   value: "\(ownReport.deletableFiles) · \(FunToolsPaths.bytes(Int64(ownReport.deletableBytes)))")
                    Button(role: .destructive) { confirmsOwn = true } label: {
                        Label(ft("清理紫序缓存", "Clean LilaShift cache"), systemImage: "trash")
                    }
                    .disabled(ownReport.deletableFiles == 0 || runner.busy)
                }
                Button { measureOwn() } label: {
                    Label(ft("测量紫序缓存", "Measure LilaShift cache"), systemImage: "gauge")
                }
                .disabled(runner.busy)
            }
            Section(ft("其他应用缓存", "Other apps' cache")) {
                Button { loadContainers() } label: {
                    Label(ft("扫描应用容器", "Scan app containers"), systemImage: "shippingbox")
                }
                .disabled(runner.busy)
                if let scanProblem {
                    Text(scanProblem)
                        .font(.caption).foregroundStyle(.orange)
                }
                Button { measureAll() } label: {
                    Label(ft("测量全部并按占用排行", "Measure all, rank by size"), systemImage: "chart.bar")
                }
                .disabled(runner.busy || containers.isEmpty)
                ForEach(rankedContainers) { container in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(container.bundleID).lineLimit(1)
                        if let report = measured[container.id] {
                            Text(ft("可清理 \(report.entries.count) 个 · \(FunToolsPaths.bytes(report.deletableBytes))（受保护 \(report.protectedCount)）",
                                    "Cleanable \(report.entries.count) · \(FunToolsPaths.bytes(report.deletableBytes)) (protected \(report.protectedCount))"))
                                .font(.caption).foregroundStyle(.secondary)
                            Button(role: .destructive) { pendingApp = container } label: {
                                Text(ft("清理", "Clean"))
                            }
                            .disabled(report.entries.isEmpty || runner.busy)
                        } else {
                            Button(ft("测量", "Measure")) { measure(container) }
                                .disabled(runner.busy)
                        }
                    }
                }
                if runner.busy { ProgressView() }
            }
            FunStatusText(text: runner.status)
        }
        .confirmationDialog(ft("清理紫序自身缓存？", "Clean LilaShift's own cache?"),
                            isPresented: $confirmsOwn, titleVisibility: .visible) {
            Button(ft("确认清理", "Clean now"), role: .destructive) {
                guard let ownReport else { return }
                let entries = ownReport.entries.filter { $0.safeToDelete }
                runner.run({ try CacheAnalyzer.deleteTracked(entries) }) { report in
                    runner.status = ft("已删除 \(report.deleted.count) 个，释放 \(FunToolsPaths.bytes(Int64(report.freedBytes)))，跳过受保护 \(report.skippedProtected.count) 个，失败 \(report.failed.count) 个。",
                                       "Deleted \(report.deleted.count), freed \(FunToolsPaths.bytes(Int64(report.freedBytes))), skipped protected \(report.skippedProtected.count), failed \(report.failed.count).")
                    measureOwn()
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(ft("清理这个应用的缓存？", "Clean this app's cache?"),
                            isPresented: Binding(get: { pendingApp != nil },
                                                 set: { if !$0 { pendingApp = nil } }),
                            titleVisibility: .visible) {
            if let container = pendingApp {
                Button(ft("确认清理", "Clean now"), role: .destructive) {
                    pendingApp = nil
                    let entries = measured[container.id]?.entries ?? []
                    runner.run({ FunCacheCleaner.delete(entries, in: container) }) { report in
                        runner.status = "\(container.bundleID)：\(report.summary)"
                        measured[container.id] = nil
                        measure(container)
                    }
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) { pendingApp = nil }
        } message: {
            Text(ft("只删除已测量的缓存文件，删除不可恢复。", "Only measured cache files are deleted, permanently."))
        }
    }

    private func measureOwn() {
        runner.run({ CacheAnalyzer.analyzeContainer() }) { ownReport = $0 }
    }
    private func loadContainers() {
        runner.run({ FunContainers.scan() }) { scan in
            containers = scan.containers
            scanProblem = scan.problem
        }
    }
    private func measure(_ container: FunContainer) {
        runner.run({ FunCacheCleaner.measure(container) }) { measured[container.id] = $0 }
    }
    private var rankedContainers: [FunContainer] {
        containers.sorted {
            (measured[$0.id]?.deletableBytes ?? -1) > (measured[$1.id]?.deletableBytes ?? -1)
        }
    }
    private func measureAll() {
        let list = containers
        runner.run({
            var result: [String: FunCacheReport] = [:]
            for container in list {
                result[container.id] = FunCacheCleaner.measure(container)
            }
            return result
        }) { result in
            measured = result
            let total = result.values.reduce(Int64(0)) { $0 + $1.deletableBytes }
            runner.status = ft("已测量 \(result.count) 个应用，可清理合计 \(FunToolsPaths.bytes(total))，已按占用排行。微信/QQ 大头在 Documents，不在清理范围。",
                               "Measured \(result.count) apps, \(FunToolsPaths.bytes(total)) cleanable, ranked by size. WeChat/QQ bulk lives in Documents and is out of scope.")
        }
    }
}

// MARK: - 4/5/6. Preference switch pages

private struct FunSwitchListView: View {
    let title: String
    let note: String
    let items: [FunSwitch]
    let domain: PlistDomain
    @StateObject private var runner = FunRunner()
    @State private var states: [String: Bool] = [:]
    @State private var confirmsRestore = false

    var body: some View {
        FunPage(title: title, note: note) {
            Section {
                ForEach(items) { item in
                    Toggle(isOn: Binding(
                        get: { states[item.key] ?? false },
                        set: { newValue in toggle(item, on: newValue) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(runner.busy)
                }
                if runner.busy { ProgressView() }
            }
            Section {
                Button { confirmsRestore = true } label: {
                    Label(ft("还原原始状态", "Restore original state"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(runner.busy)
                Text(ft("写入前自动备份每个键的原值；还原恢复到首次写入前。偏好文件直写后需重启手机生效（不要只刷新 SpringBoard）。",
                        "Original values are backed up before writing; restore returns to the pre-edit state. Direct preference writes need a reboot to apply (not just a respring)."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            FunStatusText(text: runner.status)
        }
        .task { reload() }
        .confirmationDialog(ft("还原原始状态？", "Restore original state?"),
                            isPresented: $confirmsRestore, titleVisibility: .visible) {
            Button(ft("确认还原", "Restore"), role: .destructive) {
                runner.run({ try FunSwitches.restore(domain, items: items); return true }) { _ in
                    runner.status = ft("已还原原始偏好，重启手机生效。",
                                       "Original preferences restored; reboot to apply.")
                    reload()
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func reload() {
        let items = items
        runner.run({ Dictionary(uniqueKeysWithValues: items.map { ($0.key, FunSwitches.isOn($0)) }) }) {
            states = $0
        }
    }

    private func toggle(_ item: FunSwitch, on: Bool) {
        let previous = states[item.key] ?? false
        states[item.key] = on
        runner.run({ try FunSwitches.set(item, on: on); return on }) { value in
            states[item.key] = value
            runner.status = ft("已写入并回读校验：\(item.title) \(value ? "开" : "关")。重启手机生效。",
                               "Written and verified: \(item.title) \(value ? "on" : "off"). Reboot to apply.")
        } onFailure: { _ in
            // Never leave the switch showing a state that was
            // not written (Metal HUD showed on after a failed
            // Library grant).
            states[item.key] = previous
        }
    }
}

struct FunCameraProView: View {
    var body: some View {
        FunSwitchListView(
            title: ft("相机调整", "Camera Adjust"),
            note: FeatureCatalogItem.PreferencePage.camera.summary,
            items: FunSwitches.camera, domain: .camera)
    }
}

struct FunMetalHUDView: View {
    var body: some View {
        FunSwitchListView(
            title: ft("Metal 性能 HUD", "Metal Performance HUD"),
            note: FeatureCatalogItem.PreferencePage.hud.summary,
            items: [FunSwitches.metal], domain: .globalPreferences)
    }
}

struct FunClockFreezeView: View {
    var body: some View {
        FunSwitchListView(
            title: ft("时钟秒针冻结", "Freeze Clock Second Hand"),
            note: FeatureCatalogItem.PreferencePage.clock.summary,
            items: [FunSwitches.clockFreeze], domain: .globalPreferences)
    }
}

// MARK: - 7. App data migration

struct FunMigrationView: View {
    @StateObject private var runner = FunRunner()
    @State private var containers: [FunContainer] = []
    @State private var selected: FunContainer?
    @State private var exportURL: URL?
    @State private var pickingArchive = false
    @State private var pendingRestore: URL?

    var body: some View {
        FunPage(title: ft("应用数据迁移", "App Data Migration"),
                note: ft("导出所选应用的 Documents、Library/Preferences 与 Application Support 为带 SHA-256 清单的迁移包；恢复时先备份将被覆盖的文件、逐个校验写入、失败自动回滚。不迁移缓存与钥匙串。需要 令牌通道，恢复前请完全退出目标应用。",
                         "Exports the selected app's Documents, Library/Preferences and Application Support into a SHA-256-manifest archive. Restore backs up overwritten files first, verifies each write, and rolls back on failure. Cache and keychain are not migrated. Needs the token channel; fully quit the target app first.")) {
            Section(ft("选择应用", "Select app")) {
                Button { load() } label: {
                    Label(ft("扫描应用容器", "Scan app containers"), systemImage: "shippingbox")
                }
                .disabled(runner.busy)
                ForEach(containers) { container in
                    Button {
                        selected = container
                    } label: {
                        HStack {
                            Text(container.bundleID).lineLimit(1)
                                .foregroundStyle(.primary)
                            Spacer()
                            if selected == container {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
                if runner.busy { ProgressView() }
            }
            Section {
                Button { exportSelected() } label: {
                    Label(ft("导出迁移包", "Export migration archive"), systemImage: "archivebox")
                }
                .disabled(selected == nil || runner.busy)
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label(ft("分享迁移包", "Share migration archive"), systemImage: "square.and.arrow.up")
                    }
                }
                Button { pickingArchive = true } label: {
                    Label(ft("选择迁移包恢复到所选应用", "Pick archive and restore"),
                          systemImage: "arrow.down.doc")
                }
                .disabled(selected == nil || runner.busy)
            }
            FunStatusText(text: runner.status)
        }
        .fileImporter(isPresented: $pickingArchive,
                      allowedContentTypes: [.zip, .data]) { result in
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择迁移包", englishAction: "Picking the migration archive") {
                    runner.status = message
                }
            case .success(let url):
                if let message = PickedFileFeedback.validate(
                    url, chineseAction: "恢复迁移包", englishAction: "Migration restore",
                    allowedExtensions: ["zip"]) {
                    runner.status = message
                } else if selected == nil {
                    runner.status = ft("请先选择要恢复到的应用容器，再选择迁移包；本次未恢复任何文件。",
                                       "Pick the target app container first, then the archive; nothing was restored.")
                } else {
                    pendingRestore = url
                }
            }
        }
        .confirmationDialog(ft("恢复迁移包？", "Restore migration archive?"),
                            isPresented: Binding(get: { pendingRestore != nil },
                                                 set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            Button(ft("确认恢复（先备份）", "Restore (back up first)"), role: .destructive) {
                guard let url = pendingRestore, let container = selected else { return }
                pendingRestore = nil
                runner.run({
                    try FunToolsPaths.restorePickedArchive(url, into: container)
                }) { count in
                    runner.status = ft("已恢复并校验 \(count) 个文件。完全退出并重开目标应用查看；原文件备份在紫序文档/FunToolsBackups。",
                                       "Restored and verified \(count) files. Fully quit and reopen the app; originals backed up in Documents/FunToolsBackups.")
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) { pendingRestore = nil }
        } message: {
            Text(ft("将覆盖所选应用的同名文件。覆盖前自动备份，失败自动回滚。",
                    "Same-named files in the selected app will be overwritten, with backup first and rollback on failure."))
        }
    }

    private func load() {
        runner.run({ try FunContainers.list() }) { containers = $0 }
    }

    private func exportSelected() {
        guard let container = selected else { return }
        runner.run({ try FunMigration.export(container) }) { pair in
            exportURL = pair.url
            runner.status = ft("迁移包已导出并校验：\(pair.manifest.entries.count) 个文件，跳过 \(pair.manifest.skipped.count) 个（过大/超限/不可读）。",
                               "Archive exported and verified: \(pair.manifest.entries.count) files, skipped \(pair.manifest.skipped.count) (too large/over limit/unreadable).")
        }
    }
}

// MARK: - 8. Duplicate file finder

struct FunDuplicatesView: View {
    @StateObject private var runner = FunRunner()
    @State private var groups: [FunDuplicateGroup] = []
    @State private var root: URL?
    @State private var pickingFolder = false
    @State private var chosen: Set<String> = []
    @State private var confirmsDelete = false

    var body: some View {
        FunPage(title: ft("重复文件查找", "Duplicate File Finder"),
                note: ft("在你选择的文件夹（或紫序文档）内按大小分组、再用 SHA-256 确认完全相同。删除时每组至少保留一份，删除前二次确认。",
                         "Groups by size then confirms identity with SHA-256, in a folder you pick or LilaShift's Documents. At least one copy per group is always kept; deletion asks first.")) {
            Section {
                Button { pickingFolder = true } label: {
                    Label(ft("选择文件夹扫描", "Pick a folder to scan"), systemImage: "folder")
                }
                .disabled(runner.busy)
                Button { scan(FunToolsPaths.documents) } label: {
                    Label(ft("扫描紫序文档", "Scan LilaShift Documents"), systemImage: "doc.on.doc")
                }
                .disabled(runner.busy)
                if runner.busy { ProgressView() }
                if let root {
                    Text(root.path).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !groups.isEmpty {
                Section(ft("重复组（\(groups.count)）· 可释放 \(FunToolsPaths.bytes(groups.reduce(0) { $0 + $1.reclaimable }))",
                           "Duplicate groups (\(groups.count)) · reclaimable \(FunToolsPaths.bytes(groups.reduce(0) { $0 + $1.reclaimable }))")) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(FunToolsPaths.bytes(group.size)) × \(group.paths.count)")
                                .font(.subheadline.weight(.medium))
                            ForEach(group.paths, id: \.self) { path in
                                Toggle(isOn: Binding(
                                    get: { chosen.contains(path) },
                                    set: { on in
                                        if on { chosen.insert(path) } else { chosen.remove(path) }
                                    })) {
                                    Text((path as NSString).lastPathComponent)
                                        .font(.caption).lineLimit(1)
                                }
                            }
                            Text(ft("勾选要删除的副本；每组至少留一份未勾选。",
                                    "Tick copies to delete; leave at least one unticked per group."))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Button(role: .destructive) { confirmsDelete = true } label: {
                        Label(ft("删除勾选的 \(chosen.count) 个副本", "Delete \(chosen.count) ticked copies"),
                              systemImage: "trash")
                    }
                    .disabled(chosen.isEmpty || runner.busy)
                }
            }
            FunStatusText(text: runner.status)
        }
        .fileImporter(isPresented: $pickingFolder,
                      allowedContentTypes: [.folder]) { result in
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择要扫描的文件夹", englishAction: "Picking the folder to scan") {
                    runner.status = message
                }
            case .success(let url):
                if let message = PickedFileFeedback.validate(
                    url, chineseAction: "扫描重复文件", englishAction: "Duplicate scan",
                    expectsDirectory: true) {
                    runner.status = message
                } else {
                    scan(url)
                }
            }
        }
        .confirmationDialog(ft("删除勾选的重复文件？", "Delete ticked duplicates?"),
                            isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button(ft("确认删除", "Delete"), role: .destructive) {
                guard let root else { return }
                let paths = Array(chosen)
                let groups = groups
                runner.run({ FunDuplicates.delete(paths: paths, groups: groups, root: root) }) { report in
                    runner.status = report.summary
                    chosen = []
                    scan(root)
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(ft("删除不可恢复。每组若勾选了全部副本，该组会被拒绝删除。",
                    "Deletion is permanent. A group with every copy ticked is refused."))
        }
    }

    private func scan(_ url: URL) {
        // Keep the previous scan on screen until the new one
        // succeeds; a failed scan must not look like "no
        // duplicates" by clearing the list first.
        runner.run({ try FunDuplicates.scan(root: url) }) { found in
            root = url
            chosen = []
            groups = found
            runner.status = found.isEmpty
                ? ft("没有找到完全相同的重复文件。", "No identical duplicate files found.")
                : ft("找到 \(found.count) 组重复文件。", "Found \(found.count) duplicate groups.")
        }
    }
}

// MARK: - 9. Wi-Fi file sharing

struct FunWiFiShareView: View {
    @StateObject private var server = FunWiFiServer()
    @State private var files: [FunFileEntry] = []
    @State private var picking = false
    @State private var pendingDelete: FunFileEntry?
    @State private var status: String?

    var body: some View {
        FunPage(title: ft("Wi-Fi 文件分享", "Wi-Fi File Sharing"),
                note: ft("同一局域网内用浏览器打开下方地址（带一次性 PIN）即可下载/上传文件。只共享紫序文档/WiFiShare 文件夹，离开本页自动停止。请勿在公共 Wi-Fi 使用。",
                         "Open the address below (with one-time PIN) in a browser on the same LAN to download/upload. Only Documents/WiFiShare is shared; leaving this page stops the server. Avoid public Wi-Fi.")) {
            Section {
                if server.isRunning {
                    if let address = server.address {
                        Text(address).font(.headline.monospaced())
                            .textSelection(.enabled)
                    }
                    Button(role: .destructive) { server.stop() } label: {
                        Label(ft("停止分享", "Stop sharing"), systemImage: "stop.circle")
                    }
                } else {
                    Button { server.start() } label: {
                        Label(ft("开始分享", "Start sharing"), systemImage: "wifi")
                    }
                }
                if let event = server.lastEvent {
                    Text(event).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(ft("共享文件夹", "Shared folder")) {
                Button { picking = true } label: {
                    Label(ft("添加文件到共享文件夹", "Add a file to share"), systemImage: "plus")
                }
                Button { files = server.files() } label: {
                    Label(ft("刷新文件列表", "Refresh file list"), systemImage: "arrow.clockwise")
                }
                ForEach(files) { file in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(file.relativePath).lineLimit(1)
                            Text(FunToolsPaths.bytes(file.size))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShareLink(item: server.folder.appendingPathComponent(file.relativePath)) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Button(role: .destructive) { pendingDelete = file } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel(ft("删除", "Delete"))
                    }
                }
                if files.isEmpty {
                    Text(ft("共享文件夹为空。添加文件，或启动后从浏览器上传。",
                            "Shared folder is empty. Add files, or upload from the browser after starting."))
                        .foregroundStyle(.secondary)
                }
            }
            FunStatusText(text: status)
        }
        .task { files = server.files() }
        .onDisappear { server.stop() }
        .onChange(of: server.lastEvent) { _, _ in files = server.files() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            let url: URL
            switch result {
            case .failure(let error):
                if let message = PickedFileFeedback.failureMessage(
                    error, chineseAction: "选择要分享的文件", englishAction: "Picking the file to share") {
                    status = message
                }
                return
            case .success(let picked):
                if let message = PickedFileFeedback.validate(
                    picked, chineseAction: "添加共享文件", englishAction: "Adding a shared file",
                    allowsEmpty: true) {
                    status = message
                    return
                }
                url = picked
            }
            do {
                let name = try FunToolsPaths.addToShareFolder(url)
                status = ft("已添加：\(name)", "Added: \(name)")
                files = server.files()
            } catch {
                status = PickedFileFeedback.describe(error)
            }
        }
        .confirmationDialog(ft("删除共享文件？", "Delete shared file?"),
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            if let file = pendingDelete {
                Button(ft("确认删除", "Delete"), role: .destructive) {
                    pendingDelete = nil
                    do {
                        try FunToolsPaths.deleteShared(file.relativePath)
                        status = ft("已删除 \(file.relativePath)。", "Deleted \(file.relativePath).")
                    } catch {
                        status = error.localizedDescription
                    }
                    files = server.files()
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) { pendingDelete = nil }
        }
    }
}

// MARK: - Call recording tone silence (5.8.0)

struct FunCallToneView: View {
    @StateObject private var runner = FunRunner()
    @State private var status: CallToneStatus?
    @State private var lockAfter = false
    @State private var confirmsRestore = false
    @State private var pickingCustom = false
    @State private var customPreview: PreparedCustomTone?
    @State private var customURL: URL?
    @State private var confirmsCustom = false

    var body: some View {
        FunPage(title: ft("通话录音提示音", "Call Recording Tone"),
                note: ft("把通话录音开始/结束提示音替换为等长静音，原始文件先备份、可一键还原。需要 令牌通道。锁定默认关；卸载紫序前请先还原并解锁。关闭提示音后对方可能不知道正在录音，请遵守当地法律并取得同意。",
                         "Replaces the call-recording start/stop tones with same-duration silence. Originals are backed up first and restorable. Needs the token channel. Lock is off by default; restore and unlock before uninstalling. The other party may not know recording started — follow local law and get consent.")) {
            Section(ft("状态", "Status")) {
                if let status {
                    LabeledContent(ft("提示音文件", "Tone files"),
                                   value: status.present.isEmpty ? ft("未找到", "Not found")
                                       : status.present.joined(separator: ", "))
                    LabeledContent(ft("当前", "Current"),
                                   value: CallToneStore.isCustomized()
                                       ? ft("自定义提示音", "Custom tone")
                                       : status.silenced ? ft("已静音", "Silenced")
                                       : ft("原始提示音", "Original tones"))
                    if status.locked {
                        Text(ft("文件已锁定，还原时会自动解锁。", "Files are locked; restore unlocks them."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Button { refresh() } label: {
                    Label(ft("检查状态", "Check status"), systemImage: "arrow.clockwise")
                }
                .disabled(runner.busy)
                if runner.busy { ProgressView() }
            }
            Section {
                Toggle(ft("静音后锁定文件（不推荐）", "Lock files after silencing (not recommended)"),
                       isOn: $lockAfter)
                Button {
                    let lock = lockAfter
                    runner.run({ try CallToneStore.setSilenced(true, lockAfter: lock) }) { value in
                        status = value
                        runner.status = ft("已静音并回读校验。打一通电话录音测试。",
                                           "Silenced and verified. Test with a recorded call.")
                    }
                } label: {
                    Label(ft("静音录音提示音", "Silence recording tones"), systemImage: "speaker.slash")
                }
                .disabled(runner.busy || (status?.silenced ?? false))
                Button { confirmsRestore = true } label: {
                    Label(ft("还原原始提示音", "Restore original tones"), systemImage: "arrow.uturn.backward")
                }
                .disabled(runner.busy || !(status?.hasBackup ?? false))
            }
            Section(ft("自定义提示音", "Custom Tone")) {
                Text(ft("选一段自己的音频替换开始/结束提示音：自动转成原文件格式与等长时长（过长截断、过短补静音），原始文件先备份，可一键还原。替换或静音后对方可能不知道正在录音，请遵守当地法律并取得同意。",
                        "Replace the start/stop tones with your own audio: converted to the original format and exact duration (trimmed or silence-padded), originals backed up, one-tap restore. The other party may not know recording started — follow local law and get consent."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    pickingCustom = true
                } label: {
                    Label(ft("选择音频文件", "Choose audio file"),
                          systemImage: "waveform")
                }
                .disabled(runner.busy)
                if let preview = customPreview {
                    LabeledContent(ft("所选音频", "Selected"),
                                   value: preview.displayName)
                    LabeledContent(ft("时长", "Duration"),
                                   value: String(format: "%.1fs",
                                                 preview.sourceDurationSeconds))
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(Array(preview.peaks.enumerated()), id: \.offset) { _, peak in
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: 3, height: max(3, CGFloat(peak) * 36))
                        }
                    }
                    .frame(height: 40)
                    .accessibilityLabel(ft("波形预览", "Waveform preview"))
                    Button {
                        confirmsCustom = true
                    } label: {
                        Label(ft("替换为自定义提示音", "Replace with custom tone"),
                              systemImage: "speaker.wave.2")
                    }
                    .disabled(runner.busy)
                }
            }
            FunStatusText(text: runner.status)
        }
        .task { refresh() }
        .fileImporter(isPresented: $pickingCustom,
                      allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url):
                runner.run({ try CustomCallTone.prepare(sourceURL: url) }) { preview in
                    customPreview = preview
                    customURL = url
                }
            case .failure(let error):
                runner.status = error.localizedDescription
            }
        }
        .confirmationDialog(ft("替换为自定义提示音？", "Replace with custom tone?"),
                            isPresented: $confirmsCustom, titleVisibility: .visible) {
            Button(ft("确认替换", "Replace")) {
                guard let url = customURL else { return }
                let lock = lockAfter
                runner.run({ try CallToneStore.setCustom(sourceURL: url, lockAfter: lock) }) { value in
                    status = value
                    runner.status = ft("已替换为自定义提示音并回读校验。打一通电话录音测试；不满意可一键还原。",
                                       "Custom tone written and verified. Test with a recorded call; restore anytime.")
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(ft("原始提示音先备份。替换后对方可能不知道正在录音，请遵守当地法律并取得同意。",
                    "Originals are backed up first. The other party may not know recording started — follow local law and get consent."))
        }
        .confirmationDialog(ft("还原原始提示音？", "Restore original tones?"),
                            isPresented: $confirmsRestore, titleVisibility: .visible) {
            Button(ft("确认还原", "Restore"), role: .destructive) {
                runner.run({ try CallToneStore.restore() }) { value in
                    status = value
                    runner.status = ft("已还原原始提示音。", "Original tones restored.")
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func refresh() {
        runner.run({ try CallToneStore.status() }) { status = $0 }
    }
}
