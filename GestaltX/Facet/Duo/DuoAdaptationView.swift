// SPDX-License-Identifier: GPL-3.0-only
//
// The SDK field describes a configuration, not a rendered window. Reading
// that field and reviewing the three displays are separate operations.
import Combine
import SwiftUI

enum DuoAppStatus: Equatable {
    // Classification for legacy batch selection only, never a UI verdict.
    case native, previous, legacy
}

private extension DuoCheckResult {
    var label: String {
        switch self {
        case .pending: return LilaCopy.localized("待处理", "Pending")
        case .confirmed: return LilaCopy.localized("配置已确认", "Configuration confirmed")
        case .unchanged: return LilaCopy.localized("未发生变化", "Unchanged")
        case .skipped: return LilaCopy.localized("已跳过", "Skipped")
        case .failed: return LilaCopy.localized("处理失败", "Check failed")
        case .rolledBack: return LilaCopy.localized("已回滚至原记录值", "Reverted to recorded value")
        }
    }
}

private extension DuoSurface {
    var label: String {
        switch self {
        case .outer: return LilaCopy.localized("外屏", "Outer")
        case .landscape: return LilaCopy.localized("内屏横向", "Inner landscape")
        case .portrait: return LilaCopy.localized("内屏纵向", "Inner portrait")
        }
    }
}

private extension DuoObservation {
    var label: String {
        switch self {
        case .untested: return LilaCopy.localized("待实测", "Untested")
        case .normal: return LilaCopy.localized("正常", "Normal")
        case .windowed: return LilaCopy.localized("主动分屏或窗口模式", "Intentional split or windowed mode")
        case .narrow: return LilaCopy.localized("窄窗", "Narrow window")
        case .content: return LilaCopy.localized("内容未展开", "Content not expanded")
        case .navigation: return LilaCopy.localized("导航栏错位", "Misplaced navigation")
        case .touch: return LilaCopy.localized("触控异常", "Touch issue")
        case .incompatible: return LilaCopy.localized("当前版本不兼容", "Incompatible version")
        }
    }
}

private extension DuoFindings {
    var summary: String {
        DuoSurface.allCases.map { $0.label + " · " + self[$0].label }.joined(separator: "\n")
    }
}

struct DuoRowData: Identifiable, Equatable {
    let app: DuoAppRecord
    let reading: DuoReading
    let canToggle: Bool
    let searchKey: String
    let original: DuoSDKVersion?
    let staleOriginal: Bool
    let outcome: DuoCheckResult?
    let confirmed: Bool
    let restartPending: Bool
    let review: DuoReview
    let history: DuoReview?
    var id: String { app.bundleID }

    var configuration: String {
        if confirmed, review.findings.innerUntested, outcome != .rolledBack {
            return LilaCopy.localized("配置已确认，内屏待实测", "Configuration confirmed; inner display untested")
        }
        return outcome?.label ?? LilaCopy.localized("配置待核对", "Configuration not checked")
    }
}

@MainActor
final class DuoAdaptationModel: ObservableObject {
    @Published private(set) var visibleRows: [DuoRowData] = []
    @Published private(set) var pendingCount = 0
    @Published private(set) var loading = false
    @Published private(set) var applying = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var batchMessage: String?
    @Published var search = "" {
        didSet { scheduleSearch() }
    }

