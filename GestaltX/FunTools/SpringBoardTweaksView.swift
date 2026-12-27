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
    private var shownTweaks: [SBTweak] {
        SBCatalog.availableTweaks.filter { !$0.internalOnly }
    }

    private var shownGroups: [String] {
        let active = Set(shownTweaks.map(\.group))
        return SBCatalog.groups.filter { active.contains($0) }
    }

    private var shownDomains: Set<PlistDomain> {
        Set(shownTweaks.map(\.domain))
    }

    private var dirty: Bool { model.isDirty(for: shownDomains) }

    var body: some View {
        List {
            Section {
                Text(sbText("按组开关系统偏好（需要 令牌通道）。改动先攒在本页，点「应用改动」才写入；写入前自动备份每个键的原值，可一键还原。应用后请按弹窗提示操作：直写磁盘时须立即整机重启、不要只刷新 SpringBoard（cfprefsd 会忽略并可能覆盖直写内容）。个别开关在部分机型/系统版本上可能不生效，以真机为准。",
                            "Grouped system-preference switches (needs the token channel). Changes stage on this page until you tap Apply; original values are backed up before writing and can be restored. After applying, follow the alert: direct disk writes need an immediate reboot, not just a respring (cfprefsd ignores and may overwrite disk edits). Some switches may not take effect on every model/OS version; judge on device."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !SBCatalog.springboardDomainWritable {
                Section(sbText("本机系统版本说明", "About this OS version")) {
                    Text(sbText("iOS 27 起 com.apple.springboard 偏好文件无法从沙盒内写入，SpringBoard 也不再从全局偏好读取这些键，因此属于 springboard 域的开关（如隐藏充电横幅、充电时保持亮屏、隐藏低电量提醒、隐藏返回上一应用提示、锁屏监督文本、崩溃后不锁定）已在本页隐藏，不会假装可写。下方只列出仍可写入的其他偏好域开关。",
                                "From iOS 27 the com.apple.springboard preference file is not writable from a sandboxed app, and SpringBoard no longer picks those keys up from global preferences. Springboard-domain switches (hide charging banner, stay awake while charging, hide low-power alerts, hide the back-to-app breadcrumb, Lock Screen supervision text, don't lock after a crash) are therefore hidden here instead of pretending to work. Only switches in still-writable domains are listed below."))
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            }

            Section(sbText("状态", "Status")) {
                LabeledContent(sbText("通道", "Channel"), value: model.accessMethod)
                LabeledContent(sbText("未应用改动", "Unapplied changes"),
                               value: dirty ? sbText("有，待应用", "Yes, pending apply")
                                            : sbText("无", "None"))
                if model.hasBackup(for: shownDomains) {
                    LabeledContent(sbText("原偏好备份", "Original-preference backup"),
                                   value: model.backupDate(for: shownDomains).map {
                                       $0.formatted(date: .abbreviated, time: .shortened)
                                   } ?? sbText("已备份", "Backed up"))
                } else {
                    LabeledContent(sbText("原偏好备份", "Original-preference backup"),
                                   value: sbText("暂无（首次应用前自动备份）",
                                                 "None yet (created before first apply)"))
                }
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(model.busyTitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if !model.loaded {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(sbText("正在读取当前偏好…", "Reading current preferences…"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(shownGroups, id: \.self) { group in
                Section(L(group)) {
                    ForEach(shownTweaks.filter { $0.group == group }) { tweak in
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
                Button {
                    confirmsApply = true
                } label: {
                    Label(sbText("应用改动", "Apply changes"), systemImage: "checkmark.circle")
                }
                .disabled(model.busy || !model.loaded || !dirty)
                Button(role: .destructive) {
                    confirmsRestore = true
                } label: {
                    Label(sbText("还原原偏好", "Restore original preferences"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || !model.loaded || !model.hasBackup(for: shownDomains))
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
        .task { await model.load() }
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
