// SPDX-License-Identifier: GPL-3.0-only
//
//  IconBatchImport.swift
//  Batch PNG icon import for the custom-icon tool (line H,
//  GAP-A1 Facet batch import): pick a folder whose PNGs are
//  named `bundleID.png` (subfolders are scanned too) and apply
//  the whole set in one pass. Parsing, planning and applying
//  reuse the icon-theme repository pipeline, so the write set
//  is exactly the existing custom-icon writer's: every icon is
//  written through the WebClip + IconState swap with the
//  original layout backed up in place, and Restore All on the
//  custom-icon page undoes the batch. Apps that are not on the
//  home screen are skipped and counted, and the Clock /
//  Calendar live icons follow the user's skip switches.
//  Format facts follow Facet (GPL-3.0); this is LilaShift's own
//  implementation. See THIRD_PARTY_NOTICES.md.
//
import SwiftUI
import UniformTypeIdentifiers

enum IconBatchImport {
    /// Icons parsed from a folder of `bundleID.png` files.
    static func loadIcons(fromFolder folder: URL) throws -> [SamaeImportedIcon] {
        try SamaeIconThemeRepo.icons(fromFolder: folder)
    }

    /// What a batch would write, given the apps on the home
    /// screen. Pure planning lives in the theme repository so
    /// the preview counts are the counts the writer performs.
    static func preview(
        icons: [SamaeImportedIcon],
        installedBundleIDs: Set<String>
    ) -> (targets: [SamaeImportedIcon], skippedNotInstalled: Int,
          skippedExcluded: Int) {
        SamaeIconThemeRepo.plan(icons: icons,
                                installedBundleIDs: installedBundleIDs)
    }

    /// Applies a parsed batch through the existing icon writer.
    static func apply(
        icons: [SamaeImportedIcon],
        hideOriginal: Bool = true,
        log: (String) -> Void = { _ in }
    ) throws -> SamaeIconThemeApplyReport {
        try SamaeIconThemeRepo.applyTheme(
            icons: icons, hideOriginal: hideOriginal, log: log)
    }
}

struct IconBatchImportSection: View {
    @EnvironmentObject private var model: IconThemeModel
    @State private var showFolderPicker = false
    @State private var pendingIcons: [SamaeImportedIcon] = []
    @State private var previewText: String?
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        Section {
            Button {
                showFolderPicker = true
            } label: {
                Label(LilaCopy.localized("批量导入图标文件夹（Bundle ID 命名 PNG）",
                                         "Batch-Import an Icon Folder (PNGs named by Bundle ID)"),
                      systemImage: "folder.badge.plus")
            }
            .disabled(busy || model.busy)
            if !pendingIcons.isEmpty {
                if let previewText {
                    Text(previewText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await applyPending() }
                } label: {
                    Label(LilaCopy.localized("应用这批图标（\(pendingIcons.count) 个）",
                                             "Apply This Batch (\(pendingIcons.count) icons)"),
                          systemImage: "checkmark.circle")
                }
                .disabled(busy || model.busy)
            }
            if let status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(LilaCopy.localized("批量导入", "Batch Import"))
        } footer: {
            Text(LilaCopy.localized(
                "文件夹里的 PNG 须以「Bundle ID.png」命名（如 com.apple.mobilesafari.png），子文件夹也会扫描。未安装的应用跳过，时钟/日历按实时图标开关跳过；写入前原布局已备份，可在本页一键全部还原。",
                "PNGs in the folder must be named \"Bundle ID.png\" (for example com.apple.mobilesafari.png); subfolders are scanned too. Apps that are not installed are skipped, Clock/Calendar follow the live-icon switches, the original layout is backed up before writing, and Restore All on this page undoes the batch."))
        }
        .fileImporter(isPresented: $showFolderPicker,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else {
                if case .failure(let error) = result {
                    status = error.localizedDescription
                }
                return
            }
            busy = true
            status = nil
            Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let outcome = Result { try IconBatchImport.loadIcons(fromFolder: url) }
                await MainActor.run {
                    busy = false
                    switch outcome {
                    case .success(let icons):
                        guard !icons.isEmpty else {
                            pendingIcons = []
                            previewText = nil
                            status = LilaCopy.localized("这个文件夹里没有可用的图标文件（需要以 Bundle ID 命名的 PNG）。未导入任何内容。",
                                                        "This folder holds no usable icon files (PNGs named by Bundle ID). Nothing was imported.")
                            return
                        }
                        pendingIcons = icons
                        // The installed-apps scan decides what
                        // counts as "not installed": if the scan
                        // itself failed, saying so beats silently
                        // treating every icon as not installed.
                        let scanned: [HomeScreenApp]
                        do {
                            scanned = try IconThemeStore.shared.scanHomeScreenApps()
                        } catch {
                            pendingIcons = []
                            previewText = nil
                            status = LilaCopy.localized("读取主屏幕应用列表失败，无法核对哪些图标可写：", "Reading the home-screen app list failed, so which icons can be written is unknown: ") + error.localizedDescription
                            return
                        }
                        let installed = Set(scanned.map(\.bundleID))
                        let plan = IconBatchImport.preview(
                            icons: icons, installedBundleIDs: installed)
                        previewText = LilaCopy.localized(
                            "将写入 \(plan.targets.count) 个；未安装跳过 \(plan.skippedNotInstalled) 个，实时图标跳过 \(plan.skippedExcluded) 个。",
                            "Will write \(plan.targets.count); \(plan.skippedNotInstalled) not installed skipped, \(plan.skippedExcluded) live icons skipped.")
                    case .failure(let error):
                        pendingIcons = []
                        previewText = nil
                        status = error.localizedDescription
                    }
                }
            }
        }
    }

    private func applyPending() async {
        busy = true
        defer { busy = false }
        let icons = pendingIcons
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try IconBatchImport.apply(icons: icons) }
        }.value
        switch outcome {
        case .success(let report):
            pendingIcons = []
            previewText = nil
            var summary = LilaCopy.localized(
                "已写入 \(report.appliedCount) 个图标；未安装跳过 \(report.skippedNotInstalled) 个，实时图标跳过 \(report.skippedExcluded) 个。刷新 SpringBoard 后在桌面查看效果。",
                "Applied \(report.appliedCount) icons; \(report.skippedNotInstalled) not installed skipped, \(report.skippedExcluded) live icons skipped. Refresh SpringBoard to see them on the Home Screen.")
            if let failedBundleID = report.failedBundleID {
                summary += "\n" + LilaCopy.localized(
                    "在 \(failedBundleID) 处失败已停止：\(report.failureReason ?? "")；其后 \(report.notAttemptedCount) 个未尝试，可重试本批。",
                    "Stopped at \(failedBundleID): \(report.failureReason ?? ""); \(report.notAttemptedCount) were not attempted — retry the batch.")
            }
            status = summary
            await model.refreshApps()
        case .failure(let error):
            status = error.localizedDescription
        }
    }
}
