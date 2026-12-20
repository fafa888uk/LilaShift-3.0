// SPDX-License-Identifier: GPL-3.0-only
//
//  DuoAdaptationView.swift
//  "Duo Full-Screen Adaptation" home entry: per-app toggles that
//  raise the SDK version LaunchServices has on record to the current system version, so
//  legacy apps (Douyin first) lay out adaptively on the iPhone
//  Duo inner display instead of letterboxing. Hosted by
//  FacetToolHost, so the hotd0g gate and token import are shared.
//  Bookkeeping records each app's original SDK before the first
//  force, scoped to its bundle container, so revert always
//  restores the real value. Apps already at/above 27.1 with no
//  LilaShift record are native: no toggle, never written back to
//  a guessed legacy version.
//

import Combine
import SwiftUI

private struct DuoOriginalSDK: Codable {
    var sdk: DuoSDKVersion
    var container: String
}

private struct DuoSavedState: Codable {
    var forced: [String]
    var originals: [String: DuoOriginalSDK]
}

enum DuoAppStatus {
    case native
    case forced
    case drifted
    case revertPending
    case legacy

    var label: String {
        switch self {
        case .native:
            return LilaCopy.localized("已原生适配", "Native")
        case .forced:
            return LilaCopy.localized("已强制全屏", "Forced")
        case .drifted:
            return LilaCopy.localized("需重新应用", "Re-apply needed")
        case .revertPending:
            return LilaCopy.localized("待还原", "Revert pending")
        case .legacy:
            return LilaCopy.localized("旧 SDK", "Legacy SDK")
        }
    }
}

@MainActor
final class DuoAdaptationModel: ObservableObject {
    @Published private(set) var apps: [DuoAppRecord] = []
    /// Rows with status/search key precomputed once per load, so
    /// rendering a row never re-derives anything on the main
    /// thread. visibleRows/pendingCount are cached derived
    /// state, refreshed only when their inputs change — the
    /// view body must not filter or recount per render (that,
    /// with a non-lazy stack of glass cards, froze this page).
    @Published private(set) var visibleRows: [DuoRowData] = []
    @Published private(set) var pendingCount = 0
    @Published private(set) var loading = false
    @Published private(set) var applying = false
    /// Counts from the most recent apply attempt, shown in the
    /// result alert and kept for the page to report honestly.
    @Published private(set) var lastApplySucceeded = 0
    @Published private(set) var lastApplyFailed = 0
    /// Refresh and apply are mutually exclusive; this token also
    /// drops a stale reload that finishes after a newer one.
    private var operationGeneration = 0
    @Published var selection: Set<String> = []
    @Published var search = "" {
        didSet { scheduleSearch() }
    }
    @Published var alertMessage: String?

    private var rows: [DuoRowData] = []
    private var appliedSearch = ""
    private var searchTask: Task<Void, Never>?

