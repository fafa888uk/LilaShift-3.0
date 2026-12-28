// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Combine

@MainActor
final class LiveCenter: ObservableObject {
    static let shared = LiveCenter()
    static let automaticKey = "LilaShift.live.autoStage.v1"
    static let appearanceKey = "LilaShift.live.appearance.v1"

    @Published private(set) var snapshot: LiveSnapshot?
    @Published private(set) var progress: (Int, Int)?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private let repository = LiveRepository()
    private var task: Task<Void, Never>?
    private var nextCheck = Date.distantPast
    private var failures = 0
    private var loaded: OTAChannel?
    private var generation = UUID()
    var automatic: Bool { UserDefaults.standard.bool(forKey: Self.automaticKey) }

    func changeChannel() {
        let previous = task
        previous?.cancel()
        generation = UUID()
        snapshot = nil
        message = nil
        progress = nil
        loaded = nil
        nextCheck = .distantPast
        failures = 0
        Task {
            await previous?.value
            await load()
        }
    }

    func load() async {
        if loaded != OTAUpdateCenter.shared.channel { await run(.load) }
    }

    func scheduled() async {
        guard automatic, !busy, Date() >= nextCheck, !Task.isCancelled else { return }
        await withTaskCancellationHandler {
            await run(.check)
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func cancel() { task?.cancel() }

    func run(_ operation: LiveRepository.Operation) async {
        if let task { await task.value; return }
        guard !Task.isCancelled else { return }
        let center = OTAUpdateCenter.shared
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let device: String
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: device = "phone"
        case .pad: device = "pad"
        default: device = "unknown"
        }
        let target = LiveTarget(channel: center.channel, version: center.currentVersion,
            system: .init(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion),
            device: device, variant: center.installedVariant?.rawValue ?? "unknown",
            installID: center.store.installID, wifiOnly: center.store.wifiOnlyDownloads)
        busy = true
        message = nil
        let token = UUID()
        generation = token
        let work = Task { @MainActor in
            defer { self.busy = false; self.progress = nil; self.task = nil }
            let revoked = await center.liveRevocations()
            do {
                let result = try await self.repository.run(operation, target: target, revoked: revoked) { count,total in
                    await LiveCenter.shared.report(count, total, token: token)
                }
                guard self.generation == token, target.channel == center.channel else { return }
                self.snapshot = result
                self.loaded = target.channel
                if operation == .check {
                    self.failures = 0
                    self.nextCheck = Date(timeIntervalSinceNow: 6*3600)
                }
                if operation != .load {
                    if operation == .apply && result.active?.sequence == result.latest?.sequence {
                        LilaHaptics.success()
                    }
                    self.message = self.summary(result)
                }
                if result.recoveredFromCorruption {
                    self.message = LilaCopy.localized(
                        "本地资源状态损坏，已丢弃损坏数据并恢复内置资源",
                        "Local resource state was corrupt; the damaged data was discarded and built-in resources restored.")
                }
            } catch {
                guard self.generation == token, center.channel == target.channel else { return }
                if operation == .check {
                    self.failures = min(self.failures+1, 6)
                    self.nextCheck = Date(timeIntervalSinceNow: Double(300 << self.failures))
                }
                // A newer head can invalidate a staged version even if its transfer fails.
                if !Task.isCancelled {
                    self.snapshot = try? await self.repository.run(.load, target: target, revoked: revoked) { _,_ in }
                    if self.generation != token { self.snapshot = nil; return }
                }
                self.message = Self.reason(error)
            }
        }
        task = work
        await work.value
    }

    private func report(_ done: Int, _ total: Int, token: UUID) {
        if generation == token { progress = (done, total) }
    }

    func summary(_ result: LiveSnapshot) -> String {
        if result.latest?.action == .withdraw { return LilaCopy.localized("已撤回，使用内置资源", "Withdrawn. Using built-in resources.") }
        if result.latest?.action == .pause { return LilaCopy.localized("已暂停分发；已应用的资源在设备上继续生效，暂停只停后续分发", "Distribution paused. Resources already applied remain in effect on this device; only further distribution stops.") }
        if result.staged { return LilaCopy.localized("已下载并校验，待确认应用", "Verified download, awaiting confirmation") }
        if result.active != nil { return LilaCopy.localized("资源已载入，未更改系统设置", "Resources loaded. System settings unchanged.") }
        return LilaCopy.localized("使用内置资源", "Using built-in resources")
    }

    private static func reason(_ error: Error) -> String {
        switch error {
        case is CancellationError: return LilaCopy.localized("已取消，可重新检查", "Cancelled. Check again to retry.")
        case LiveFailure.unavailable: return LilaCopy.localized("此通道暂无资源清单", "No resource manifest on this channel")
        case LiveFailure.excluded: return LilaCopy.localized("尚未轮到本机", "Outside the current rollout")
        case LiveFailure.incompatible: return LilaCopy.localized("版本或设备不匹配", "Incompatible version or device")
        case LiveFailure.stale: return LilaCopy.localized("清单已变更或过旧，请重新检查", "Manifest changed or stale. Check again.")
        case LiveFailure.transport: return LilaCopy.localized("网络不可用，保留本地资源", "Offline. Local resources retained.")
        case LiveFailure.signature: return LilaCopy.localized("资源签名验证失败，已拒绝载入", "Resource signature verification failed; the content was refused.")
        case LiveFailure.invalid: return LilaCopy.localized("资源清单格式非法，已拒绝载入", "The resource manifest is malformed; the content was refused.")
        case LiveFailure.corruptState: return LilaCopy.localized("本地资源状态损坏，已恢复内置资源，请重新检查", "Local resource state was corrupt; built-in resources were restored. Check again.")
        default: return LilaCopy.localized("资源存储失败，请检查设备可用空间后重试", "Resource storage failed. Check available storage and try again.")
        }
    }
}

struct LiveLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @AppStorage(LiveCenter.automaticKey) private var automatic = false
    @AppStorage(LiveCenter.appearanceKey) private var appearance = false
    @State private var style = LiveStyle()

