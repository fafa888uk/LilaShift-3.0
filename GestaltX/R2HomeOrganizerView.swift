// SPDX-License-Identifier: GPL-3.0-only
//
//  R2HomeOrganizerView.swift
//  Checklist 188 page: preview-first Home Screen organizer.
//  Nothing is written until a plan has been previewed (miniature
//  pages plus every folder's contents) and the user taps the
//  explicit apply button. Local actions work fully offline.

import Combine
import SwiftUI
import Foundation

@MainActor
final class R2OrganizerModel: ObservableObject {
    @Published var layout: [String: Any]?
    @Published var pending: [String: Any]?
    @Published var pendingLabel = ""
    @Published var snapshots: [R2LayoutSnapshotInfo] = []
    @Published var busy = false
    @Published var status: String?
    @Published var aiText = ""
    @Published var config = R2HomeOrganizerStore.AIConfig()

    var pages: [[Any]] {
        (layout?["iconLists"] as? [Any])?.map { $0 as? [Any] ?? [] } ?? []
    }
    var pendingPages: [[Any]] {
        (pending?["iconLists"] as? [Any])?.map { $0 as? [Any] ?? [] } ?? []
    }
    var appCount: Int { layout.map(R2IconLayoutMath.appCount(in:)) ?? 0 }

    func load() async {
        busy = true
        let result = await WorkDeadline.run(
            stage: LilaCopy.localized("主屏幕整理", "Home Organizer"), seconds: 30) {
            (try R2HomeOrganizerStore.loadLayout(), R2HomeOrganizerStore.snapshots())
        }
        busy = false
        switch result {
        case .success(let value):
            layout = value.0
            snapshots = value.1
            config = R2HomeOrganizerStore.aiConfig
        case .failure(let error):
            status = error.localizedDescription
        }
    }

    private func stage(_ proposed: [String: Any], label: String) {
        guard let layout else { return }
        do {
            try R2IconLayoutMath.verifyConservation(before: layout, after: proposed)
            pending = proposed
            pendingLabel = label
        } catch {
            status = error.localizedDescription
        }
    }

    func sort(descending: Bool) {
        guard let layout else { return }
        stage(R2IconLayoutMath.sortedByName(layout, descending: descending),
              label: descending
                ? LilaCopy.localized("按名称降序", "Sort by name, descending")
                : LilaCopy.localized("按名称升序", "Sort by name, ascending"))
    }

    func dissolve(page index: Int) {
        guard let layout else { return }
        stage(R2IconLayoutMath.dissolvingFolders(layout, pageIndex: index),
              label: LilaCopy.localized("解散第 \(index + 1) 页的文件夹", "Dissolve folders on page \(index + 1)"))
    }

