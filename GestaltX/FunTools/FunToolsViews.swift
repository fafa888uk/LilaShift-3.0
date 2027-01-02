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
    // Page-level explanatory small print was removed product-wide
    // (user decision): pages open on their controls, not on a
    // paragraph. The parameter stays so a page can still surface
    // one short functional line when it truly needs it.
    var note: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        List {
            if let note, !note.isEmpty {
                Section {
                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                }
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
        FunPage(title: ft("系统铃声导入", "System Ringtone Import")) {
            Section {
                NavigationLink {
                    LiveLibraryView(filter: .ringtone)
                } label: {
                    Label(ft("资源库与试听","Library and playback"), systemImage: "waveform")
                }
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
                                Text(tone.plistUpdated
                                    ? ft("已写入铃声索引", "Indexed in the ringtone list")
                                    : ft("未写入铃声索引，可能不会出现在设置列表",
                                         "Not indexed; may not appear in Settings"))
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
                    // iOS 26 puts a "Use as Ringtone" action in the
                    // system share sheet for audio files: this one
                    // tap is the direct route to setting the tone,
                    // with the Settings path as the stated fallback
                    // when the action is not offered.
                    ShareLink(item: exportURL) {
                        Label(ft("设为系统铃声…", "Set as system ringtone…"), systemImage: "bell.and.waves.left.and.right")
                    }
                    Text(ft("在分享面板里点「用作铃声」就能直接设上。若面板里没有这一项，去设置 > 声音与触感 > 电话铃声，选刚导入的铃声即可；也可以把文件分享到其他工具另行导入。",
                            "Tap \"Use as Ringtone\" in the share sheet to set it directly. If that action is not offered, go to Settings > Sounds & Haptics > Ringtone and pick the tone you just imported; sharing the file to another tool also works."))
                        .font(.caption).foregroundStyle(.secondary)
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
                runner.status = ft("已写入并校验：\(pair.0.name)（\(FunToolsPaths.bytes(pair.0.size))）。点下方「设为系统铃声」可直接设上；若未出现，重启后到设置 > 声音与触感查看——能否出现在设置列表不保证，仍没有说明系统媒体库未收录，可用导出文件另行导入。",
                                   "Written and verified: \(pair.0.name) (\(FunToolsPaths.bytes(pair.0.size))). Use \"Set as system ringtone\" below to set it directly. If it does not appear, reboot and check Settings > Sounds — appearance there is not guaranteed: if still absent, the media library did not register it; use the exported file instead.")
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
                    runner.run({ let indexed = try FunRingtones.delete(tone); return (tone.name, indexed) }) { (result: (String, Bool)) in
                        runner.status = ft("已删除 \(result.0)，备份在紫序文档/FunToolsBackups。",
                                           "Deleted \(result.0); backup kept in Documents/FunToolsBackups.")
                            + (result.1 ? "" : ft("但铃声索引条目未能同步移除，设置里可能仍显示一条失效条目，可稍后重试删除。",
                                                  " But the ringtone index entry could not be removed; Settings may still show a stale entry — retry the delete later."))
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
        FunPage(title: ft("应用容器管理", "App Container Manager")) {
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
                if shown.isEmpty {
                    Text(search.isEmpty
                         ? ft("还没有读到任何容器：点「重新扫描容器」再试；仍为空时多半是令牌通道不可用，列表下方会给出原因。", "No containers read yet: tap Rescan containers to retry; if it stays empty the token channel is likely unavailable and the reason appears below the list.")
                         : ft("没有匹配「\(search)」的容器，换个关键词试试。", "No containers match “\(search)”; try another search term."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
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
        FunPage(title: container.bundleID) {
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
        FunPage(title: ft("真清缓存", "True Cache Cleaner")) {
            // Ranked storage analysis, tiered per-app cleaning
            // and crash-log cleaning (CacheCleanEngine, WQ Files
            // design reference). The sections below keep the
            // earlier own-cache and per-container tools.
            CacheCleanSections()
            Section {
                NavigationLink {
                    DeepSlimView()
                } label: {
                    Label(ft("深度瘦身", "Deep Slimming"), systemImage: "scissors")
                }
            } header: {
                Text(ft("深度瘦身", "Deep Slimming"))
            }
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
            if let container = pendingApp {
                let report = measured[container.id]
                Text(ft("应用：\(container.bundleID)\n容器：\(container.path)\n将删除 \(report?.entries.count ?? 0) 个文件 · \(FunToolsPaths.bytes(report?.deletableBytes ?? 0))，删除不可恢复。",
                        "App: \(container.bundleID)\nContainer: \(container.path)\n\(report?.entries.count ?? 0) files · \(FunToolsPaths.bytes(report?.deletableBytes ?? 0)) will be deleted, permanently."))
            } else {
                Text(ft("只删除已测量的缓存文件，删除不可恢复。", "Only measured cache files are deleted, permanently."))
            }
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
    let items: [FunSwitch]
    let domain: PlistDomain
    @StateObject private var runner = FunRunner()
    @State private var states: [String: Bool] = [:]
    @State private var unknownKeys: Set<String> = []
    @State private var confirmsRestore = false

    var body: some View {
        FunPage(title: title) {
            Section {
                ForEach(items) { item in
                    Toggle(isOn: Binding(
                        get: { states[item.key] ?? false },
                        set: { newValue in toggle(item, on: newValue) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            if unknownKeys.contains(item.key) {
                                Text(ft("状态未确认：偏好文件读不到，已停用此开关。",
                                        "State unconfirmed: the preference file cannot be read, so this switch is disabled."))
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                    .disabled(runner.busy || unknownKeys.contains(item.key))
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
        runner.run({ () -> ([String: Bool], Set<String>) in
            var values: [String: Bool] = [:]
            var unknown: Set<String> = []
            for item in items {
                switch FunSwitches.state(of: item) {
                case .on: values[item.key] = true
                case .off: values[item.key] = false
                case .unknown: unknown.insert(item.key)
                }
            }
            return (values, unknown)
        }) { result in
            states = result.0
            unknownKeys = result.1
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
            items: FunSwitches.camera, domain: .camera)
    }
}

struct FunMetalHUDView: View {
    var body: some View {
        FunSwitchListView(
            title: ft("Metal 性能 HUD", "Metal Performance HUD"),
            items: [FunSwitches.metal], domain: .globalPreferences)
    }
}

struct FunClockFreezeView: View {
    var body: some View {
        FunSwitchListView(
            title: ft("时钟秒针冻结", "Freeze Clock Second Hand"),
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
        FunPage(title: ft("应用数据迁移", "App Data Migration")) {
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
    @State private var report: FunDuplicateScanReport?
    @State private var root: URL?
    @State private var pickingFolder = false
    @State private var chosen: Set<String> = []
    @State private var confirmsDelete = false
    @State private var containerMode = false
    @State private var scanning = false
    @State private var scanControl: FunDuplicateScanControl?
    @State private var scanGeneration = 0
    @State private var resultsStale = false

    var body: some View {
        FunPage(title: ft("重复文件查找", "Duplicate File Finder")) {
            Section {
                Button { pickingFolder = true } label: {
                    Label(ft("选择文件夹扫描", "Pick a folder to scan"), systemImage: "folder")
                }
                .disabled(runner.busy)
                Button { scan(FunToolsPaths.documents) } label: {
                    Label(ft("扫描紫序文档", "Scan LilaShift Documents"), systemImage: "doc.on.doc")
                }
                .disabled(runner.busy)
                Button { scanContainers() } label: {
                    Label(ft("扫描可达的应用容器", "Scan reachable app containers"), systemImage: "externaldrive.badge.magnifyingglass")
                }
                .disabled(runner.busy)
                Text(ft("容器扫描是紫序自有功能：先按大小分组、再用 SHA-256 确认。相册照片受系统访问限制，不在此扫描范围内。",
                        "The container scan is a LilaShift original: group by size first, then confirm with SHA-256. Photo-library pictures are outside its reach because of system access limits."))
                    .font(.caption2).foregroundStyle(.secondary)
                if runner.busy { ProgressView() }
                if scanning {
                    Button(role: .destructive) { scanControl?.cancel() } label: {
                        Label(ft("取消扫描", "Cancel scan"), systemImage: "xmark.circle")
                    }
                }
                if let root {
                    Text(root.path).font(.caption).foregroundStyle(.secondary)
                }
                if let report {
                    Text(scanStats(report))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if resultsStale {
                    Text(ft("扫描后文件已有变化，这份结果可能已过期，删除前请重新扫描。",
                            "Files changed after this scan; the result may be stale. Rescan before deleting."))
                        .font(.caption2).foregroundStyle(.orange)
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
                    Button(role: .destructive) { prepareDelete() } label: {
                        Label(ft("删除勾选的 \(chosen.count) 个副本", "Delete \(chosen.count) ticked copies"),
                              systemImage: "trash")
                    }
                    .disabled(chosen.isEmpty || runner.busy)
                }
            }
            FunStatusText(text: runner.status)
        }
        .onDisappear {
            // Leaving the page ends the scan cooperatively and
            // invalidates its result: a late completion must not
            // land on a page the user has already left.
            scanControl?.cancel()
            scanGeneration += 1
            scanning = false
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
                let paths = Array(chosen)
                let groups = groups
                if containerMode {
                    runner.run({ FunDuplicates.deleteContainerCopies(paths: paths, groups: groups) }) { report in
                        runner.status = report.summary
                        chosen = []
                        scanContainers()
                    }
                } else if let root {
                    runner.run({ FunDuplicates.delete(paths: paths, groups: groups, root: root) }) { report in
                        runner.status = report.summary
                        chosen = []
                        scan(root)
                    }
                }
            }
            Button(ft("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(ft("删除不可恢复。删除前会再次核对每个文件的大小与 SHA-256，内容已变化的文件不会被删除。每组若勾选了全部副本，该组会被拒绝删除。",
                    "Deletion is permanent. Each file's size and SHA-256 are re-verified right before removal; a file whose content changed is not deleted. A group with every copy ticked is refused."))
        }
    }

    /// Deletion is only offered after a staleness check: when
    /// the source changed since the scan, the user is told to
    /// rescan instead of confirming against an old result.
    /// (The delete engine re-verifies hashes either way.)
    private func prepareDelete() {
        guard let report else { confirmsDelete = true; return }
        runner.run({ report.hasStaleEntries() }) { stale in
            if stale {
                resultsStale = true
                runner.status = ft("扫描后已有文件发生变化，结果可能已过期。请重新扫描后再删除。",
                                   "Files changed after the scan; the result may be stale. Rescan before deleting.")
            } else {
                confirmsDelete = true
            }
        }
    }

    private func scanContainers() {
        let control = FunDuplicateScanControl()
        scanControl = control
        scanGeneration += 1
        let generation = scanGeneration
        scanning = true
        runner.run({ FunDuplicates.scanContainersDetailed(control: control) },
                   done: { result in
            scanning = false
            guard generation == scanGeneration else { return }
            if result.cancelled {
                runner.status = ft("扫描已取消。", "Scan cancelled.")
                return
            }
            root = nil
            containerMode = true
            chosen = []
            groups = result.groups
            report = result
            resultsStale = false
            runner.status = scanSummary(result, containerMode: true)
        }, onFailure: { _ in
            scanning = false
        })
    }

    private func scan(_ url: URL) {
        // Keep the previous scan on screen until the new one
        // succeeds; a failed scan must not look like "no
        // duplicates" by clearing the list first.
        let control = FunDuplicateScanControl()
        scanControl = control
        scanGeneration += 1
        let generation = scanGeneration
        scanning = true
        runner.run({ try FunDuplicates.scanDetailed(root: url, control: control) },
                   done: { result in
            scanning = false
            guard generation == scanGeneration else { return }
            if result.cancelled {
                runner.status = ft("扫描已取消。", "Scan cancelled.")
                return
            }
            root = url
            containerMode = false
            chosen = []
            groups = result.groups
            report = result
            resultsStale = false
            runner.status = scanSummary(result, containerMode: false)
        }, onFailure: { _ in
            scanning = false
        })
    }

    /// The status line is driven by the scan's completeness
    /// status, never by whether the group list happens to be
    /// empty: the absolute "no duplicates" sentence exists only
    /// in the `.completeNoDuplicates` branch (LS-AUDIT-0008).
    private func scanSummary(_ report: FunDuplicateScanReport, containerMode: Bool) -> String {
        switch report.status {
        case .completeNoDuplicates:
            return containerMode
                ? ft("已完整扫描 \(report.containersScanned) 个容器（\(report.scannedFileCount) 个文件），没有找到完全相同的重复文件。",
                     "Scanned \(report.containersScanned) containers (\(report.scannedFileCount) files) completely; no identical duplicate files found.")
                : ft("已完整扫描 \(report.scannedFileCount) 个文件，没有找到完全相同的重复文件。",
                     "Scanned all \(report.scannedFileCount) files; no identical duplicate files found.")
        case .completeWithDuplicates:
            return ft("扫描完成，找到 \(report.groups.count) 组重复文件（共扫描 \(report.scannedFileCount) 个文件）。",
                      "Scan complete: \(report.groups.count) duplicate groups found across \(report.scannedFileCount) files.")
        case .partialIncomplete:
            return ft("扫描未完整完成：\(report.failedFileCount) 个文件或目录读取失败。已找到 \(report.groups.count) 组重复；未能读取的部分不能断定没有重复文件。",
                      "Scan incomplete: \(report.failedFileCount) files or folders could not be read. \(report.groups.count) groups found so far; the unread remainder may still contain duplicates.")
        case .limitReached:
            return ft("扫描达到 \(FunDuplicates.maxFiles) 个文件上限后停止，结果不完整：已找到 \(report.groups.count) 组重复，其余文件未检查，不能断定没有更多重复文件。",
                      "Scan stopped at the \(FunDuplicates.maxFiles)-file limit and is incomplete: \(report.groups.count) groups found; the remaining files were not checked and may contain more duplicates.")
        case .cancelled:
            return ft("扫描已取消。", "Scan cancelled.")
        case .failed:
            return ft("扫描失败：没有任何应用容器可读，未能检查重复文件。",
                      "Scan failed: no app container could be read, so duplicate files could not be checked.")
        }
    }

    private func scanStats(_ report: FunDuplicateScanReport) -> String {
        var parts = [
            ft("已扫描 \(report.scannedFileCount) 个文件 · \(FunToolsPaths.bytes(report.scannedByteCount))",
               "Scanned \(report.scannedFileCount) files · \(FunToolsPaths.bytes(report.scannedByteCount))"),
        ]
        if report.skippedFileCount > 0 {
            parts.append(ft("跳过 \(report.skippedFileCount) 个（链接/空文件/超限）",
                            "skipped \(report.skippedFileCount) (links/empty/oversized)"))
        }
        if report.failedFileCount > 0 {
            parts.append(ft("读取失败 \(report.failedFileCount) 个",
                            "\(report.failedFileCount) unreadable"))
        }
        if report.excludedDirectoryCount > 0 {
            parts.append(ft("已排除紫序自有备份目录 \(report.excludedDirectoryCount) 个",
                            "excluded \(report.excludedDirectoryCount) LilaShift backup folder(s)"))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 9. Wi-Fi file sharing

struct FunWiFiShareView: View {
    @StateObject private var server = FunWiFiServer()
    @State private var files: [FunFileEntry] = []
    @State private var picking = false
    @State private var pendingDelete: FunFileEntry?
    @State private var status: String?
    /// Share target: the legacy WiFiShare folder by default, or
    /// any root the file browser can show (full browsing mode).
    @State private var targetPath: String?
    @State private var pinMode: FunWiFiPINMode = .randomPerStart
    @State private var allowUpload = true

    private var roots: [W6BrowserRoot] { W6FileBrowser.roots() }

    private var selectedRoot: URL {
        if let targetPath, let root = roots.first(where: { $0.id == targetPath }) {
            return root.url
        }
        return server.folder
    }

    private var isFolderMode: Bool { selectedRoot == server.folder }

    var body: some View {
        FunPage(title: ft("Wi-Fi 文件分享", "Wi-Fi File Sharing")) {
            Section {
                if server.isRunning {
                    if let address = server.address {
                        Text(address).font(.headline.monospaced())
                            .textSelection(.enabled)
                    }
                    if !server.pin.isEmpty {
                        LabeledContent(ft("访问 PIN（浏览器登录密码）", "PIN (browser sign-in password)"),
                                       value: server.pin)
                    }
                    Button(role: .destructive) { server.stop() } label: {
                        Label(ft("停止分享", "Stop sharing"), systemImage: "stop.circle")
                    }
                } else {
                    Picker(ft("分享目标", "Share target"), selection: $targetPath) {
                        Text(ft("共享文件夹", "Shared folder")).tag(String?.none)
                        ForEach(roots) { root in
                            Text(root.title).tag(String?.some(root.id))
                        }
                    }
                    Picker(ft("PIN 模式", "PIN mode"), selection: $pinMode) {
                        Text(ft("每次随机", "Random each time")).tag(FunWiFiPINMode.randomPerStart)
                        Text(ft("固定（存钥匙串）", "Fixed (stored in Keychain)")).tag(FunWiFiPINMode.fixed)
                    }
                    Toggle(ft("允许上传", "Allow uploads"), isOn: $allowUpload)
                    if !isFolderMode {
                        Text(ft("已选非共享根目录：该目录下全部文件都会对局域网内知道 PIN 的人可见（全浏览模式只接受浏览器登录密码、不接受链接里带 PIN 的旧书签）。请确认目录里没有私人文件再开始分享。",
                                "A non-shared root is selected: every file under it becomes visible to anyone on the LAN who knows the PIN (full-browse mode accepts only the browser sign-in password, not old PIN-in-link bookmarks). Check it holds no private files before starting."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Button {
                        server.start(root: selectedRoot, pinMode: pinMode,
                                     allowUpload: allowUpload)
                    } label: {
                        Label(ft("开始分享", "Start sharing"), systemImage: "wifi")
                    }
                }
                Text(ft("连接未加密：同一 Wi-Fi 下知道 PIN 的人都能访问分享内容，请只在可信网络开启，离开本页即停止。",
                        "This connection is not encrypted: anyone on the same Wi-Fi who learns the PIN can access the share. Only use it on a trusted network; leaving this page stops the server."))
                    .font(.caption).foregroundStyle(.orange)
                if let event = server.lastEvent {
                    Text(event).font(.caption).foregroundStyle(.secondary)
                }
            }
            if isFolderMode {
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
        FunPage(title: ft("通话录音提示音", "Call Recording Tone")) {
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