    private var apps: [DuoAppRecord] = []
    private var rows: [DuoRowData] = []
    private var appliedSearch = ""
    private var searchTask: Task<Void, Never>?
    private var operationGeneration = 0
    private var session = DuoSession()
    private let defaults: UserDefaults
    private let legacy: DuoSavedState
    private var history: [String: DuoReview]
    private static let notesKey = "DuoAdaptation.observations.v2"
    private(set) var fresh = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        legacy = defaults.data(forKey: "DuoAdaptation.state.v1").flatMap {
            try? JSONDecoder().decode(DuoSavedState.self, from: $0)
        } ?? DuoSavedState()
        history = defaults.data(forKey: Self.notesKey).flatMap {
            try? JSONDecoder().decode([String: DuoReview].self, from: $0)
        } ?? [:]
    }

    var busy: Bool { loading || applying }
    var empty: Bool { apps.isEmpty }
    func selected(_ id: String) -> Bool { session.pending.contains(id) }

    func row(for install: DuoInstallation) -> DuoRowData? {
        rows.first { $0.reading.install == install }
    }

    func status(of app: DuoAppRecord) -> DuoAppStatus {
        if let reading = session.readings[app.bundleID], legacy.original(for: reading.install) != nil {
            return .previous
        }
        return app.sdk >= .target ? .native : .legacy
    }

    func canToggle(_ app: DuoAppRecord) -> Bool {
        fresh && !app.containerUUID.isEmpty && status(of: app) != .native
    }

    func setSelected(_ row: DuoRowData, _ on: Bool) {
        guard !busy, canToggle(row.app) else { return }
        session.setPending(row.reading, on)
        rebuildRows()
    }

    func update(_ surface: DuoSurface, to value: DuoObservation, for reading: DuoReading) {
        let id = reading.install.id
        guard session.readings[id] == reading else { return }
        var current = session.reviews[id] ?? DuoReview(reading: reading)
        current.findings[surface] = value
        save(current, changed: surface)
    }

    func save(_ review: DuoReview, changed: DuoSurface? = nil) {
        let id = review.reading.install.id
        guard fresh, !busy, session.readings[id] == review.reading else { return }
        var next = history
        var aggregate = history[id]?.reading == review.reading ? history[id] ?? review : review
        if let changed { aggregate.findings[changed] = review.findings[changed] }
        aggregate.restartChecked = review.restartChecked
        next[id] = aggregate
        do {
            let data = try JSONEncoder().encode(next)
            defaults.set(data, forKey: Self.notesKey)
            guard defaults.data(forKey: Self.notesKey) == data else {
                throw CocoaError(.fileWriteUnknown)
            }
            history = next
            session.record(review)
            rebuildRows()
            errorMessage = nil
        } catch {
            errorMessage = LilaCopy.localized("本地实测记录保存失败，请检查可用空间并重试。", "Could not save the local test record. Check free space and try again.")
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = search
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self, self.search == query else { return }
            self.appliedSearch = query.lowercased()
            self.refreshDerived()
        }
    }

    private func refreshDerived() {
        visibleRows = appliedSearch.isEmpty ? rows : rows.filter { $0.searchKey.contains(appliedSearch) }
        pendingCount = session.pending.count
    }

    private func rebuildRows() {
        let oldForced = Set(legacy.forced)
        rows = apps.compactMap { app -> DuoRowData? in
            let id = app.bundleID
            guard let reading = session.readings[id] else { return nil }
            let original = legacy.original(for: reading.install)
            let review = session.reviews[id] ?? DuoReview(reading: reading)
            let previous = history[id]
            let result = session.outcomes[id]
            return DuoRowData(app: app, reading: reading, canToggle: canToggle(app),
                              searchKey: (app.name + "\n" + id).lowercased(),
                              original: original,
                              staleOriginal: legacy.originals[id] != nil && original == nil,
                              outcome: result ?? (selected(id) ? .pending : nil),
                              confirmed: session.confirmed[id] == reading,
                              restartPending: oldForced.contains(id) && original != nil
                                && original != app.sdk && !review.restartChecked,
                              review: review,
                              history: previous?.reading == reading && previous != review ? previous : nil)
        }
        refreshDerived()
    }

    func invalidate() {
        operationGeneration += 1
        loading = false
        applying = false
        fresh = false
        batchMessage = nil
        session.invalidate()
        rebuildRows()
    }

    func reload() { read(requests: [:]) }

    func apply() {
        guard fresh, !busy, !session.pending.isEmpty else { return }
        read(requests: session.readings.filter { session.pending.contains($0.key) })
    }

    func verify(_ row: DuoRowData, againstOriginal: Bool = false) {
        guard fresh, !busy, session.readings[row.id] == row.reading else { return }
        var originals: [String: DuoSDKVersion] = [:]
        if againstOriginal {
            guard let original = legacy.original(for: row.reading.install) else { return }
            originals[row.id] = original
        }
        read(requests: [row.id: row.reading], originals: originals)
    }

    /// Both paths use a single fresh list. Nothing in the UI invokes the
    /// legacy writer. A completed read is not evidence of a layout change.
    private func read(requests: [String: DuoReading], originals: [String: DuoSDKVersion] = [:]) {
        guard !busy else { return }
        loading = requests.isEmpty
        applying = !requests.isEmpty
        operationGeneration += 1
        let generation = operationGeneration
        errorMessage = nil
        batchMessage = nil
        let names = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0.name) })
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws -> ([DuoAppRecord], [String: DuoReading]) in
                    let list = try DuoAdaptationEngine.loadApps().filter {
                        !($0.signer.isEmpty && $0.bundleID.hasPrefix("com.apple."))
                    }
                    let hints = SharedApplicationInventory.shared.cachedGenerations()
                    var readings: [String: DuoReading] = [:]
                    for app in list {
                        guard readings[app.bundleID] == nil else { throw CocoaError(.fileReadCorruptFile) }
                        readings[app.bundleID] = DuoReading(app, cachedGeneration: hints[app.bundleID])
                    }
                    return (list, readings)
                }
            }.value
            guard let self, generation == self.operationGeneration else { return }
            self.loading = false
            self.applying = false
            let observed: [String: DuoReading]?
            switch result {
            case let .success((list, readings)):
                self.apps = list
                self.fresh = true
                observed = readings
            case .failure:
                observed = nil
                self.fresh = false
                self.session.invalidate()
                self.errorMessage = LilaCopy.localized(
                    "本次读取未通过。已保留之前的列表与待核对选择，刷新后再试。未更改应用。",
                    "Read failed. Previous rows and pending selections were kept. Refresh to retry. No apps changed.")
            }
            let batch = DuoAdaptationEngine.verifyConfigurations(
                requests: requests, observed: observed, confirmed: self.session.confirmed, originals: originals)
            self.session.accept(batch, requests: requests, observed: observed)
            if !requests.isEmpty {
                self.batchMessage = DuoCheckResult.allCases.compactMap { state -> String? in
                    let count = batch.count(state)
                    guard count > 0 else { return nil }
                    let list = (state == .skipped || state == .failed)
                        ? " · " + batch.summaryNames(for: state, names: names) : ""
                    return "\(state.label) \(count)\(list)"
                }.joined(separator: "\n")
            }
            self.rebuildRows()
        }
    }
}

