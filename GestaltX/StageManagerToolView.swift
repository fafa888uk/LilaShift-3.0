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
/// (review + backup + readback). The copy is the preset catalog's
/// own stageManager entry, shown in full.
struct StageManagerToolView: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var isApplying = false

    private var capability: Capability? {
        Capability.all.first { $0.id == "stageManager" }
    }

    private var entry: PresetEntry? {
        PresetCatalog.all.first { $0.featureID == "stageManager" }
    }

    private var choice: PresetChoice {
        model.choices["stageManager"] ?? .keep
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.hasDocument {
                    readDeviceCard
                }
                if let entry {
                    Text(entry.chineseDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    riskNotes(entry)
                }
                if let capability {
                    statusRow(capability)
                    Picker(L("Choice"), selection: Binding(
                        get: { choice },
                        set: { model.stageIPadOSMode($0) }
                    )) {
                        ForEach(capability.availableChoices, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!model.hasDocument || model.isBusy)
                }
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
                if let capability, model.canRestore(capability) {
                    Button(L("Revert")) {
                        Task { await model.restoreCapability(capability) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .disabled(model.isBusy)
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

    private func riskNotes(_ entry: PresetEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(LilaCopy.localized("风险提示", "Risk Notes"), systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(entry.scopeNote)
                .font(.footnote)
            Text(entry.riskReason)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(entry.restoreMethod)
                .font(.footnote)
                .foregroundStyle(.secondary)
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
            } else {
                Text(L(capability.isEnabled(in: model.preview) ? "Configured" : "Not Configured"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func apply() {
        isApplying = true
        Task {
            await model.apply()
            isApplying = false
        }
    }
}
