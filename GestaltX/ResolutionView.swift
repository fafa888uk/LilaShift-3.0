// SPDX-License-Identifier: GPL-3.0-only
//
//  ResolutionView.swift
//  自定义分辨率（实验）：原生 / 当前双值对照、机型预设、
//  自定义宽高（比例锁）、应用（写 + 回读 + 注销）、恢复原生。
//
//  Clean-room UI over ResolutionEngine. Honesty rules for this
//  page: every displayed state comes from reading the plist
//  back; the feature is labelled experimental; on builds whose
//  access channel the VersionSentinel blocks, the page offers
//  no actions at all. iOS 27.3 writability of this channel has
//  NOT been verified on a device — the page says so instead of
//  implying support.

import Combine
import SwiftUI
import UIKit

/// Owns the post-apply confirmation flow across launches: the
/// root view calls `noteAppLaunched()` once per cold start; if
/// a watchdog flag is pending, the confirmation prompt appears
/// and a 90-second countdown starts. Confirming keeps the new
/// size; expiry restores the native size from the backup and
/// leaves a one-shot notice explaining what happened.
@MainActor
final class ResolutionWatchdogCenter: ObservableObject {
    /// Explicit publisher: build #24 step 7 reported this class
    /// as not conforming to ObservableObject (missing
    /// `objectWillChange`) despite its @Published properties, so
    /// the conformance is satisfied explicitly. @Published sends
    /// through this publisher, keeping the root view's
    /// confirmation prompt updates unchanged.
    nonisolated let objectWillChange = ObservableObjectPublisher()

    static let shared = ResolutionWatchdogCenter()

    @Published private(set) var confirmationNeeded = false
    @Published private(set) var deadline: Date?
    @Published var autoRestoreNotice: String?
    private var expiryTask: Task<Void, Never>?

    private init() {}

    func noteAppLaunched() {
        if let notice = ResolutionWatchdogStore.takeAutoRestoreNotice() {
            autoRestoreNotice = notice
        }
        var state = ResolutionWatchdogStore.load()
        guard state.pending else { return }
        if state.windowStart == nil {
            let now = Date()
            ResolutionWatchdogStore.markWindowStart(now)
            state.windowStart = now
        }
        guard case .awaitingConfirmation(let limit) = state.evaluate(now: Date()) else {
            expire()
            return
        }
        deadline = limit
        confirmationNeeded = true
        scheduleExpiry(after: limit.timeIntervalSince(Date()))
    }

    func confirmDisplayOK() {
        expiryTask?.cancel()
        expiryTask = nil
        ResolutionWatchdogStore.clear()
        confirmationNeeded = false
        deadline = nil
    }

    private func scheduleExpiry(after interval: TimeInterval) {
        expiryTask?.cancel()
        guard interval > 0 else { expire(); return }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }

    private func expire() {
        expiryTask = nil
        confirmationNeeded = false
        deadline = nil
        let outcome = ResolutionEngine.restoreNative()
        if outcome.succeeded {
            ResolutionWatchdogStore.setAutoRestoreNotice(
                LilaCopy.localized("上次应用的自定义分辨率没有在 90 秒内确认显示正常，已自动恢复原生分辨率。",
                                   "The last custom resolution was not confirmed within 90 seconds, so the native resolution was restored automatically."))
            autoRestoreNotice = ResolutionWatchdogStore.takeAutoRestoreNotice()
        } else {
            ResolutionWatchdogStore.setAutoRestoreNotice(
                LilaCopy.localized("自动恢复原生分辨率失败：\(outcome.detail) 请到「自定义分辨率」页手动恢复。",
                                   "Automatic restore failed: \(outcome.detail) Restore manually on the Custom Resolution page."))
            autoRestoreNotice = ResolutionWatchdogStore.takeAutoRestoreNotice()
        }
    }
}