    func applyPending() {
        guard let pending, !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("写入主屏幕布局", "Write Home Screen Layout"), seconds: 30) {
                try R2HomeOrganizerStore.writeLayout(pending)
                return try R2HomeOrganizerStore.loadLayout()
            }
            busy = false
            switch result {
            case .success(let fresh):
                layout = fresh
                self.pending = nil
                status = LilaCopy.localized("已写入并复验守恒，刷新桌面后生效。",
                                             "Written and re-verified for conservation. Refresh SpringBoard to apply.")
            case .failure(let error):
                status = error.localizedDescription
            }
        }
    }

    func snapshot() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("布局快照", "Layout Snapshot"), seconds: 30) {
                _ = try R2HomeOrganizerStore.takeSnapshot(
                    name: LilaCopy.localized("快照", "Snapshot") + " "
                        + Date().formatted(date: .abbreviated, time: .shortened))
                return R2HomeOrganizerStore.snapshots()
            }
            busy = false
            if case .success(let list) = result { snapshots = list }
            status = result.errorText
        }
    }

    func restoreSnapshot(_ info: R2LayoutSnapshotInfo) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("恢复布局快照", "Restore Layout Snapshot"), seconds: 30) {
                try R2HomeOrganizerStore.restoreSnapshot(info)
                return try R2HomeOrganizerStore.loadLayout()
            }
            busy = false
            if case .success(let fresh) = result { layout = fresh }
            status = result.errorText
        }
    }

    func restoreOriginal() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("恢复原始布局", "Restore Original Layout"), seconds: 30) {
                try R2HomeOrganizerStore.restoreOriginal()
                return try R2HomeOrganizerStore.loadLayout()
            }
            busy = false
            if case .success(let fresh) = result { layout = fresh }
            status = result.errorText
        }
    }

    func saveConfig() {
        R2HomeOrganizerStore.aiConfig = config
        status = LilaCopy.localized("端点设置已保存。", "Endpoint settings saved.")
    }

    func askAI() {
        guard let layout, !busy else { return }
        var ids: [String] = []
        if let pages = layout["iconLists"] as? [Any] {
            R2IconLayoutMath.appIDs(in: pages, into: &ids)
        }
        let apps = ids.map { (id: $0, name: IconThemeStore.friendlyName(for: $0)) }
        let currentConfig = config
        busy = true
        aiText = ""
        Task {
            do {
                let reply = try await R2HomeOrganizerStore.requestPlan(
                    config: currentConfig, apps: apps,
                    onToken: { token in
                        Task { @MainActor in self.aiText += token }
                    })
                let proposed = try R2HomeOrganizerStore.layout(fromPlanJSON: reply, current: layout)
                stage(proposed, label: LilaCopy.localized("AI 整理方案", "AI Organizing Plan"))
            } catch {
                status = error.localizedDescription
            }
            busy = false
        }
    }
}

