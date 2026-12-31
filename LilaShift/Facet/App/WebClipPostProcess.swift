// SPDX-License-Identifier: GPL-3.0-only
//
//  WebClipPostProcess.swift
//  Post-processing for WebClips created by Shortcuts (line H,
//  S-23): a clip whose Info.plist carries `ShortcutIdentifier`
//  opens through Shortcuts and shows its banner; removing that
//  key makes the clip launch directly. A clip can also be
//  marked as an App Clip by setting `IsAppClip`.
//
//  Write discipline: every clip's original Info.plist bytes are
//  backed up in the app sandbox before the first rewrite of
//  that clip, the rewrite is verified by reading the plist back
//  and checking the keys, and Restore writes the exact backed-up
//  bytes back through the same verified path. The WebClips
//  directory is reached through the existing access layer
//  (grants + granted read/write helpers), never a new bridge.
//  Facts follow the WebClip plist shape used by Samae
//  (GPL-3.0); this is LilaShift's own implementation. See
//  THIRD_PARTY_NOTICES.md.
//
import Foundation
import SwiftUI

struct WebClipInfo: Identifiable, Equatable, Sendable {
    var clipID: String
    var title: String
    var hasShortcutIdentifier: Bool
    var isAppClip: Bool
    var id: String { clipID }
}

enum WebClipPostProcess {
    static let webClipsPath = "/private/var/mobile/Library/WebClips"
    static let shortcutIdentifierKey = "ShortcutIdentifier"
    static let appClipKey = "IsAppClip"

    /// Pure transform of one clip's Info.plist bytes. Returns
    /// the new bytes plus what actually changed, so callers can
    /// skip no-op writes (and their backups) entirely.
    static func transformedInfoPlist(
        _ data: Data,
        removeShortcutIdentifier: Bool,
        convertToAppClip: Bool
    ) throws -> (data: Data, removedShortcut: Bool, markedAppClip: Bool) {
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard var root = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: &format) as? [String: Any]
        else { throw IconThemeError.io("WebClip Info.plist is not a dictionary plist") }
        var removed = false
        var marked = false
        if removeShortcutIdentifier, root[shortcutIdentifierKey] != nil {
            root.removeValue(forKey: shortcutIdentifierKey)
            removed = true
        }
        if convertToAppClip, (root[appClipKey] as? Bool) != true {
            root[appClipKey] = true
            marked = true
        }
        guard removed || marked else { return (data, false, false) }
        let out = try PropertyListSerialization.data(
            fromPropertyList: root, format: format, options: 0)
        return (out, removed, marked)
    }

    /// Reads the post-processing-relevant facts out of one
    /// clip's Info.plist bytes. Pure.
    static func inspect(infoPlist data: Data, clipID: String) -> WebClipInfo? {
        guard let root = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return WebClipInfo(
            clipID: clipID,
            title: (root["Title"] as? String) ?? clipID,
            hasShortcutIdentifier: root[shortcutIdentifierKey] != nil,
            isAppClip: (root[appClipKey] as? Bool) == true)
    }
}

/// File access for WebClip post-processing. The directory and
/// the device flag are injectable so tests can run against a
/// fixture folder; on device the writes go through the granted
/// helpers of the existing access layer.
final class WebClipPostProcessStore: @unchecked Sendable {
    static let shared = WebClipPostProcessStore()

    private let directory: URL
    private let backupDirectory: URL
    private let onDevice: Bool

    init(directory: URL = URL(fileURLWithPath: WebClipPostProcess.webClipsPath,
                              isDirectory: true),
         backupDirectory: URL = WebClipPostProcessStore.defaultBackupDirectory,
         onDevice: Bool = true) {
        self.directory = directory
        self.backupDirectory = backupDirectory
        self.onDevice = onDevice
    }

