// SPDX-License-Identifier: GPL-3.0-only
//
//  DuoAdaptationView.swift
//  "Duo Full-Screen Adaptation" home entry: per-app toggles that
//  raise the SDK version LaunchServices has on record to 27.1, so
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
    @Published private(set) var loading = false
    @Published private(set) var applying = false
    @Published var selection: Set<String> = []
    @Published var search = ""
    @Published var alertMessage: String?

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
            return .native
        }
        return app.sdk >= .target ? .native : .legacy
    }

    func canToggle(_ app: DuoAppRecord) -> Bool {
        status(of: app) != .native
    }

    var visibleApps: [DuoAppRecord] {
        apps.filter { app in
            search.isEmpty
                || app.name.localizedCaseInsensitiveContains(search)
                || app.bundleID.localizedCaseInsensitiveContains(search)
        }
    }

    var pendingChanges: [String: DuoSDKVersion] {
        var changes: [String: DuoSDKVersion] = [:]
        for app in apps {
            let wanted = selection.contains(app.bundleID)
            if wanted, app.sdk < .target {
                changes[app.bundleID] = .target
            } else if !wanted, app.sdk == .target,
                      let record = original(of: app), record.sdk < .target {
                changes[app.bundleID] = record.sdk
            }
            // No original record: never guess a legacy version.
        }
        return changes
    }

    func binding(for app: DuoAppRecord) -> Binding<Bool> {
        Binding(
            get: { self.selection.contains(app.bundleID) },
            set: { on in
                if on {
                    self.selection.insert(app.bundleID)
                } else {
                    self.selection.remove(app.bundleID)
                }
            })
    }

    func reload() {
        guard !loading, !applying else { return }
        loading = true
        Task {
            let result: Result<[DuoAppRecord], Error> =
                await Task.detached(priority: .userInitiated) {
                    do { return .success(try DuoAdaptationEngine.loadApps()) }
                    catch { return .failure(error) }
                }.value
            loading = false
            switch result {
            case .success(let list):
                apps = list.filter {
                    !($0.signer.isEmpty && $0.bundleID.hasPrefix("com.apple."))
                }
                reconcile()
            case .failure(let error):
                alertMessage = L("Failed:") + " " + error.localizedDescription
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
        guard !changes.isEmpty, !applying else { return }
        applying = true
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
                for (id, version) in changes {
                    if version == .target {
                        forced.insert(id)
                    } else {
                        forced.remove(id)
                    }
                }
                persist()
                alertMessage = summary + "\n" + LilaCopy.localized(
                    "重启 iPhone 后生效。若某应用重启后没变化，回到本页重新应用。个别应用强制后可能有界面小毛病（如抖音大屏滑动卡顿），关掉开关应用即可还原。",
                    "Restart the iPhone to apply. If an app has not changed after the restart, apply again here. Some forced apps may glitch (for example Douyin scrolling on the inner display); switch it off and apply to revert.")
            case .failure(let error):
                alertMessage = L("Failed:") + " " + error.localizedDescription
            }
            reload()
        }
    }
}

struct DuoAdaptationView: View {
    @StateObject private var model = DuoAdaptationModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                header
                if model.loading && model.apps.isEmpty {
                    HStack(spacing: LilaSpacing.small) {
                        ProgressView()
                        Text(LilaCopy.localized("正在读取已安装应用…", "Reading installed apps…"))
                            .font(.subheadline)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
                ForEach(model.visibleApps) { app in
                    row(for: app)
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
                    .disabled(model.pendingChanges.isEmpty || model.applying)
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
        let count = model.pendingChanges.count
        return count == 0
            ? LilaCopy.localized("应用", "Apply")
            : LilaCopy.localized("应用 \(count) 项", "Apply \(count)")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            Text(LilaCopy.localized(
                "把旧 SDK 应用在 LaunchServices 里的 SDK 标记升到 27.1，让它在 iPhone Duo 内屏自适应铺满（如抖音），不改应用本体、不重签名。已原生适配的应用不会被动。",
                "Raise the SDK tag LaunchServices holds for legacy apps to 27.1 so they lay out adaptively on the iPhone Duo inner display (for example Douyin), without modifying or re-signing the app. Natively adapted apps are never touched."))
                .font(.subheadline)
                .foregroundStyle(LilaColors.muted)
            Text(LilaCopy.localized(
                "需要 hotd0g 通道。写入前自动备份缓存，只改 SDK 标记与校验和并回读校验；应用后重启手机生效。强制不等于官方原生适配，个别应用可能有界面小毛病，可随时还原。",
                "Needs the hotd0g channel. The cache is backed up first; only the SDK tag and checksum change, verified by read-back. Restart the phone after applying. Forcing is not official native adaptation and some apps may glitch; revert any time."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
        }
    }

    @ViewBuilder
    private func row(for app: DuoAppRecord) -> some View {
        let status = model.status(of: app)
        LilaGlassCard {
            HStack(spacing: LilaSpacing.medium) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .font(.headline)
                        .foregroundStyle(LilaColors.ink)
                    Text(app.bundleID)
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                    Text(LilaCopy.localized(
                        "SDK \(app.sdk) · \(status.label)",
                        "SDK \(app.sdk) · \(status.label)"))
                        .font(.caption)
                        .foregroundStyle(status == .forced ? LilaColors.brand : LilaColors.muted)
                }
                Spacer()
                Toggle("", isOn: model.binding(for: app))
                    .labelsHidden()
                    .disabled(!model.canToggle(app) || model.applying)
            }
        }
        .accessibilityIdentifier("duo-adaptation.\(app.bundleID)")
    }
}
