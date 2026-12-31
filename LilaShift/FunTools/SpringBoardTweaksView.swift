// SPDX-License-Identifier: GPL-3.0-only
// SpringBoard tweaks page (5.8.0). Thin UI over the existing
// SpringBoardModel + SBCatalog (Facet/Core/SpringBoard.swift):
// grouped toggles, apply / restore-original, backup time and
// dirty state all come from the model, and the post-apply
// instruction is the model's own alertMessage (direct disk
// writes require an immediate reboot without respringing;
// only when the model sets suggestRespring is a SpringBoard
// refresh offered). internalOnly tweaks (bound with
// BSDefaultDomainOptionInternalOnly, ignored on customer
// builds) are never shown. Hiding icon labels is guidance
// only — the native large-icon path — no key is written for
// it, and there is no icon-column tweak here.
import Combine
import SwiftUI

private func sbText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

struct FunSpringBoardView: View {
    @StateObject private var model = SpringBoardModel()
    @State private var confirmsRestore = false
    @State private var confirmsApply = false

    /// Tweaks this page shows: catalog-available, minus internal-only.
    private var shownTweaks: [SBTweak] { SpringBoardReadPlan.displayed }
    private var shownDomains: Set<PlistDomain> { SpringBoardReadPlan.domains }
    private var dirty: Bool { model.dirty }
    private var count: Int { shownTweaks.filter { model.hasChange($0.key) }.count }