    func body(content: Content) -> some View {
        content
            .environment(\.liveStyle, appearance ? style : LiveStyle())
            .onReceive(LiveCenter.shared.$snapshot.map { $0?.document?.ui ?? LiveStyle() }.removeDuplicates()) {
                style = $0
            }
            .task { await LiveCenter.shared.load() }
            .task(id: phase == .active && automatic) {
                guard phase == .active, automatic else { return }
                do {
                    try await Task.sleep(for: .seconds(12))
                    while !Task.isCancelled {
                        await LiveCenter.shared.scheduled()
                        try await Task.sleep(for: .seconds(3600))
                    }
                } catch { return }
            }
    }
}

private struct LiveStyleKey: EnvironmentKey { static let defaultValue = LiveStyle() }
extension EnvironmentValues {
    var liveStyle: LiveStyle {
        get { self[LiveStyleKey.self] }
        set { self[LiveStyleKey.self] = newValue }
    }
}

struct LiveSections: View {
    @ObservedObject private var live = LiveCenter.shared
    @ObservedObject private var center = OTAUpdateCenter.shared
    @AppStorage(LiveCenter.automaticKey) private var automatic = false
    @AppStorage(LiveCenter.appearanceKey) private var appearance = false
    @State private var pending: LiveRepository.Operation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func perform(_ operation: LiveRepository.Operation) {
        Task { await live.run(operation) }
    }