private struct DuoAppRow: View, Equatable {
    let row: DuoRowData
    let isOn: Bool
    let busy: Bool
    let onToggle: (Bool) -> Void
    let onDetails: () -> Void

    static func == (a: DuoAppRow, b: DuoAppRow) -> Bool {
        a.row == b.row && a.isOn == b.isOn && a.busy == b.busy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Button(action: onDetails) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.app.name).font(.headline)
                        Text(row.app.bundleID).font(.caption).foregroundStyle(LilaColors.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(LilaColors.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(LilaCopy.localized("查看兼容性详情与原设置", "Review compatibility and original settings"))
            Text("SDK \(row.app.sdk) · \(row.configuration)")
                .font(.subheadline)
                .foregroundStyle(row.confirmed ? LilaColors.brand : LilaColors.ink)
            if row.restartPending {
                Text(LilaCopy.localized("旧版记录 · 待重新启动验证", "Previous setting · restart check pending"))
                    .font(.footnote)
            }
            if row.review.findings != DuoFindings() {
                Text(row.review.findings.summary).font(.footnote).foregroundStyle(LilaColors.muted)
            } else if row.history != nil {
                Text(LilaCopy.localized("有历史实测记录，当前版本待复核", "Past observations available; verify this version"))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
            }
            if row.canToggle || isOn {
                Toggle(LilaCopy.localized("加入批量核对", "Include in batch check"),
                       isOn: Binding(get: { isOn }, set: onToggle))
                    .font(.subheadline)
                    .disabled(!row.canToggle || busy)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(NativeDesign.panelPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LilaSpacing.cardRadius, style: .continuous)
                .fill(LinearGradient(colors: [NativeDesign.glass, NativeDesign.glassClear],
                                     startPoint: .top, endPoint: .bottom)))
        .overlay(
            RoundedRectangle(cornerRadius: LilaSpacing.cardRadius, style: .continuous)
                .stroke(NativeDesign.rim, lineWidth: 0.5)
                .allowsHitTesting(false))
        .accessibilityIdentifier("duo-adaptation.\(row.app.bundleID)")
    }
}

private struct DuoCompatibilityDetails: View {
    @ObservedObject var model: DuoAdaptationModel
    let install: DuoInstallation
    @Environment(\.dismiss) private var dismiss
    @State private var showRecovery = false