/// Root-level prompt for the watchdog confirmation and the
/// auto-restore notice, so the user sees them even when the
/// resolution page is not open.
struct ResolutionWatchdogPrompt: ViewModifier {
    @ObservedObject private var center = ResolutionWatchdogCenter.shared

    func body(content: Content) -> some View {
        content
            .alert(LilaCopy.localized("新分辨率显示正常吗？", "Does the new resolution look right?"),
                   isPresented: Binding(
                       get: { center.confirmationNeeded },
                       set: { if !$0 { center.confirmDisplayOK() } })) {
                Button(LilaCopy.localized("显示正常，保留", "Looks right — keep it")) {
                    center.confirmDisplayOK()
                }
            } message: {
                Text(LilaCopy.localized(
                    "如果画面错位或难以操作，不用做任何事：\(Int(ResolutionWatchdogState.confirmWindow)) 秒后会自动恢复原生分辨率。",
                    "If the layout is broken or hard to use, do nothing: the native resolution is restored automatically in \(Int(ResolutionWatchdogState.confirmWindow)) seconds."))
            }
            .alert(LilaCopy.localized("已自动恢复原生分辨率", "Native resolution restored"),
                   isPresented: Binding(
                       get: { center.autoRestoreNotice != nil },
                       set: { if !$0 { center.autoRestoreNotice = nil } })) {
                Button(LilaCopy.localized("知道了", "OK")) { center.autoRestoreNotice = nil }
            } message: {
                Text(center.autoRestoreNotice ?? "")
            }
    }
}

struct ResolutionView: View {
    let osBuild: String?

    @State private var currentOverride: ResolutionSize?
    @State private var channelReachable = false
    @State private var hasChecked = false
    @State private var searchText = ""
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var lockAspect = true
    @State private var isWorking = false
    @State private var outcome: ResolutionOutcome?
    @State private var pendingApply: ResolutionSize?
    @State private var pendingRestore = false
    @State private var offerRespring = false
    @ObservedObject private var module = FacetModuleModel.shared

    private var sentinel: VersionSentinelState {
        VersionSentinel.state(forBuild: osBuild)
    }

    private var gated: Bool { VersionSentinel.gatesFunction(sentinel) }

    /// The panel's physical pixel size — the one honest source
    /// for "native" on this device.
    private var nativeSize: ResolutionSize {
        let bounds = UIScreen.main.nativeBounds
        return ResolutionSize(width: Int(bounds.width), height: Int(bounds.height))
    }

    private var enteredSize: ResolutionSize? {
        guard let width = Int(widthText), let height = Int(heightText),
              width > 0, height > 0 else { return nil }
        return ResolutionSize(width: width, height: height)
    }

    private var verdict: ResolutionGuard.Verdict? {
        enteredSize.map { ResolutionGuard.verdict(for: $0, native: nativeSize) }
    }

    private var aspectWarn: Bool {
        enteredSize.map { ResolutionGuard.needsAspectWarning(for: $0, native: nativeSize) } ?? false
    }