    static var defaultBackupDirectory: URL {
        (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("WebClipBackups", isDirectory: true)
    }

    func listClips() throws -> [WebClipInfo] {
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: directory.path)) ?? []
        var clips: [WebClipInfo] = []
        for name in names.sorted() where name.hasSuffix(".webclip") {
            let clipID = String(name.dropLast(".webclip".count))
            guard let data = try? readInfoPlist(clipID: clipID),
                  let info = WebClipPostProcess.inspect(infoPlist: data, clipID: clipID)
            else { continue }
            clips.append(info)
        }
        return clips
    }

    func hasBackup(clipID: String) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(clipID).path)
    }

    /// Applies the requested post-processing to one clip:
    /// backup (first time only) → write → read-back key check.
    /// A failed verification restores the original bytes.
    @discardableResult
    func apply(clipID: String, removeShortcutIdentifier: Bool,
               convertToAppClip: Bool) throws -> WebClipInfo {
        let original = try readInfoPlist(clipID: clipID)
        let transformed = try WebClipPostProcess.transformedInfoPlist(
            original, removeShortcutIdentifier: removeShortcutIdentifier,
            convertToAppClip: convertToAppClip)
        guard transformed.removedShortcut || transformed.markedAppClip else {
            guard let info = WebClipPostProcess.inspect(
                infoPlist: original, clipID: clipID) else {
                throw IconThemeError.io("WebClip Info.plist could not be parsed")
            }
            return info
        }
        let backup = backupURL(clipID)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.createDirectory(
                at: backup.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try original.write(to: backup, options: .atomic)
        }
        do {
            try writeInfoPlist(clipID: clipID, data: transformed.data)
            let back = try readInfoPlist(clipID: clipID)
            guard let info = WebClipPostProcess.inspect(infoPlist: back, clipID: clipID),
                  (!transformed.removedShortcut || !info.hasShortcutIdentifier),
                  (!transformed.markedAppClip || info.isAppClip)
            else {
                try? writeInfoPlist(clipID: clipID, data: original)
                throw IconThemeError.io(
                    "WebClip rewrite did not verify; the original was restored")
            }
            return info
        } catch let error as IconThemeError {
            throw error
        } catch {
            try? writeInfoPlist(clipID: clipID, data: original)
            throw error
        }
    }

    /// Writes the backed-up original Info.plist bytes back and
    /// verifies them byte-for-byte.
    func restore(clipID: String) throws {
        let backup = try Data(contentsOf: backupURL(clipID))
        try writeInfoPlist(clipID: clipID, data: backup)
        guard try readInfoPlist(clipID: clipID) == backup else {
            throw IconThemeError.io("WebClip restore did not verify")
        }
    }

    // MARK: - Plumbing

    private func infoPlistURL(clipID: String) -> URL {
        directory.appendingPathComponent(clipID + ".webclip", isDirectory: true)
            .appendingPathComponent("Info.plist")
    }

    private func backupURL(_ clipID: String) -> URL {
        backupDirectory.appendingPathComponent(clipID + ".plist")
    }

    private func readInfoPlist(clipID: String) throws -> Data {
        let url = infoPlistURL(clipID: clipID)
        if let data = try? Data(contentsOf: url) { return data }
        guard onDevice else { throw IconThemeError.io("WebClip Info.plist is missing") }
        try? Hotd0g.grant(WebClipPostProcess.webClipsPath)
        guard let data = try Hotd0g.readOptional(url.path) else {
            throw IconThemeError.io("WebClip Info.plist is missing")
        }
        return data
    }

    private func writeInfoPlist(clipID: String, data: Data) throws {
        let url = infoPlistURL(clipID: clipID)
        if (try? data.write(to: url, options: .atomic)) != nil,
           (try? Data(contentsOf: url)) == data { return }
        guard onDevice else { throw IconThemeError.io("WebClip write failed") }
        try? Hotd0g.grant(WebClipPostProcess.webClipsPath)
        try Hotd0g.write(url.path, data)
    }
}

struct WebClipPostProcessSection: View {
    @State private var clips: [WebClipInfo] = []
    @State private var busy = false
    @State private var status: String?

    private var store: WebClipPostProcessStore { .shared }
    private var actionable: [WebClipInfo] {
        clips.filter { $0.hasShortcutIdentifier || !$0.isAppClip }
    }

    var body: some View {
        Section {
            if actionable.isEmpty {
                Text(LilaCopy.localized(
                    "没有带快捷指令横幅的主屏幕快捷方式。",
                    "No Home Screen shortcuts carry a Shortcut banner."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(actionable) { clip in
                VStack(alignment: .leading, spacing: 6) {
                    Text(clip.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(clip.hasShortcutIdentifier
                         ? LilaCopy.localized("带快捷指令横幅", "Has the Shortcut banner")
                         : LilaCopy.localized("可转为 App Clip", "Can become an App Clip"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        if clip.hasShortcutIdentifier {
                            Button(LilaCopy.localized("去横幅", "Remove Banner")) {
                                Task { await apply(clip, remove: true, appClip: false) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(busy)
                        }
                        if !clip.isAppClip {
                            Button(LilaCopy.localized("转 App Clip", "Make App Clip")) {
                                Task { await apply(clip, remove: false, appClip: true) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(busy)
                        }
                        if store.hasBackup(clipID: clip.clipID) {
                            Button(LilaCopy.localized("还原", "Restore"), role: .destructive) {
                                Task { await restore(clip) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(busy)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            if let status {
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(LilaCopy.localized("快捷指令快捷方式后处理", "Shortcut-Created Clips"))
        } footer: {
            Text(LilaCopy.localized(
                "去掉 ShortcutIdentifier 后，快捷方式点开不再经过快捷指令、不再弹横幅；转 App Clip 会写入 IsAppClip。每个快捷方式首次改动前先备份原文件，可随时还原。",
                "Removing ShortcutIdentifier makes the shortcut open directly, without routing through Shortcuts or showing its banner; Make App Clip writes IsAppClip. Each clip's original file is backed up before its first change and can be restored."))
        }
        .task { await reload() }
    }

    private func reload() async {
        let outcome = await Task.detached(priority: .utility) {
            Result { try store.listClips() }
        }.value
        if case .success(let list) = outcome { clips = list }
    }

    private func apply(_ clip: WebClipInfo, remove: Bool, appClip: Bool) async {
        busy = true
        defer { busy = false }
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try store.apply(clipID: clip.clipID,
                                     removeShortcutIdentifier: remove,
                                     convertToAppClip: appClip) }
        }.value
        switch outcome {
        case .success:
            status = remove
                ? LilaCopy.localized("横幅已去除，刷新 SpringBoard 后生效。",
                                     "Banner removed. Refresh SpringBoard to apply.")
                : LilaCopy.localized("已转为 App Clip，刷新 SpringBoard 后生效。",
                                     "Converted to an App Clip. Refresh SpringBoard to apply.")
            await reload()
        case .failure(let error):
            status = error.localizedDescription
        }
    }

    private func restore(_ clip: WebClipInfo) async {
        busy = true
        defer { busy = false }
        let outcome = await Task.detached(priority: .userInitiated) {
            Result { try store.restore(clipID: clip.clipID) }
        }.value
        switch outcome {
        case .success:
            status = LilaCopy.localized("已还原该快捷方式的原文件。",
                                        "The clip's original file was restored.")
            await reload()
        case .failure(let error):
            status = error.localizedDescription
        }
    }
}