    private var forced: Set<String> = []
    private var originals: [String: DuoOriginalSDK] = [:]
    private static let stateKey = "DuoAdaptation.state.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.stateKey),
           let state = try? JSONDecoder().decode(DuoSavedState.self, from: data) {
            forced = Set(state.forced)
            originals = state.originals
            selection = forced
        }
    }

    private func persist() {
        let state = DuoSavedState(forced: forced.sorted(), originals: originals)
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.stateKey)
        }
    }

    private func original(of app: DuoAppRecord) -> DuoOriginalSDK? {
        guard let record = originals[app.bundleID],
              record.container == app.containerUUID else { return nil }
        return record
    }

    func status(of app: DuoAppRecord) -> DuoAppStatus {
        if original(of: app) != nil || forced.contains(app.bundleID) {
            if app.sdk == .target {
                return forced.contains(app.bundleID) ? .forced : .revertPending
            }
            if app.sdk < .target {
                return forced.contains(app.bundleID) ? .drifted : .legacy
            }
            return forced.contains(app.bundleID) ? .drifted : .native
        }
        return app.sdk >= .target ? .native : .legacy
    }

    func canToggle(_ app: DuoAppRecord) -> Bool {
        status(of: app) != .native
    }

    var pendingChanges: [String: DuoSDKVersion] {
        var changes: [String: DuoSDKVersion] = [:]
        for app in apps {
            let wanted = selection.contains(app.bundleID)
            if wanted, app.sdk != .target,
               app.sdk < .target || original(of: app) != nil {
                // Includes re-tagging apps we previously raised
                // above the system SDK (27.1 on iOS 27.0), which
                // caused top offset / black bars.
                changes[app.bundleID] = .target
            } else if !wanted, app.sdk == .target,
                      let record = original(of: app), record.sdk < .target {
                changes[app.bundleID] = record.sdk
            }
            // No original record: never guess a legacy version.
        }
        return changes
    }

    func setSelected(_ id: String, _ on: Bool) {
        guard !loading, !applying else { return }
        if on {
            selection.insert(id)
        } else {
            selection.remove(id)
        }
        refreshDerived()
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = search
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self, self.search == query else { return }
            self.appliedSearch = query
            self.refreshDerived()
        }
    }

    private func refreshDerived() {
        let query = appliedSearch.lowercased()
        visibleRows = query.isEmpty
            ? rows
            : rows.filter { $0.searchKey.contains(query) }
        pendingCount = pendingChanges.count
    }

    private func rebuildRows() {
        rows = apps.map { app in
            DuoRowData(app: app, status: status(of: app),
                       canToggle: canToggle(app),
                       searchKey: (app.name + "\n" + app.bundleID).lowercased())
        }
        refreshDerived()
    }

    /// Refresh is mutually exclusive with apply: it never runs
    /// while an apply is in flight (the post-apply reload is
    /// issued only after `applying` clears), and a failed refresh
    /// keeps the previous list and any pending selection.
    func reload(preservingAlert: Bool = false) {
        guard !loading, !applying else { return }
        loading = true
        operationGeneration += 1
        let generation = operationGeneration
        Task {
            let result: Result<[DuoAppRecord], Error> =
                await Task.detached(priority: .userInitiated) {
                    do {
                        return .success(try DuoAdaptationEngine.loadApps().filter {
                            !($0.signer.isEmpty && $0.bundleID.hasPrefix("com.apple."))
                        })
                    }
                    catch { return .failure(error) }
                }.value
            guard generation == operationGeneration else { return }
            loading = false
            switch result {
            case .success(let list):
                apps = list
                reconcile()
                rebuildRows()
            case .failure(let error):
                let kept = apps.isEmpty
                    ? LilaCopy.localized("还没有可保留的应用列表，可点刷新重试。",
                                         "No previous app list to keep; tap Refresh to retry.")
                    : LilaCopy.localized("已保留上次应用列表与待应用选择，未做任何写入。",
                                         "The previous app list and pending selection were kept; nothing was written.")
                let message = L("Failed:") + " " + error.localizedDescription + "\n" + kept
                if preservingAlert, let existing = alertMessage {
                    // Never let the follow-up refresh erase the
                    // apply result the user has not seen yet.
                    alertMessage = existing + "\n" + LilaCopy.localized(
                        "随后刷新列表失败：", "Refreshing the list afterwards failed: ")
                        + error.localizedDescription
                } else {
                    alertMessage = message
                }
            }
        }
    }

    /// Keep bookkeeping in line with what is installed now. A
    /// container change means update/reinstall: the record was
    /// rebuilt from the new binary, so old originals are dropped.
    private func reconcile() {
        let byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0) })
        for (id, record) in originals {
            guard let app = byID[id] else {
                originals[id] = nil
                continue
            }
            if record.container != app.containerUUID {
                originals[id] = nil
                if app.sdk >= .target {
                    forced.remove(id)
                    selection.remove(id)
                }
            }
        }
        forced = forced.filter { byID[$0] != nil }
        selection = selection.filter { byID[$0] != nil }
        persist()
    }

    func apply() {
        let changes = pendingChanges
        // Mutually exclusive with refresh and with itself: a
        // second tap while loading/applying is a no-op, and the
        // buttons are disabled in both states as well.
        guard !changes.isEmpty, !applying, !loading else { return }
        applying = true
        operationGeneration += 1
        let selectionBefore = selection
        // Record originals before the first force.
        for app in apps where changes[app.bundleID] == .target
            && original(of: app) == nil {
            originals[app.bundleID] = DuoOriginalSDK(
                sdk: app.sdk, container: app.containerUUID)
        }
        persist()
        Task {
            let result: Result<String, Error> =
                await Task.detached(priority: .userInitiated) {
                    do { return .success(try DuoAdaptationEngine.apply(changes: changes)) }
                    catch { return .failure(error) }
                }.value
            applying = false
            switch result {
            case .success(let summary):
                // The engine verifies the whole store and reports
                // how many apps it actually wrote; an app that
                // vanished between listing and applying is not
                // counted as a success here.
                let verified = (summary.contains("没有需要写入")
                    || summary.contains("no changes to write"))
                    ? 0
                    : summary.split(whereSeparator: { !$0.isNumber })
                        .first.flatMap { Int($0) } ?? changes.count
                lastApplySucceeded = min(verified, changes.count)
                lastApplyFailed = changes.count - lastApplySucceeded
                for (id, version) in changes {
                    if version == .target {
                        forced.insert(id)
                    } else {
                        forced.remove(id)
                    }
                }
                persist()
                alertMessage = LilaCopy.localized(
                    "应用完成：成功 \(lastApplySucceeded) 项，失败 \(lastApplyFailed) 项。",
                    "Apply finished: \(lastApplySucceeded) succeeded, \(lastApplyFailed) failed.")
                    + "\n" + summary + "\n" + LilaCopy.localized(
                    "重启 iPhone 后生效。若某应用重启后没变化，回到本页重新应用。个别应用强制后可能有界面小毛病（如抖音大屏滑动卡顿），关掉开关应用即可还原。",
                    "Restart the iPhone to apply. If an app has not changed after the restart, apply again here. Some forced apps may glitch (for example Douyin scrolling on the inner display); switch it off and apply to revert.")
            case .failure(let error):
                // The engine writes atomically with rollback, so a
                // failure confirms zero items; restore the exact
                // pre-apply selection so the user can retry, and
                // keep the recorded originals (needed if any item
                // did land before a rollback failure).
                lastApplySucceeded = 0
                lastApplyFailed = changes.count
                selection = selectionBefore
                refreshDerived()
                alertMessage = LilaCopy.localized(
                    "应用失败：确认成功 0 项，失败 \(lastApplyFailed) 项。待应用选择已保留，可直接重试。",
                    "Apply failed: 0 confirmed succeeded, \(lastApplyFailed) failed. Your pending selection was kept; you can retry directly.")
                    + "\n" + L("Failed:") + " " + error.localizedDescription
            }
            reload(preservingAlert: true)
        }
    }
}


