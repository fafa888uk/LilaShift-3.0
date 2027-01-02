// SPDX-License-Identifier: GPL-3.0-only
//
//  KeyCatalogView.swift
//  The one generic page for the F2 preference-key batch catalog.
//  It renders whatever slice of KeyCatalog it is handed: the full
//  catalog on the tools page (advanced section), or a preset
//  group filter (the Settings & Phone hidden-options entry passes
//  exactly those two groups). Rendering is data-driven — groups,
//  kinds and domains all come from the catalog entries, never
//  from per-batch hand-written pages. Writes go through
//  KeyCatalogModel / PlistStore: originals are backed up per key,
//  and after an apply every row shows the value read back from
//  disk.

import SwiftUI

private func kcText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

struct KeyCatalogView: View {
    /// nil renders the full catalog; a group list renders only
    /// those groups (the Settings & Phone preset filter).
    var presetGroups: [String]? = nil

    @StateObject private var model = KeyCatalogModel()
    @State private var expandedDiagnostics: Set<String> = []
    @State private var confirmsApply = false

    private var shownEntries: [KeyCatalogEntry] {
        guard let presetGroups else { return KeyCatalog.entries }
        return KeyCatalog.entries.filter { presetGroups.contains($0.group) }
    }

    private var shownGroups: [KeyCatalogGroup] {
        KeyCatalog.groups(among: shownEntries)
    }

    var body: some View {
        List {
            Section {
                Text(kcText("按组渲染的偏好键批目录（需要令牌通道）。改动先攒在本页，点「应用改动」才写入；写入前自动备份每个键的原值，可按组还原。应用后每行会显示从磁盘回读的实际值。标有「内部诊断」的组默认折叠，多为系统内部测试键，误写可能干扰对应功能，请只在明确知道用途时开启。",
                            "A data-driven catalog of preference-key batches (needs the token channel). Changes stage on this page until you tap Apply; every key's original value is backed up before writing and can be restored per group. After applying, each row shows the value read back from disk. Groups marked Internal diagnostics start collapsed: they are mostly internal testing keys and can disturb the matching feature when set blindly."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section(kcText("状态", "Status")) {
                LabeledContent(kcText("通道", "Channel"), value: model.accessMethod)
                LabeledContent(kcText("未应用改动", "Unapplied changes"),
                               value: model.isDirty(shownEntries)
                                   ? kcText("有，待应用", "Yes, pending apply")
                                   : kcText("无", "None"))
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(kcText("正在处理…", "Working…"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if !model.loaded {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(kcText("正在读取当前偏好…", "Reading current preferences…"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Button {
                    confirmsApply = true
                } label: {
                    Text(kcText("应用改动", "Apply changes"))
                }
                .disabled(model.busy || !model.loaded || !model.isDirty(shownEntries))
            }

            if let loadError = model.loadError {
                Section(kcText("读取失败", "Load failed")) {
                    Text(loadError)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                    Button(kcText("重试", "Retry")) {
                        Task { await model.retry(shownEntries) }
                    }
                }
            }
            if !model.skippedDomains.isEmpty {
                Section {
                    Text(kcText("以下偏好域这次没读到，对应行显示的是默认值，不要据此判断开关状态：\(model.skippedDomains.joined(separator: "、"))",
                                "These preference domains could not be read this time; their rows show defaults, not real switch state: \(model.skippedDomains.joined(separator: ", "))"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if shownEntries.isEmpty {
                Section {
                    ContentUnavailableView(
                        kcText("没有可显示的选项", "No options to show"),
                        systemImage: "tray",
                        description: Text(kcText("这个目录在当前筛选下没有任何条目。", "This catalog has no entries under the current filter.")))
                }
            }

            ForEach(shownGroups) { group in
                if group.diagnostic {
                    Section {
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { expandedDiagnostics.contains(group.name) },
                                set: { expanded in
                                    if expanded { expandedDiagnostics.insert(group.name) }
                                    else { expandedDiagnostics.remove(group.name) }
                                })
                        ) {
                            groupRows(group)
                        } label: {
                            Text(L(group.name))
                                .font(.headline)
                        }
                        restoreRow(group)
                    } header: {
                        Text(kcText("内部诊断", "Internal diagnostics"))
                    }
                } else {
                    Section(L(group.name)) {
                        groupRows(group)
                        restoreRow(group)
                    }
                }
            }
        }
        .task { await model.load(shownEntries) }
        .confirmationDialog(kcText("应用改动？", "Apply changes?"),
                            isPresented: $confirmsApply) {
            Button(kcText("应用", "Apply")) {
                Task { await model.apply(shownEntries) }
            }
            Button(kcText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(kcText("写入前会备份每个键的原值，应用后逐行显示回读值。",
                        "Original values are backed up before writing; read-back values are shown per row after applying."))
        }
        .alert(kcText("结果", "Result"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } })
        ) {
            Button(kcText("好", "OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    @ViewBuilder
    private func groupRows(_ group: KeyCatalogGroup) -> some View {
        ForEach(KeyCatalog.entries(inGroup: group.name).filter { entry in
            shownEntries.contains { $0.id == entry.id }
        }) { entry in
            entryRow(entry)
        }
    }

    @ViewBuilder
    private func restoreRow(_ group: KeyCatalogGroup) -> some View {
        Button(role: .destructive) {
            let entries = KeyCatalog.entries(inGroup: group.name)
            Task { await model.restoreGroup(entries) }
        } label: {
            Text(kcText("还原本组原值", "Restore this group's original values"))
                .font(.subheadline)
        }
        .disabled(model.busy || !model.loaded)
    }

    @ViewBuilder
    private func entryRow(_ entry: KeyCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch entry.kind {
            case .bool:
                Toggle(isOn: binding(for: entry)) {
                    Text(L(entry.titleKey))
                }
            case .slider:
                if let spec = entry.slider {
                    HStack {
                        Text(L(entry.titleKey))
                        Spacer()
                        Text("\(KeyCatalogEntry.formatNumber(model.sliderState[entry.id] ?? spec.defaultValue)) \(L(spec.unitKey))")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(value: sliderBinding(for: entry),
                           in: spec.minValue...spec.maxValue, step: spec.step)
                }
            case .integer, .text:
                HStack {
                    Text(L(entry.titleKey))
                    Spacer()
                    TextField(entry.effectiveKey, text: textBinding(for: entry))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(maxWidth: 180)
                }
            }
            Text(L(entry.detailKey))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text(entry.domain.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("·")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(entry.effectiveKey)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let back = model.readback[entry.id] {
                Text(kcText("回读：", "Read back: ") + back)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func binding(for entry: KeyCatalogEntry) -> Binding<Bool> {
        Binding(get: { model.boolState[entry.id] ?? false },
                set: { model.boolState[entry.id] = $0 })
    }

    private func sliderBinding(for entry: KeyCatalogEntry) -> Binding<Double> {
        Binding(get: { model.sliderState[entry.id] ?? entry.slider?.defaultValue ?? 0 },
                set: { model.sliderState[entry.id] = $0 })
    }

    private func textBinding(for entry: KeyCatalogEntry) -> Binding<String> {
        Binding(get: { model.textState[entry.id] ?? "" },
                set: { model.textState[entry.id] = $0 })
    }
}