    @ViewBuilder private var overview: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Label(sbText("桌面与系统偏好", "Home Screen & preferences"), systemImage: "square.grid.2x2")
                    .font(.headline).foregroundStyle(Color.gestaltAccent)
                if model.busy || model.reading {
                    HStack {
                        ProgressView()
                        Text(model.busy ? model.busyTitle : sbText("读取偏好", "Reading preferences"))
                        Spacer()
                        if model.reading { Text(model.progress).monospacedDigit() }
                    }
                } else if let error = model.readError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else if model.loaded {
                    LabeledContent(sbText("已读取", "Loaded"), value: sbText("\(model.state.count) 项", "\(model.state.count) settings"))
                    if let ms = model.readMilliseconds {
                        LabeledContent(sbText("本次用时", "Read time"), value: "\(ms) ms").monospacedDigit()
                    }
                    if dirty {
                        Label(sbText("已选 \(count) 项改动，尚未写入", "\(count) pending edits"), systemImage: "circle.dashed")
                            .foregroundStyle(Color.gestaltAccent)
                    }
                }
                if !model.busy && !model.reading && !dirty {
                    Button { Task { await model.load(force: true) } } label: {
                        Label(sbText("重新读取", "Read again"), systemImage: "arrow.clockwise")
                    }.buttonStyle(.bordered)
                }
            }.padding(.vertical, 4)
        }
        Section(sbText("使用方法", "How to use")) {
            Label(sbText("读取完成后，在下方选择开关。退出前未应用的改动不会保存。",
                         "Wait for a full read and choose settings. Leaving discards unapplied edits."), systemImage: "1.circle")
            Label(sbText("点「应用改动」，核对清单后确认。写入前会备份原值。",
                         "Tap Apply and confirm the list. Original values are backed up before writing."), systemImage: "2.circle")
            Label(sbText("按提示整机重启或刷新桌面。直写磁盘时应立即重启，单独刷新桌面可能覆盖改动。重启后重新读取并检查实际效果。",
                         "Follow the alert. Direct writes require an immediate restart, not just a Home Screen refresh. Read again and verify the effect."), systemImage: "3.circle")
            if !SBCatalog.springboardDomainWritable {
                Text(sbText("已隐藏当前系统下缺少写入支持的桌面开关。", "Unsupported Home Screen switches are hidden."))
                    .foregroundStyle(.secondary)
            }
        }.font(.subheadline)
        if model.loaded {
            Section(sbText("原值备份", "Original values")) {
                if let backup = model.backup {
                    LabeledContent(sbText("读取通道", "Read channel"), value: backup.channel)
                    let note = backup.latest?.formatted(date: .abbreviated, time: .shortened)
                    Text(backup.exists ? (note ?? sbText("已备份", "Backed up")) :
                         sbText("暂无备份。首次应用前自动创建。", "No backup yet. Created before the first write."))
                } else if model.metadataIssue {
                    Button(sbText("备份状态未确认 · 重新检查", "Backup not confirmed · Check again")) {
                        Task { await model.refreshBackup() }
                    }
                } else {
                    Text(sbText("正在核对备份…", "Checking backups…")).foregroundStyle(.secondary)
                }
            }.font(.subheadline)
        }
    }

    var body: some View {
        List {
            overview
            ForEach(model.loaded ? SpringBoardReadPlan.groups : [], id: \.self) { group in
                Section(L(group)) {
                    ForEach(SpringBoardReadPlan.groupItems[group] ?? []) { tweak in
                        Toggle(isOn: Binding(
                            get: { model.state[tweak.key] ?? false },
                            set: { value in
                                model.state[tweak.key] = value
                                LilaHaptics.selection()
                            })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L(tweak.titleKey))
                                if model.hasChange(tweak.key) {
                                    Label(sbText("待应用","Pending"), systemImage: "circle.dashed")
                                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                }
                                Text(L(tweak.detailKey))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(model.busy || !model.loaded)
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmsRestore = true
                } label: {
                    Label(sbText("还原原偏好", "Restore original preferences"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || !model.loaded || model.backup?.exists != true)
                Text(sbText("还原恢复到首次写入前的原值（只动本页涉及的偏好域）。还原后同样按弹窗提示整机重启或刷新 SpringBoard。",
                            "Restore returns to the values from before the first write (only the domains shown on this page). Afterwards, reboot or refresh SpringBoard as the alert says."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(sbText("隐藏图标标签（原生路径）", "Hide icon labels (native path)")) {
                Text(sbText("隐藏桌面图标下的名称不用写任何键，系统自带：长按桌面空白处 → 编辑 → 自定义 → 选择大图标，标签即隐藏；切回小图标恢复。本页不提供标签隐藏开关。",
                            "Hiding the names under Home Screen icons needs no key writes — it is built in: long-press an empty area of the Home Screen → Edit → Customize → choose large icons, and labels disappear; switch back to small icons to restore them. This page offers no label-hiding switch."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !model.log.isEmpty {
                Section(sbText("日志", "Log")) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(sbText("SpringBoard 调整", "SpringBoard Tweaks"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if dirty {
                Button { confirmsApply = true } label: {
                    Label(sbText("应用改动 · \(count) 项", "Apply \(count) changes"), systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).tint(Color.gestaltAccent)
                .disabled(model.busy || !model.loaded)
                .padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
            }
        }
        .task { await model.load() }
        .task(id: model.metadataRequest) { await model.refreshBackup() }
        .confirmationDialog(sbText("备份原值并应用这些改动？","Back up originals and apply these changes?"),
                            isPresented: $confirmsApply, titleVisibility: .visible) {
            Button(sbText("确认写入","Confirm write")) {
                guard !model.busy, model.loaded, dirty else { return }
                let domains = shownDomains
                Task { await model.apply(domains: domains) }
            }
        } message: {
            Text(shownTweaks.filter { model.hasChange($0.key) }.map { L($0.titleKey) }.joined(separator: " · "))
        }
        .confirmationDialog(sbText("还原原偏好？", "Restore original preferences?"),
                            isPresented: $confirmsRestore, titleVisibility: .visible) {
            Button(sbText("确认还原", "Restore"), role: .destructive) {
                let domains = shownDomains
                Task { await model.restoreOriginal(domains: domains) }
            }
            Button(sbText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(sbText("将本页涉及偏好域的开关恢复到首次写入前的原值。未应用的改动会一并丢弃。",
                        "Switches in the domains shown here return to their pre-first-write values. Unapplied changes are discarded too."))
        }
        .alert(sbText("紫序", "LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil; model.suggestRespring = false } }
        )) {
            if model.suggestRespring {
                Button(L("Refresh SpringBoard")) {
                    model.alertMessage = nil
                    model.suggestRespring = false
                    FacetModuleModel.shared.respring()
                }
                Button(L("Later"), role: .cancel) {
                    model.alertMessage = nil
                    model.suggestRespring = false
                }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}
