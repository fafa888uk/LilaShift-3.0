// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemOverwriteView.swift
//  Line L page: custom overwrite (mobile-root scope), wallet
//  pass suffix editing and residue cleanup. All state shown
//  comes from disk read-back; a failed write says so.

import SwiftUI
import UniformTypeIdentifiers

struct SystemOverwriteView: View {
    @State private var targetPath = ""
    @State private var sourceName: String?
    @State private var sourceData: Data?
    @State private var picking = false
    @State private var status: String?
    @State private var busy = false
    @State private var passes: [SystemOverwriteEngine.PassEntry] = []
    @State private var residue: [String] = []
    @State private var selectedResidue: Set<String> = []
    @State private var confirmsResidueDelete = false
    @State private var confirmsOverwrite = false
    @State private var snapshots: [String] = []
    @State private var suffixInputs: [String: String] = [:]

    var body: some View {
        List {
            if let status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                TextField("/private/var/mobile/Library/...", text: $targetPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                HStack {
                    Text(LilaCopy.localized("源文件", "Source"))
                    Spacer()
                    Text(sourceName ?? LilaCopy.localized("未选择", "None"))
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                Button(LilaCopy.localized("选择源文件", "Choose Source File")) { picking = true }
                Button(LilaCopy.localized("覆盖目标文件", "Overwrite Target")) { confirmsOverwrite = true }
                    .disabled(busy || sourceData == nil || targetPath.isEmpty)
            } header: {
                Text(LilaCopy.localized("自定义覆盖", "Custom Overwrite"))
            } footer: {
                Text(LilaCopy.localized(
                    "仅 /private/var/mobile 下的目标可写（系统字体、/private/var/db 等不在文件通道范围内，会如实拒绝）。源文件不得大于目标；较短时零填充保持目标原大小。写入前自动快照原文件，写入后回读校验，可在本页一键还原。",
                    "Only targets under /private/var/mobile are writable (system fonts, /private/var/db and similar are outside the file channel and are refused as-is). The source must not be larger than the target; a shorter source is zero-padded to keep the target's size. The original is snapshotted before writing, verified by read-back, and can be restored below."))
            }

            Section {
                if passes.isEmpty {
                    Text(LilaCopy.localized("未扫描到带 pass.json 的卡包。点下方刷新重试。",
                                            "No passes with pass.json found. Tap refresh to retry."))
                        .foregroundStyle(.secondary)
                }
                ForEach(passes) { pass in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(pass.name).font(.headline)
                        Text(LilaCopy.localized("当前尾号：\(pass.suffix ?? "（无）")",
                                                "Current suffix: \(pass.suffix ?? "(none)")"))
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            TextField(LilaCopy.localized("新尾号", "New suffix"),
                                      text: Binding(
                                        get: { suffixInputs[pass.dirPath] ?? pass.suffix ?? "" },
                                        set: { suffixInputs[pass.dirPath] = $0 }))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                            Button(LilaCopy.localized("保存", "Save")) { saveSuffix(pass) }
                                .disabled(busy)
                        }
                    }
                }
                Button(LilaCopy.localized("刷新卡包", "Refresh Passes")) { refreshPasses() }
            } header: {
                Text(LilaCopy.localized("钱包卡号尾号", "Wallet Card Suffix"))
            } footer: {
                Text(LilaCopy.localized(
                    "卡面图替换在「钱包卡面」页；这里改 pass.json 的尾号字段，同样先快照、写后回读，可在本页还原区恢复。",
                    "Card artwork lives on the Wallet Card Face page; this edits the suffix field in pass.json, with the same snapshot, read-back and restore."))
            }

            Section {
                if residue.isEmpty {
                    Text(LilaCopy.localized("未发现规则命中的残留。点下方扫描重试。",
                                            "No rule-matched residue found. Tap scan to retry."))
                        .foregroundStyle(.secondary)
                }
                ForEach(residue, id: \.self) { path in
                    Button {
                        if selectedResidue.contains(path) { selectedResidue.remove(path) }
                        else { selectedResidue.insert(path) }
                    } label: {
                        HStack {
                            Image(systemName: selectedResidue.contains(path) ? "checkmark.square.fill" : "square")
                            Text(path).font(.caption).foregroundStyle(.primary).lineLimit(2)
                        }
                    }
                }
                Button(LilaCopy.localized("扫描残留", "Scan Residue")) { refreshResidue() }
                Button(LilaCopy.localized("删除所选（\(selectedResidue.count)）", "Delete Selected (\(selectedResidue.count))"),
                       role: .destructive) { confirmsResidueDelete = true }
                    .disabled(busy || selectedResidue.isEmpty)
            } header: {
                Text(LilaCopy.localized("残留清理", "Residue Cleanup"))
            } footer: {
                Text(LilaCopy.localized(
                    "按残留规则表扫描 /private/var/mobile/Library 下的已知越狱工具残留，只删勾选项，删后逐项回读核实；规则表之外的根目录不在文件通道范围内，不在此处理。",
                    "Scans Library under /private/var/mobile for known jailbreak-tool residue from the rule table. Only checked items are deleted, each verified gone afterwards; rule roots outside the file channel are not handled here."))
            }

            if !snapshots.isEmpty {
                Section {
                    ForEach(snapshots, id: \.self) { target in
                        HStack {
                            Text(target).font(.caption).lineLimit(2)
                            Spacer()
                            Button(LilaCopy.localized("还原", "Restore")) { restore(target) }
                                .disabled(busy)
                        }
                    }
                } header: {
                    Text(LilaCopy.localized("覆盖快照（可还原）", "Overwrite Snapshots"))
                }
            }
        }
        .navigationTitle(LilaCopy.localized("系统覆盖与清理", "System Overwrite & Cleanup"))
        .navigationBarTitleDisplayMode(.inline)
        .task { refreshAll() }
        .confirmationDialog(
            LilaCopy.localized("删除所选残留？此操作没有备份、不可恢复。",
                               "Delete the selected residue? There is no backup; this cannot be undone."),
            isPresented: $confirmsResidueDelete, titleVisibility: .visible) {
            Button(LilaCopy.localized("删除 \(selectedResidue.count) 项", "Delete \(selectedResidue.count) item(s)"),
                   role: .destructive) { deleteSelected() }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(selectedResidue.sorted().joined(separator: "\n"))
        }
        .confirmationDialog(
            LilaCopy.localized("覆盖目标文件？", "Overwrite the target file?"),
            isPresented: $confirmsOverwrite, titleVisibility: .visible) {
            Button(LilaCopy.localized("覆盖", "Overwrite"), role: .destructive) { applyOverwrite() }
            Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized("目标：\(targetPath)\n源文件：\(sourceData?.count ?? 0) 字节。覆盖前会自动快照原文件，可在本页还原。",
                                     "Target: \(targetPath)\nSource: \(sourceData?.count ?? 0) bytes. The original is snapshotted before overwriting and can be restored on this page."))
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    sourceData = data
                    sourceName = url.lastPathComponent
                } else {
                    status = LilaCopy.localized("源文件读取失败。", "Could not read the source file.")
                }
            }
        }
    }

    private func refreshAll() {
        refreshPasses(); refreshResidue()
        snapshots = SystemOverwriteEngine.snapshotTargets()
    }

    private func refreshPasses() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = SystemOverwriteEngine.scanPasses()
            DispatchQueue.main.async { passes = found }
        }
    }

    private func refreshResidue() {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = SystemOverwriteEngine.scanResidue()
            DispatchQueue.main.async {
                residue = found
            }
        }
    }

    private func run(_ work: @escaping () throws -> String) {
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let message: String
            do { message = try work() }
            catch { message = error.localizedDescription }
            DispatchQueue.main.async {
                busy = false
                status = message
                snapshots = SystemOverwriteEngine.snapshotTargets()
            }
        }
    }

    private func applyOverwrite() {
        guard let sourceData else { return }
        let target = targetPath
        run {
            let applied = try SystemOverwriteEngine.overwrite(path: target, source: sourceData)
            return LilaCopy.localized("已覆盖并回读校验（源 \(applied) 字节）。重启或注销后系统才可能采用新内容。",
                                      "Overwritten and read-back verified (\(applied) source bytes). A restart or respring may be needed before the system uses the new content.")
        }
    }

    private func saveSuffix(_ pass: SystemOverwriteEngine.PassEntry) {
        let input = suffixInputs[pass.dirPath] ?? pass.suffix ?? ""
        run {
            try SystemOverwriteEngine.setSuffix(dirPath: pass.dirPath, suffix: input)
            return LilaCopy.localized("尾号已保存并回读确认。", "Suffix saved and read back.")
        }
        refreshPasses()
    }

    private func deleteSelected() {
        let targets = Array(selectedResidue)
        run {
            var deleted = 0
            var failures: [String] = []
            for path in targets {
                do { try SystemOverwriteEngine.deleteResidue(path); deleted += 1 }
                catch { failures.append(error.localizedDescription) }
            }
            if failures.isEmpty {
                return LilaCopy.localized("已删除 \(deleted) 项并逐项核实。",
                                          "Deleted \(deleted) item(s), each verified gone.")
            }
            return LilaCopy.localized("已删除 \(deleted) 项，失败 \(failures.count) 项：\(failures.first ?? "")",
                                      "Deleted \(deleted), failed \(failures.count): \(failures.first ?? "")")
        }
        refreshResidue()
    }

    private func restore(_ target: String) {
        run {
            try SystemOverwriteEngine.restore(path: target)
            return LilaCopy.localized("已还原并回读校验：\(target)", "Restored and read-back verified: \(target)")
        }
    }
}