struct R2HomeOrganizerView: View {
    @StateObject private var model = R2OrganizerModel()
    @State private var showAIConfig = false

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                LabeledContent(LilaCopy.localized("App 总数（含文件夹内）", "Apps (including inside folders)"),
                               value: "\(model.appCount)")
                LabeledContent(LilaCopy.localized("页数", "Pages"), value: "\(model.pages.count)")
            } header: {
                Text(LilaCopy.localized("当前布局", "Current Layout"))
            }

            Section {
                Button(LilaCopy.localized("按名称升序排列", "Sort by Name, Ascending")) { model.sort(descending: false) }
                Button(LilaCopy.localized("按名称降序排列", "Sort by Name, Descending")) { model.sort(descending: true) }
                ForEach(Array(model.pages.enumerated()), id: \.offset) { index, page in
                    if page.contains(where: { R2IconLayoutMath.isFolder($0) }) {
                        Button(LilaCopy.localized("解散第 \(index + 1) 页的文件夹",
                                                    "Dissolve Folders on Page \(index + 1)")) {
                            model.dissolve(page: index)
                        }
                    }
                }
            } header: {
                Text(LilaCopy.localized("本地整理（不需要网络）", "Local Organizing (No Network Needed)"))
            }

            if model.pending != nil {
                Section {
                    R2LayoutPreview(pages: model.pendingPages)
                    Button(LilaCopy.localized("确认应用这个布局", "Apply This Layout")) {
                        model.applyPending()
                    }
                    .fontWeight(.semibold)
                    .disabled(model.busy)
                    Button(LilaCopy.localized("放弃方案", "Discard Plan"), role: .destructive) {
                        model.pending = nil
                    }
                    .disabled(model.busy)
                } header: {
                    Text(LilaCopy.localized("预览", "Preview") + " · " + model.pendingLabel)
                } footer: {
                    Text(LilaCopy.localized("未点确认前绝不写入。应用后会再次复验 App 与小组件守恒。",
                                             "Nothing is written until you tap Apply. Conservation of apps and widgets is re-verified after writing."))
                }
            }

            Section {
                Button(LilaCopy.localized("保存当前布局快照", "Save a Layout Snapshot")) { model.snapshot() }
                    .disabled(model.busy)
                ForEach(model.snapshots) { info in
                    Button {
                        model.restoreSnapshot(info)
                    } label: {
                        HStack {
                            Text(info.name)
                            Spacer()
                            Text("\(info.appCount)").foregroundStyle(.secondary)
                        }
                    }
                    .disabled(model.busy)
                }
                Button(LilaCopy.localized("恢复原始布局", "Restore the Original Layout")) { model.restoreOriginal() }
                    .disabled(model.busy)
            } header: {
                Text(LilaCopy.localized("布局快照", "Layout Snapshots"))
            }

            Section {
                Text(LilaCopy.localized(
                    "AI 整理会把主屏幕 App 清单（名称与 Bundle ID）发送到你填写的端点，请确认你信任该端点。本地整理不需要网络。",
                    "AI organizing sends your Home Screen app list (names and bundle IDs) to the endpoint you enter. Only use an endpoint you trust. Local organizing needs no network."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(LilaCopy.localized("端点设置", "Endpoint Settings")) { showAIConfig = true }
                Button(LilaCopy.localized("让 AI 生成整理方案", "Ask AI for a Plan")) { model.askAI() }
                    .disabled(model.busy || model.layout == nil)
                if !model.aiText.isEmpty {
                    Text(model.aiText).font(.caption).foregroundStyle(.secondary).lineLimit(6)
                }
            } header: {
                Text(LilaCopy.localized("AI 整理（自备端点）", "AI Organizing (Your Endpoint)"))
            }
        }
        .navigationTitle(LilaCopy.localized("主屏幕整理", "Home Organizer"))
        .task { await model.load() }
        .overlay { if model.busy { ProgressView() } }
        .sheet(isPresented: $showAIConfig) {
            NavigationStack {
                Form {
                    TextField("https://api.openai.com/v1", text: $model.config.baseURL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API Key", text: $model.config.apiKey)
                    TextField(LilaCopy.localized("模型", "Model"), text: $model.config.model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(LilaCopy.localized("风格提示（可选）", "Style prompt (optional)"),
                              text: $model.config.stylePrompt, axis: .vertical)
                }
                .navigationTitle(LilaCopy.localized("端点设置", "Endpoint Settings"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(LilaCopy.localized("保存", "Save")) {
                            model.saveConfig()
                            showAIConfig = false
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button(LilaCopy.localized("取消", "Cancel")) { showAIConfig = false }
                    }
                }
            }
        }
    }
}

/// Miniature page preview: app initials in a grid, folders shown
/// with their full contents listed underneath the pages.
struct R2LayoutPreview: View {
    let pages: [[Any]]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                VStack(alignment: .leading, spacing: 6) {
                    Text(LilaCopy.localized("第 \(index + 1) 页", "Page \(index + 1)"))
                        .font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                        ForEach(Array(page.enumerated()), id: \.offset) { _, slot in
                            slotView(slot)
                        }
                    }
                    ForEach(Array(page.enumerated()), id: \.offset) { _, slot in
                        if let summary = folderSummary(slot) {
                            Text(summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func folderSummary(_ slot: Any) -> String? {
        guard let folder = slot as? [String: Any],
              let folderPages = folder["iconLists"] as? [Any] else { return nil }
        let name = folder["displayName"] as? String ?? ""
        var ids: [String] = []
        R2IconLayoutMath.appIDs(in: folderPages, into: &ids)
        let title = name.isEmpty ? LilaCopy.localized("文件夹", "Folder") : name
        return title + " · " + ids.map { IconThemeStore.friendlyName(for: $0) }.joined(separator: "、")
    }

    @ViewBuilder
    private func slotView(_ slot: Any) -> some View {
        if let id = slot as? String {
            Text(String(IconThemeStore.friendlyName(for: id).prefix(1)))
                .font(.caption2)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else if R2IconLayoutMath.isFolder(slot) {
            Image(systemName: "folder.fill")
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(Color.secondary.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            Image(systemName: "rectangle.on.rectangle")
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}