    var body: some View {
        Section {
            LabeledContent("LilaShift", value: "\(center.currentVersionString) (\(center.currentBuild)) · \(center.channel.displayName)")
            LabeledContent(LilaCopy.localized("当前资源", "Current resources"),
                           value: live.snapshot?.active?.revision ?? LilaCopy.localized("内置", "Built-in"))
            if let latest = live.snapshot?.latest {
                LabeledContent(LilaCopy.localized("最新资源", "Latest resources"), value: latest.revision)
                Text(verbatim: latest.notes).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: latest.publishedAt + " · " +
                     ByteCountFormatter.string(fromByteCount: Int64(latest.bytes), countStyle: .file))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if live.busy {
                if let (value, total) = live.progress {
                    ProgressView(value: Double(value), total: Double(total))
                        .animation(reduceMotion ? nil : LilaMotion.quick, value: value)
                        .accessibilityLabel(LilaCopy.localized("资源下载", "Resource download"))
                } else {
                    ProgressView(LilaCopy.localized("检查与校验中", "Checking and verifying"))
                }
                Button(LilaCopy.localized("取消", "Cancel")) { live.cancel() }
            } else {
                if let status = live.message ?? live.snapshot.map({ live.summary($0) }) {
                    Text(status).font(.callout).accessibilityAddTraits(.updatesFrequently)
                }
                if !center.remoteFeatureEnabled(OTAFeatureFlagKey.resourceCenter) {
                    Text(LilaCopy.localized("资源中心已被远程停用，暂时无法检查或应用小更新。", "The resource center has been remotely disabled; checking and applying resource updates is unavailable."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button(LilaCopy.localized("检查并下载小更新", "Check and download resources")) { perform(.check) }
                    .disabled(!center.remoteFeatureEnabled(OTAFeatureFlagKey.resourceCenter))
                if live.snapshot?.staged == true {
                    Button(LilaCopy.localized("应用已验证资源", "Apply verified resources")) { pending = .apply }
                        .disabled(!center.remoteFeatureEnabled(OTAFeatureFlagKey.resourceCenter))
                }
            }
            Toggle(LilaCopy.localized("自动检查并下载", "Automatically check and download"), isOn: $automatic)
                .onChange(of: automatic) { _, value in
                    if value { OTAUpdateCenter.scheduleBackgroundRefresh() }
                }
            Toggle(LilaCopy.localized("允许已验证的外观参数", "Use verified appearance defaults"), isOn: $appearance)
            if live.snapshot?.active != nil, let document = live.snapshot?.document,
               document.ui != LiveStyle(), !appearance {
                Text(LilaCopy.localized("已应用的资源包含外观参数，需开启上方「允许已验证的外观参数」才生效。", "The applied resources include appearance parameters; turn on “Use verified appearance defaults” above for them to take effect."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            NavigationLink { LiveLibraryView() } label: {
                Label(LilaCopy.localized("美化资源库", "Resource library"), systemImage: "square.stack.3d.up")
            }
            if live.snapshot?.canRollback == true {
                Button(LilaCopy.localized("回滚上一版资源", "Roll back resources")) { pending = .rollback }
                    .disabled(live.busy)
            }
            Button(LilaCopy.localized("恢复内置资源", "Restore built-in resources"), role: .destructive) { pending = .reset }
                .disabled(live.busy)
        } header: {
            Text(verbatim: "Live Update")
        } footer: {
            Text(live.snapshot?.document?.message(.updateIntro) ?? LilaCopy.localized("数据更新无需重新安装。原生功能仍需安装新 IPA。", "Data updates require no reinstall. Native changes need a new IPA."))
        }
        .confirmationDialog(LilaCopy.localized("请先完成编辑或写入操作，再切换资源。", "Finish editing or writing before changing resources."),
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible, presenting: pending) { operation in
            Button(LilaCopy.localized("确认切换", "Confirm change")) { perform(operation) }
        }
        if let rows = live.snapshot?.history, !rows.isEmpty {
            Section(LilaCopy.localized("资源更新历史", "Resource history")) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, event in
                    VStack(alignment: .leading) {
                        Text(verbatim: String(format: "R.%04d · ", event.sequence) + title(event.action))
                        Text(event.date, format: .dateTime).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func title(_ action: String) -> String {
        switch action {
        case "apply": return LilaCopy.localized("切换资源", "Switched resources")
        case "reset": return LilaCopy.localized("恢复内置", "Restored defaults")
        case "withdraw": return LilaCopy.localized("撤回", "Withdrawn")
        case "recovery": return LilaCopy.localized("校验失败，自动恢复", "Automatic recovery")
        default: return LilaCopy.localized("回滚", "Rollback")
        }
    }
}