    var body: some View {
        NavigationStack {
            Form {
                if let row = model.row(for: install) {
                    configuration(row)
                    observations(row)
                    recovery(row)
                    guidance
                } else {
                    Text(LilaCopy.localized(
                        "应用已不在当前列表或安装记录发生变化。请返回列表重新选择，旧结论已停用。",
                        "The app is missing or its installation changed. Choose it again; previous results are inactive."))
                }
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red)
                    Button(LilaCopy.localized("重试读取", "Retry read")) { model.reload() }
                        .disabled(model.busy)
                }
            }
            .navigationTitle(LilaCopy.localized("兼容性详情", "Compatibility"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(LilaCopy.localized("完成", "Done")) { dismiss() }
                }
            }
        }
    }

    private func configuration(_ row: DuoRowData) -> some View {
        Section {
            Text(row.app.name).font(.headline)
            Text(row.id).font(.caption).textSelection(.enabled)
            if let build = install.buildHint {
                Text(LilaCopy.localized("本地清单构建号：\(build)（仅供参考）", "Cached build: \(build) (reference only)"))
            }
            Text("SDK \(row.app.sdk) · \(row.configuration)")
            if row.outcome == .failed {
                Text(LilaCopy.localized("读取失败或配置与目标不符，未确认成功。", "Read failed or configuration differs from the requested value."))
            }
            Button(LilaCopy.localized("只核对本应用配置", "Check only this app")) {
                model.verify(row)
            }
            .disabled(model.busy || !model.fresh)
        }
    }

    private func observations(_ row: DuoRowData) -> some View {
        Section {
            if let history = row.history {
                DisclosureGroup(LilaCopy.localized("上次记录（非本次验证）", "Previous notes, not current verification")) {
                    Text(history.findings.summary)
                }
            }
            if row.restartPending {
                Button(LilaCopy.localized("已重启并重新打开应用", "I restarted and reopened the app")) {
                    var review = row.review
                    review.restartChecked = true
                    model.save(review)
                }
            }
            ForEach(DuoSurface.allCases, id: \.self) { surface in
                Picker(surface.label, selection: Binding(
                    get: { row.review.findings[surface] },
                    set: { value in model.update(surface, to: value, for: row.reading) }
                )) {
                    ForEach(DuoObservation.allCases, id: \.self) { value in
                        Text(value.label).tag(value)
                    }
                }
                .pickerStyle(.navigationLink)
            }
        } header: {
            Text(LilaCopy.localized("我的实测", "My observations"))
        } footer: {
            Text(LilaCopy.localized(
                "仅记录你亲自验证的结果。版本信息可能不完整，重新进入前台时上次结论只作参考。",
                "Record only what you observed. Version data may be incomplete, so prior findings become history on return."))
        }
        .disabled(model.busy || !model.fresh)
    }

    private func recovery(_ row: DuoRowData) -> some View {
        Section {
            DisclosureGroup(isExpanded: $showRecovery) {
                Text(LilaCopy.localized(
                    "若是系统分屏，将中间分隔条拖到一侧，保留需要的应用。若原本主动选择了分屏，请保留原设置。退出后重新打开应用，再核对内屏和外屏。",
                    "To exit Split View, drag the divider to one side to keep the app you want. Keep intentional split settings. Reopen the app and check both displays."))
                if let original = row.original {
                    Text(LilaCopy.localized(
                        "旧版记录 SDK \(original)。这是历史参考，紫序不会写回系统数据库。退出分屏不会撤销旧版的标记。可先检查应用更新，再比对当前值。",
                        "Historical SDK \(original). LilaShift does not write to the system database. Leaving Split View does not undo an old tag. Check for app updates and compare the current value."))
                    Button(LilaCopy.localized("核对是否已回到原设置", "Check against original value")) {
                        model.verify(row, againstOriginal: true)
                    }
                    .disabled(model.busy || !model.fresh)
                } else {
                    Text(row.staleOriginal
                         ? LilaCopy.localized("旧还原记录属于其他安装实例，已隔离。", "The old record belongs to a different installation and is isolated.")
                         : LilaCopy.localized("无本次安装的原值记录，不猜测原始 SDK。", "No original value for this installation; no SDK value is assumed."))
                }
                if let url = URL(string: "https://support.apple.com/guide/iphone/iphrj13y9uxz/ios") {
                    Link(LilaCopy.localized("Apple 分屏与全屏指南", "Apple Split View guide"), destination: url)
                }
            } label: {
                Text(LilaCopy.localized("恢复原设置 · 操作指南与核对", "Restore original settings · steps and checks"))
            }
        }
    }

    private var guidance: some View {
        Section {
            Text(LilaCopy.localized(
                "先从外屏启动，然后展开、旋转、切后台再返回。再从内屏冷启动，合上后重新展开。检查内容、导航栏和触控位置是否同步。",
                "Launch on the outer display, unfold, rotate and resume from the background. Cold launch inside, fold and unfold again. Check content, navigation and touch targets."))
            if install.id == "com.ss.iphone.ugc.Aweme" {
                Text(LilaCopy.localized(
                    "抖音：横向视频留黑可能正常。重点检查频道栏是否重叠，底部的首页、加号和消息是否错位，点击位置是否对应。",
                    "Douyin: letterboxing a landscape video may be normal. Check overlapping channels, misplaced Home, plus and Messages controls, and touch locations."))
            }
            Text(LilaCopy.localized(
                "整窗居中窄长请记录「窄窗」。底栏已铺满而搜索或列表挤在角落，请记录「内容未展开」。后者可能需要应用本身更新布局。",
                "Use Narrow window for a centered phone window. If the bar spans the display but lists stay in one corner, choose Content not expanded. That may require an update from the app developer."))
        } header: {
            Text(LilaCopy.localized("实测步骤", "Test steps"))
        }
    }
}

