// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Dedicated page for the Stage Manager / iPadOS-mode capability
/// （多任务小窗）, pinned to Home's 常用 section because the preset
/// pages bury it: the main preset list localizes its row title from
/// the capability name while the Preset Lab lists the English title,
/// so users could not find it under one consistent name.
///
/// This page adds no write path of its own. Staging routes through
/// `GestaltManager.stageIPadOSMode` — the same interception the
/// main preset row and the Preset Lab use, because the CacheData
/// device-class marker patch can fail its guards and that failure
/// must land before the choice is recorded — and applying is
/// exactly `GestaltManager.apply()`, the existing SafePatch flow
/// (review + backup + readback). Restore is the existing
/// `GestaltManager.restoreCapability` entry. Only the presentation
/// differs from the preset rows: one short line of explanation, the
/// status, two big buttons （开启 / 还原） and the three risk lines
/// that actually matter — no catalog long copy on this page.
struct StageManagerToolView: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var isApplying = false

    private var capability: Capability? {
        Capability.all.first { $0.id == "stageManager" }
    }

    private var choice: PresetChoice {
        model.choices["stageManager"] ?? .keep
    }

    /// Already on: staged as Enable, or live-enabled with nothing staged.
    private var isOn: Bool {
        if choice == .enable { return true }
        guard choice == .keep, let capability else { return false }
        return capability.isEnabled(in: model.preview)
    }

    private var canRestore: Bool {
        guard let capability else { return false }
        return model.canRestore(capability)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.hasDocument {
                    readDeviceCard
                }
                Text(LilaCopy.localized("让应用以浮动小窗多任务运行，像 iPad 一样并排开窗口。",
                                        "Run apps in floating windows, side by side, like iPad multitasking."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let capability {
                    statusRow(capability)
                }
                actionButtons
                riskNotes
                if model.changeCount > 0 {
                    HStack {
                        Text("\(L("Staged changes")): \(model.changeCount)")
                            .font(.subheadline)
                        Spacer()
                        Button(L("Apply")) { apply() }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(model.isBusy || isApplying)
                    }
                }
                if model.needsRestart {
                    Text(L("Requires a device restart to take effect."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let message = model.message, !message.isEmpty {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(GlassBackground())
        .navigationTitle(LilaCopy.localized("多任务小窗", "Multi-Window"))
    }

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                enableAndApply()
            } label: {
                Text(LilaCopy.localized("开启多任务小窗", "Turn On Multi-Window"))
            }
            .buttonStyle(GlassPrimaryButtonStyle())
            .disabled(!model.hasDocument || model.isBusy || isApplying || isOn)
            Button {
                guard let capability else { return }
                Task { await model.restoreCapability(capability) }
            } label: {
                Text(LilaCopy.localized("还原", "Restore"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassSecondaryButtonStyle())
            .disabled(!model.hasDocument || model.isBusy || isApplying || !canRestore)
        }
    }

    private var riskNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(LilaCopy.localized("风险提示", "Risk Notes"), systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(LilaCopy.localized("实验性功能，可能造成系统不稳定或启动循环。",
                                    "Experimental: may cause instability or a boot loop."))
            Text(LilaCopy.localized("勿与字母数字密码同用；开启后勿关系统台前调度中的「显示程序坞」。",
                                    "Do not combine with an alphanumeric passcode; after enabling, do not turn off Show Dock in the system's Stage Manager settings."))
            Text(LilaCopy.localized("系统升级前必须先还原。",
                                    "Restore before any system update."))
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var readDeviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("No Document Open"))
                .font(.headline)
            Text(LilaCopy.localized("先读取本机 MobileGestalt 才能暂存这项改动；未读取时下面的选项不可用。",
                                    "Read this device's MobileGestalt first; the choices stay disabled until a document is open."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(L(model.isBusy ? "Reading…" : "Read Device")) {
                Task { await model.connect() }
            }
            .buttonStyle(.bordered)
            .disabled(model.isBusy)
        }
    }

    private func statusRow(_ capability: Capability) -> some View {
        HStack(spacing: 8) {
            Text(L("Status"))
                .font(.subheadline.weight(.medium))
            Spacer()
            if !model.hasDocument {
                Text(L("Not read yet"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if choice != .keep {
                Text(L("Pending"))
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if capability.stageManagerPartiallyConfigured(in: model.preview) {
                Text(LilaCopy.localized("部分配置：七键与设备类别标记不一致，台前调度不会完整生效；重新开启或恢复可对齐。",
                                        "Partially configured: the seven keys and the device-class marker disagree, so Stage Manager will not fully take effect. Enable again or restore to align them."))
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else {
                Text(L(capability.isEnabled(in: model.preview) ? "Configured" : "Not Configured"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One tap: stage Enable through the existing interception, then
    /// run the existing apply flow. If staging was refused (the
    /// marker patch failed its guards), the choice is never recorded
    /// as Enable, so nothing is applied from here — the failure
    /// message from staging stays on screen instead.
    private func enableAndApply() {
        model.stageIPadOSMode(.enable)
        guard choice == .enable else { return }
        apply()
    }

    private func apply() {
        isApplying = true
        Task {
            await model.apply()
            isApplying = false
        }
    }
}
