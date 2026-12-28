// SPDX-License-Identifier: GPL-3.0-only
//
//  R2ScreenTime.swift
//  Checklist 184: disable Screen Time by neutralizing its agent.
//
//  Mechanism: both ScreenTimeAgent preference files are moved
//  aside to a sibling `.bak` (with a second safety copy in this
//  app's Documents), so the agent cannot load its preferences on
//  the next boot and stays inactive. Restore puts the `.bak`
//  bytes back (falling back to the Documents copy). The state
//  shown on the page is read back from disk: disabled means at
//  least one agent file is currently moved aside.

import Combine
import SwiftUI
import Foundation

enum R2ScreenTimeStore {
    static let paths = [
        "/private/var/mobile/Library/Preferences/ScreenTimeAgent.plist",
        "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist",
    ]
    private static let libraryRoot = "/private/var/mobile/Library"

    static func bakPath(for path: String) -> String { path + ".bak" }

    private static var backupDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift/SystemActionsBackup", isDirectory: true)
    }
    private static func backupURL(_ name: String) -> URL { backupDir.appendingPathComponent(name) }
    private static func absentMarkerURL(_ name: String) -> URL {
        backupDir.appendingPathComponent(name + ".was-absent")
    }

    /// Disabled when any agent plist is currently moved aside.
    static var isDisabled: Bool {
        paths.contains { path in
            Hotd0g.fileExists(bakPath(for: path)) && !Hotd0g.fileExists(path)
        }
    }

    private static func backupOnce(path: String, name: String) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: backupURL(name).path),
              !fm.fileExists(atPath: absentMarkerURL(name).path) else { return }
        try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        if let data = (try? Hotd0g.readOptional(path)) ?? nil {
            try? data.write(to: backupURL(name))
        } else {
            try? Data().write(to: absentMarkerURL(name))
        }
    }

    /// Moves every present agent plist aside. Succeeds when at
    /// least one file was moved or both were already moved/absent;
    /// throws only when a present file could not be moved at all.
    static func disable() throws {
        try Hotd0g.grant(libraryRoot)
        var anyMoved = false
        var anyPresent = false
        var lastError: Error?
        for path in paths {
            let name = (path as NSString).lastPathComponent
            backupOnce(path: path, name: name)
            let bak = bakPath(for: path)
            guard Hotd0g.fileExists(path) else {
                if Hotd0g.fileExists(bak) { anyMoved = true }
                continue
            }
            anyPresent = true
            do {
                guard let data = try Hotd0g.readOptional(path) else {
                    throw Hotd0gError.io(LilaCopy.localized(
                        "无法读取 \(name)。", "Could not read \(name)."))
                }
                try Hotd0g.writeCreating(bak, data)
                try Hotd0g.remove(path)
                guard Hotd0g.fileExists(bak), !Hotd0g.fileExists(path) else {
                    throw Hotd0gError.io(LilaCopy.localized(
                        "移动 \(name) 后校验失败。", "Verification failed after moving \(name)."))
                }
                anyMoved = true
            } catch {
                lastError = error
            }
        }
        if !anyPresent || anyMoved { return }
        if let lastError { throw lastError }
        throw Hotd0gError.io(LilaCopy.localized(
            "停用失败，文件未能移动。", "Disable failed; no file could be moved."))
    }

    /// Puts both agent plists back, preferring the in-place `.bak`,
    /// falling back to the Documents safety copy. Each file's
    /// write is verified by a byte read-back before its backup
    /// is consumed. ANY file's failure is reported by name: the
    /// old version collected per-file errors but threw only when
    /// nothing at all was restored, so one file could stay
    /// disabled while the caller reported success — and nothing
    /// ever compared the written bytes (audit P2-9).
    static func restore() throws {
        try Hotd0g.grant(libraryRoot)
        var failures: [String] = []
        for path in paths {
            let name = (path as NSString).lastPathComponent
            let bak = bakPath(for: path)
            do {
                if let data = try Hotd0g.readOptional(bak) {
                    try Hotd0g.writeCreating(path, data)
                    guard let back = try Hotd0g.readOptional(path), back == data else {
                        throw Hotd0gError.io(LilaCopy.localized(
                            "写回 \(name) 后回读校验不一致。", "Read-back mismatch after writing back \(name)."))
                    }
                    try Hotd0g.remove(bak)
                    try? FileManager.default.removeItem(at: backupURL(name))
                    try? FileManager.default.removeItem(at: absentMarkerURL(name))
                    continue
                }
                if FileManager.default.fileExists(atPath: absentMarkerURL(name).path) {
                    try? FileManager.default.removeItem(at: absentMarkerURL(name))
                    continue
                }
                if let data = try? Data(contentsOf: backupURL(name)) {
                    try Hotd0g.writeCreating(path, data)
                    guard let back = try Hotd0g.readOptional(path), back == data else {
                        throw Hotd0gError.io(LilaCopy.localized(
                            "写回 \(name) 后回读校验不一致。", "Read-back mismatch after writing back \(name)."))
                    }
                    try FileManager.default.removeItem(at: backupURL(name))
                }
                // Nothing recorded for this file: it was never
                // moved aside, so there is nothing to restore and
                // nothing that failed.
            } catch {
                failures.append(name)
            }
        }
        if !failures.isEmpty {
            throw Hotd0gError.io(LilaCopy.localized(
                "以下文件恢复失败：\(failures.joined(separator: "、"))。其余文件已按备份写回并逐个回读校验。",
                "These files failed to restore: \(failures.joined(separator: ", ")). The rest were written back and verified by read-back."))
        }
        guard !isDisabled else {
            throw Hotd0gError.io(LilaCopy.localized(
                "恢复后回读仍显示停用状态。", "Read-back still shows the disabled state after restore."))
        }
    }
}

@MainActor
final class R2ScreenTimeModel: ObservableObject {
    @Published var disabled = false
    @Published var busy = false
    @Published var status: String?

    func load() {
        disabled = R2ScreenTimeStore.isDisabled
    }

    func setDisabled(_ value: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("屏幕使用时间", "Screen Time"), seconds: 30) {
                if value { try R2ScreenTimeStore.disable() } else { try R2ScreenTimeStore.restore() }
                return R2ScreenTimeStore.isDisabled
            }
            busy = false
            switch result {
            case .success(let state):
                disabled = state
                status = LilaCopy.localized("已按回读结果更新，重启后完全生效。",
                                             "Updated and read back. Fully effective after a restart.")
            case .failure(let error):
                status = error.localizedDescription
                load()
            }
        }
    }
}

struct R2ScreenTimeView: View {
    @StateObject private var model = R2ScreenTimeModel()

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Toggle(isOn: Binding(
                    get: { model.disabled },
                    set: { model.setDisabled($0) }
                )) {
                    Text(LilaCopy.localized("停用屏幕使用时间", "Disable Screen Time"))
                }
                .disabled(model.busy)
            } footer: {
                Text(LilaCopy.localized(
                    "把屏幕使用时间代理的偏好文件移开备份，代理下次启动时无法加载偏好、保持停用；恢复时原样放回。状态以磁盘回读为准。",
                    "Moves the Screen Time agent preference files aside into a backup, so the agent cannot load its preferences on the next boot and stays inactive. Restore puts them back unchanged. State is read back from disk."))
            }
        }
        .navigationTitle(LilaCopy.localized("屏幕使用时间", "Screen Time"))
        .task { model.load() }
        .overlay { if model.busy { ProgressView() } }
    }
}