/// Precomputed row: everything the cell shows, derived once per
/// load. Equatable so a toggle re-renders only the flipped row
/// instead of every card in the list.
struct DuoRowData: Identifiable, Equatable {
    let app: DuoAppRecord
    let status: DuoAppStatus
    let canToggle: Bool
    let searchKey: String
    var id: String { app.bundleID }
}

private struct DuoAppRow: View, Equatable {
    let row: DuoRowData
    let isOn: Bool
    let applying: Bool
    let onToggle: (Bool) -> Void

    static func == (a: DuoAppRow, b: DuoAppRow) -> Bool {
        a.row == b.row && a.isOn == b.isOn && a.applying == b.applying
    }

    var body: some View {
        // Lightweight panel for list rows: gradient + rim only,
        // no compositingGroup/shadow raster per card (the full
        // glass panel on hundreds of rows dropped frames and
        // made taps feel dead while scrolling).
        HStack(spacing: LilaSpacing.medium) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.app.name)
                    .font(.headline)
                    .foregroundStyle(LilaColors.ink)
                    .lineLimit(1)
                Text(row.app.bundleID)
                    .font(.caption)
                    .foregroundStyle(LilaColors.muted)
                    .lineLimit(1)
                Text(LilaCopy.localized(
                    "SDK \(row.app.sdk) · \(row.status.label)",
                    "SDK \(row.app.sdk) · \(row.status.label)"))
                    .font(.caption)
                    .foregroundStyle(row.status == .forced ? LilaColors.brand : LilaColors.muted)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: onToggle))
                .labelsHidden()
                .disabled(!row.canToggle || applying)
        }
        .padding(NativeDesign.panelPadding)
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

