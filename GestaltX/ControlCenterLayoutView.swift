// SPDX-License-Identifier: GPL-3.0-only
//
//  ControlCenterLayoutView.swift
//  Editor page for the Control Center layout (line H, S-22):
//  preview each page's controls, drag to reorder, apply a
//  preset, toggle legacy modules, and restore the pre-edit
//  snapshot. All writes go through ControlCenterLayoutStore,
//  which snapshots the original file before the first write,
//  refuses to apply over a changed baseline, verifies every
//  write by read-back and restores on failure.
//
import SwiftUI

struct ControlCenterLayoutView: View {
    @State private var pages: [ControlCenterPage] = []
    @State private var layoutBaseline: Data?
    @State private var modules: [ControlCenterLegacyModule] = []
    @State private var modulesBaseline: Data?
    @State private var hasLayoutBackup = false
    @State private var hasModulesBackup = false
    @State private var busy = false
    @State private var status: String?
    @State private var loadError: String?

    private var store: ControlCenterLayoutStore { .shared }

    var body: some View {
        List {
            if let loadError {
                Section {
                    Label(loadError, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await load() }
                    } label: {
                        Label(LilaCopy.localized("重新载入", "Reload"),
                              systemImage: "arrow.clockwise")
                    }
                    .disabled(busy)
                }
            }

            if pages.isEmpty && modules.isEmpty && loadError == nil {
                Section {
                    ContentUnavailableView {
                        Label(LilaCopy.localized("没有读到控制中心布局", "No Control Center layout was read"),
                              systemImage: "square.grid.2x2")
                    } description: {
                        Text(LilaCopy.localized("布局文件为空或当前通道读不到内容；不是显示故障。重新载入或先确认文件通道可用。",
                                                "The layout file is empty or the current channel cannot read it — this is not a display fault. Reload, or check the file channel first."))
                    } actions: {
                        Button {
                            Task { await load() }
                        } label: {
                            Label(LilaCopy.localized("重新载入", "Reload"),
                                  systemImage: "arrow.clockwise")
                        }
                        .disabled(busy)
                    }
                }
            }

            ForEach($pages) { $page in
                Section {
                    ForEach(page.controls) { control in
                        HStack(spacing: 10) {
                            Image(systemName: "square.grid.2x2")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(control.id)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                if !control.kind.isEmpty {
                                    Text(control.kind)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Text(control.size)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onMove { source, destination in
                        page.controls.move(fromOffsets: source, toOffset: destination)
                    }
                } header: {
                    Text(LilaCopy.localized("页面 \(page.id)", "Page \(page.id)"))
                } footer: {
                    Text(LilaCopy.localized(
                        "点右上角编辑后拖动排序；改动先留在本页，点下方应用才写入。",
                        "Tap Edit, then drag to reorder. Changes stay on this page until you tap Apply below."))
                }
            }

            if !pages.isEmpty {
                Section {
                    ForEach(ControlCenterLayout.presets, id: \.nameEN) { preset in
                        Button {
                            applyPreset(preset.firstIDs)
                        } label: {
                            Label(LilaCopy.localized(preset.nameZH, preset.nameEN),
                                  systemImage: "wand.and.stars")
                        }
                        .disabled(busy)
                    }
                    Button {
                        Task { await applyLayout() }
                    } label: {
                        Label(LilaCopy.localized("应用布局（先备份原文件）",
                                                 "Apply Layout (original backed up first)"),
                              systemImage: "checkmark.circle")
                    }
                    .disabled(busy || layoutBaseline == nil)
                    if hasLayoutBackup {
                        Button(role: .destructive) {
                            Task { await restore(.layout) }
                        } label: {
                            Label(LilaCopy.localized("恢复布局备份", "Restore Layout Backup"),
                                  systemImage: "arrow.uturn.backward")
                        }
                        .disabled(busy)
                    }
                } header: {
                    Text(LilaCopy.localized("布局预设与应用", "Presets & Apply"))
                }
            }

            if !modules.isEmpty {
                Section {
                    ForEach($modules) { $module in
                        Toggle(module.id, isOn: $module.enabled)
                            .font(.subheadline)
                            .disabled(busy)
                    }
                    Button {
                        Task { await applyModules() }
                    } label: {
                        Label(LilaCopy.localized("应用模块开关（先备份原文件）",
                                                 "Apply Module Switches (original backed up first)"),
                              systemImage: "checkmark.circle")
                    }
                    .disabled(busy || modulesBaseline == nil)
                    if hasModulesBackup {
                        Button(role: .destructive) {
                            Task { await restore(.modules) }
                        } label: {
                            Label(LilaCopy.localized("恢复模块备份", "Restore Module Backup"),
                                  systemImage: "arrow.uturn.backward")
                        }
                        .disabled(busy)
                    }
                } header: {
                    Text(LilaCopy.localized("旧版模块", "Legacy Modules"))
                } footer: {
                    Text(LilaCopy.localized(
                        "关闭的模块会从控制中心隐藏；随时可再打开或用备份恢复。",
                        "Switched-off modules are hidden from Control Center; switch them back on or restore the backup at any time."))
                }
            }

            if let status {
                Section {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(LilaCopy.localized("控制中心布局", "Control Center Layout"))
        .toolbar { EditButton() }
        .task { await load() }
    }

    // MARK: - Actions

    private func load() async {
        busy = true
        defer { busy = false }
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<
            (ControlCenterLayout.Snapshot<[ControlCenterPage]>,
             ControlCenterLayout.Snapshot<[ControlCenterLegacyModule]>), Error> in
            do {
                return .success((try store.layout(), try store.modules()))
            } catch {
                return .failure(error)
            }
        }.value
        switch outcome {
        case .success(let (layout, mods)):
            pages = layout.value
            layoutBaseline = layout.baseline
            hasLayoutBackup = layout.hasBackup
            modules = mods.value
            modulesBaseline = mods.baseline
            hasModulesBackup = mods.hasBackup
            loadError = nil
        case .failure(let error):
            loadError = error.localizedDescription
        }
    }

    private func applyPreset(_ firstIDs: [String]) {
        guard !pages.isEmpty else { return }
        pages[0].controls = ControlCenterLayout.presetOrder(pages[0].controls, preset: firstIDs)
        status = LilaCopy.localized(
            "预设已排到本页草稿，点「应用布局」才写入。",
            "Preset staged on this page; tap Apply Layout to write it.")
    }

    private func applyLayout() async {
        guard let layoutBaseline else { return }
        busy = true
        defer { busy = false }
        let edited = pages
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try store.applyLayout(edited, baseline: layoutBaseline) }
        }.value
        switch outcome {
        case .success(let snapshot):
            pages = snapshot.value
            self.layoutBaseline = snapshot.baseline
            hasLayoutBackup = snapshot.hasBackup
            status = LilaCopy.localized(
                "布局已写入并回读校验通过，重启或注销后在控制中心查看效果。",
                "Layout written and verified by read-back. Respring or restart to see it in Control Center.")
        case .failure(let error):
            status = error.localizedDescription
        }
    }

    private func applyModules() async {
        guard let modulesBaseline else { return }
        busy = true
        defer { busy = false }
        let edited = modules
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try store.applyModules(edited, baseline: modulesBaseline) }
        }.value
        switch outcome {
        case .success(let snapshot):
            modules = snapshot.value
            self.modulesBaseline = snapshot.baseline
            hasModulesBackup = snapshot.hasBackup
            status = LilaCopy.localized(
                "模块开关已写入并回读校验通过。",
                "Module switches written and verified by read-back.")
        case .failure(let error):
            status = error.localizedDescription
        }
    }

    private func restore(_ file: ControlCenterLayout.File) async {
        busy = true
        defer { busy = false }
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try store.restore(file) }
        }.value
        switch outcome {
        case .success:
            status = LilaCopy.localized(
                "已恢复到首次编辑前的原文件。",
                "Restored to the original file from before the first edit.")
            await load()
        case .failure(let error):
            status = error.localizedDescription
        }
    }
}