struct DuoAdaptationView: View {
    @StateObject private var model = DuoAdaptationModel()
    @State private var detail: DuoInstallation?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                header
                if model.busy {
                    ProgressView(LilaCopy.localized("正在核对应用列表…", "Checking app list…"))
                }
                if let message = model.batchMessage {
                    Text(message).font(.subheadline).textSelection(.enabled)
                }
                if let error = model.errorMessage {
                    LilaDiagnosticCard(message: error, details: error, retry: { model.reload() })
                }
                ForEach(model.visibleRows) { row in
                    DuoAppRow(row: row, isOn: model.selected(row.id), busy: model.busy,
                              onToggle: { model.setSelected(row, $0) },
                              onDetails: { detail = row.reading.install })
                        .equatable()
                }
                if model.empty && !model.busy && model.errorMessage == nil {
                    Text(LilaCopy.localized("还没有读到应用列表，请刷新重试。", "No apps read yet. Refresh to retry."))
                }
            }
            .padding(LilaSpacing.medium)
        }
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $model.search, prompt: LilaCopy.localized("搜索应用", "Search apps"))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: LilaSpacing.medium) { controls }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: LilaSpacing.small) { controls }
            }
            .disabled(model.busy)
            .padding(LilaSpacing.medium)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial)
        }
        .sheet(item: $detail) { install in
            DuoCompatibilityDetails(model: model, install: install)
        }
        .task { model.reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.invalidate() }
            if phase == .active && !model.fresh { model.reload() }
        }
        .accessibilityIdentifier("duo-adaptation.page")
    }

    @ViewBuilder private var controls: some View {
        Button(LilaCopy.localized("刷新", "Refresh")) { model.reload() }
            .buttonStyle(.bordered)
        Button(LilaCopy.localized("核对 \(model.pendingCount) 项", "Check \(model.pendingCount)")) { model.apply() }
            .buttonStyle(.borderedProminent)
            .disabled(!model.fresh || model.pendingCount == 0)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(LilaCopy.localized(
                "点应用名称查看内外屏实测记录和原设置。旧版 SDK 或有历史设置的应用可批量核对。",
                "Tap an app for display observations and original settings. Check legacy or previously configured apps in batches."))
                .font(.subheadline)
            Text(LilaCopy.localized(
                "核对只会重新读取配置，不改写应用或系统。SDK 数值不代表内屏布局正常；窗口大小和内容是否重排需要分别实测。",
                "Checking only reads configuration. SDK values do not prove layout compatibility. Test window size and content reflow separately."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
        }
    }
}