struct DuoAdaptationView: View {
    @StateObject private var model = DuoAdaptationModel()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
                header
                if model.loading && model.apps.isEmpty {
                    HStack(spacing: LilaSpacing.small) {
                        ProgressView()
                        Text(LilaCopy.localized("正在读取已安装应用…", "Reading installed apps…"))
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
                ForEach(model.visibleRows) { row in
                    DuoAppRow(row: row,
                              isOn: model.selection.contains(row.id),
                              applying: model.applying || model.loading) { on in
                        model.setSelected(row.id, on)
                    }
                    .equatable()
                }
                if !model.loading && model.apps.isEmpty {
                    Text(LilaCopy.localized(
                        "还没有读到应用列表。点下方刷新重试；若一直失败，说明当前 iOS 已修复 hotd0g 通道或签名不被接受，紫序其他功能不受影响。",
                        "No app list yet. Refresh below to retry; persistent failure means this iOS version patched the hotd0g channel or the signature is not accepted. Other LilaShift features are unaffected."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
            }
            .padding(LilaSpacing.medium)
        }
        .searchable(text: $model.search,
                    prompt: LilaCopy.localized("搜索应用", "Search apps"))
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: LilaSpacing.medium) {
                Button(LilaCopy.localized("刷新", "Refresh")) { model.reload() }
                    .buttonStyle(.bordered)
                    .disabled(model.loading || model.applying)
                Spacer()
                Button(applyTitle) { model.apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.pendingCount == 0 || model.applying || model.loading)
            }
            .padding(LilaSpacing.medium)
            .background(.ultraThinMaterial)
        }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } })) {
            Button(L("OK"), role: .cancel) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .task { model.reload() }
        .accessibilityIdentifier("duo-adaptation.page")
    }

    private var applyTitle: String {
        let count = model.pendingCount
        return count == 0
            ? LilaCopy.localized("应用", "Apply")
            : LilaCopy.localized("应用 \(count) 项", "Apply \(count)")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(LilaCopy.localized(
                "把旧 SDK 应用在 LaunchServices 里的 SDK 标记升到当前系统版本，让它在 iPhone Duo 内屏自适应铺满（如抖音），不改应用本体、不重签名。已原生适配的应用不会被动。",
                "Raise the SDK tag LaunchServices holds for legacy apps to the current system version so they lay out adaptively on the iPhone Duo inner display (for example Douyin), without modifying or re-signing the app. Natively adapted apps are never touched."))
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
            Text(LilaCopy.localized(
                "需要 hotd0g 通道。写入前自动备份缓存，只改 SDK 标记与校验和并回读校验；应用后重启手机生效。强制不等于官方原生适配，个别应用可能有界面小毛病，可随时还原。",
                "Needs the hotd0g channel. The cache is backed up first; only the SDK tag and checksum change, verified by read-back. Restart the phone after applying. Forcing is not official native adaptation and some apps may glitch; revert any time."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
        }
    }

}