    /// Presets with the native aspect first, then the rest;
    /// the search matches size text or device names.
    private var visiblePresets: [ResolutionPreset] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = ResolutionPreset.catalog.filter { preset in
            query.isEmpty
                || preset.size.label.lowercased().contains(query)
                || preset.devices.lowercased().contains(query)
        }
        return filtered.sorted { a, b in
            let da = ResolutionGuard.aspectDeviation(for: a.size, native: nativeSize)
            let db = ResolutionGuard.aspectDeviation(for: b.size, native: nativeSize)
            if abs(da - db) > 0.001 { return da < db }
            return a.size.width < b.size.width
        }
    }

    var body: some View {
        List {
            if gated {
                Section {
                    Label(L("Custom resolution is unavailable on this iOS version."),
                          systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(VersionSentinel.supportedRangeDescription(for: sentinel))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let guidance = VersionSentinel.guidance(for: sentinel) {
                        Text(guidance).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(L("This feature writes through the hotd0g token channel. On blocked builds the channel cannot be established, so no size can be written or restored here."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } header: {
                    Text(L("Unavailable on this device"))
                }
            } else {
                statusSection
                presetsSection
                customSection
                actionsSection
                notesSection
            }
        }
        .navigationTitle(L("Custom Resolution"))
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .confirmationDialog(L("Apply this resolution?"),
                            isPresented: Binding(
                                get: { pendingApply != nil },
                                set: { if !$0 { pendingApply = nil } }),
                            titleVisibility: .visible) {
            Button(L("Write and verify")) {
                if let size = pendingApply { apply(size) }
                pendingApply = nil
            }
            Button(L("Cancel"), role: .cancel) { pendingApply = nil }
        } message: {
            if let size = pendingApply {
                Text(applyMessage(for: size))
            }
        }
        .confirmationDialog(L("Restore the native resolution?"),
                            isPresented: $pendingRestore, titleVisibility: .visible) {
            Button(L("Restore from backup")) { restore() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("The pre-write backup is put back and verified by read-back. A respring or reboot applies it."))
        }
        .alert(L("Resolution"), isPresented: Binding(
            get: { outcome != nil },
            set: { if !$0 { outcome = nil } })) {
            Button(L("OK")) { outcome = nil }
            if offerRespring {
                Button(L("Respring now")) {
                    outcome = nil
                    module.respring()
                }
            }
        } message: {
            Text(outcome?.detail ?? "")
        }
    }

    // MARK: - Sections

    private var statusSection: some View {
        Section {
            HStack {
                Text(L("Native"))
                Spacer()
                Text(nativeSize.label).foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                Text(L("Current"))
                Spacer()
                if let currentOverride {
                    Text(currentOverride.label).foregroundStyle(.secondary).monospacedDigit()
                } else if hasChecked {
                    Text(channelReachable ? L("Native (no override)") : L("Unreadable"))
                        .foregroundStyle(.secondary)
                } else {
                    Text(L("Reading…")).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text(L("Status"))
                Spacer()
                Text(currentOverride == nil
                     ? LilaCopy.localized("本机原生", "Native")
                     : LilaCopy.localized("已覆盖（实验）", "Overridden (experimental)"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(currentOverride == nil ? .green : .orange)
            }
            if !channelReachable && hasChecked {
                Text(L("The preferences file could not be read through the access channel. Check the token state on the Signing Health page, then reopen this page."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } header: {
            Text(L("This device"))
        } footer: {
            Text(L("Experimental feature. Values shown here are always read back from the system preferences file, never remembered from the last write. iOS 27.3 writability of this channel is not verified yet."))
        }
    }

    private var presetsSection: some View {
        Section {
            ForEach(visiblePresets) { preset in
                Button {
                    widthText = "\(preset.size.width)"
                    heightText = "\(preset.size.height)"
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.size.label)
                                .foregroundStyle(.primary).monospacedDigit()
                            Text(preset.devices)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if preset.isIPad {
                            Text(LilaCopy.localized("iPad · 未验证", "iPad · unverified"))
                                .font(.caption).foregroundStyle(.orange)
                        } else if ResolutionGuard.needsAspectWarning(for: preset.size, native: nativeSize) {
                            Text(LilaCopy.localized("比例不同", "Different aspect"))
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if currentOverride == preset.size {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text(L("Presets"))
                Spacer()
                TextField(L("Model or dimensions"), text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)
                    .autocorrectionDisabled()
            }
        } footer: {
            Text(L("Same-aspect presets are listed first. Tapping a preset only fills the fields below — nothing is written until you apply."))
        }
    }

    private var customSection: some View {
        Section {
            HStack {
                Text(L("Width"))
                Spacer()
                TextField("1170", text: $widthText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                    .onChange(of: widthText) { _, newValue in
                        guard lockAspect, let width = Int(newValue), width > 0 else { return }
                        heightText = "\(ResolutionGuard.lockedHeight(forWidth: width, native: nativeSize))"
                    }
            }
            HStack {
                Text(L("Height"))
                Spacer()
                TextField("2532", text: $heightText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
                    .onChange(of: heightText) { _, newValue in
                        guard lockAspect, let height = Int(newValue), height > 0 else { return }
                        widthText = "\(ResolutionGuard.lockedWidth(forHeight: height, native: nativeSize))"
                    }
            }
            Toggle(L("Lock aspect ratio"), isOn: $lockAspect)
            if let verdict, verdict != .acceptable {
                Label(verdict.explanation, systemImage: "exclamationmark.octagon")
                    .font(.subheadline).foregroundStyle(.red)
            } else if aspectWarn {
                Label(L("This size changes the aspect ratio by more than 2%. The status bar and Dynamic Island may sit offset — this is structural on notch and Dynamic Island models."),
                      systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.orange)
            }
        } header: {
            Text(L("Custom size"))
        } footer: {
            Text(L("Each dimension must stay within 50%–150% of this device's native size; out-of-band values are blocked, not written."))
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                if let size = enteredSize { pendingApply = size }
            } label: {
                HStack {
                    Spacer()
                    if isWorking { ProgressView() }
                    Text(L("Apply"))
                    Spacer()
                }
            }
            .disabled(enteredSize == nil || verdict != .acceptable || isWorking)
            if currentOverride != nil {
                Button(L("Restore native resolution"), role: .destructive) {
                    pendingRestore = true
                }
                .disabled(isWorking)
            }
            Button(L("Respring to take effect")) { module.respring() }
                .disabled(isWorking)
        }
    }

    private var notesSection: some View {
        Section {
            Text(L("Applying writes the canvas size and verifies it by read-back, then asks for a respring (sometimes a full reboot is needed). Before writing, the original preferences file is backed up inside LilaShift; restore always puts that backup back."))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(L("After a respring, reopen LilaShift and confirm the display looks right within 90 seconds. Without a confirmation the override is cleared automatically and the native size comes back."))
                .font(.subheadline).foregroundStyle(.secondary)
            Text(L("Known limitation: on notch and Dynamic Island models the status bar, sensor housing and Live Activity pill are positioned by hardware data, so a different canvas can leave them offset. Some apps also lay out poorly at non-native sizes."))
                .font(.subheadline).foregroundStyle(.secondary)
        } header: {
            Text(L("Before you start"))
        }
    }

    // MARK: - Actions

    private func applyMessage(for size: ResolutionSize) -> String {
        var message = LilaCopy.localized(
            "将写入 \(size.label)（原生 \(nativeSize.label)），写后回读校验。注销后重新打开紫序，请在 90 秒内确认显示正常，否则自动恢复原生。",
            "This writes \(size.label) (native \(nativeSize.label)) and verifies by read-back. After the respring, reopen LilaShift and confirm within 90 seconds or the native size is restored automatically.")
        if ResolutionGuard.needsAspectWarning(for: size, native: nativeSize) {
            message += LilaCopy.localized(" 注意：这个尺寸的宽高比与原生不同，状态栏与灵动岛可能错位。",
                                           " Note: this aspect ratio differs from native; the status bar and Dynamic Island may sit offset.")
        }
        return message
    }

    private func reload() {
        let size = ResolutionEngine.currentOverride()
        let reachable = ResolutionEngine.channelReachable()
        currentOverride = size
        channelReachable = reachable
        hasChecked = true
        if let size, widthText.isEmpty {
            widthText = "\(size.width)"
            heightText = "\(size.height)"
        }
    }

    private func apply(_ size: ResolutionSize) {
        isWorking = true
        let native = nativeSize
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ResolutionEngine.apply(size: size, native: native)
            }.value
            isWorking = false
            outcome = result
            offerRespring = result.succeeded
            reload()
        }
    }

    private func restore() {
        isWorking = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ResolutionEngine.restoreNative()
            }.value
            isWorking = false
            outcome = result
            offerRespring = result.succeeded
            reload()
        }
    }
}
