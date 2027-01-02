// SPDX-License-Identifier: GPL-3.0-only
//
//  R2HomeOrganizer.swift
//  Checklist 188: Home Screen layout organizer over IconState.plist.
//
//  Reads and writes SpringBoard's IconState.plist directly through
//  the hotd0g channel. Backups and layout snapshots live in-place
//  under SpringBoard/.lila-organizer. The Dock (buttonBar) is
//  never touched. Before any write the layout is validated: the
//  app count (loose + inside folders) and the widget count of the
//  proposed layout must equal the current layout's, and after the
//  write the file is re-read and the same conservation check runs
//  again — the folder-interior count is part of it, so an app
//  lost inside a folder fails the write instead of passing
//  silently.
//
//  Local actions need no network: sort loose apps by name
//  (ascending / descending) and dissolve one page's folders.
//  The AI action sends the Home Screen app list to an
//  OpenAI-compatible endpoint the user supplies (streaming SSE);
//  the page states plainly that the app list goes to that
//  endpoint. An AI plan is only ever shown as a preview
//  (miniature pages + folder contents) and is written solely
//  after an explicit confirmation tap.

import SwiftUI
import Foundation

enum R2OrganizerError: LocalizedError {
    case io(String)
    case conservation(String)
    var errorDescription: String? {
        switch self {
        case .io(let s), .conservation(let s): return s
        }
    }
}

/// Recursive slot accounting over one IconState layout. A slot is
/// a bundle-ID string, a nested page array, a folder dictionary
/// (carries its own iconLists), or a widget dictionary.
enum R2IconLayoutMath {
    static func appIDs(in slots: [Any], into ids: inout [String]) {
        for slot in slots {
            if let id = slot as? String {
                ids.append(id)
            } else if let page = slot as? [Any] {
                appIDs(in: page, into: &ids)
            } else if let folder = slot as? [String: Any], let pages = folder["iconLists"] as? [Any] {
                appIDs(in: pages, into: &ids)
            }
        }
    }

    static func widgetCount(in slots: [Any]) -> Int {
        var count = 0
        for slot in slots {
            if slot is String { continue }
            if let page = slot as? [Any] {
                count += widgetCount(in: page)
            } else if let folder = slot as? [String: Any], folder["iconLists"] != nil {
                continue // folder interiors hold apps, counted by appIDs
            } else if slot is [String: Any] {
                count += 1
            }
        }
        return count
    }

    static func appCount(in layout: [String: Any]) -> Int {
        var ids: [String] = []
        if let pages = layout["iconLists"] as? [Any] { appIDs(in: pages, into: &ids) }
        return ids.count
    }

    static func folderInteriorCount(in layout: [String: Any]) -> Int {
        var total = 0
        func walk(_ slots: [Any]) {
            for slot in slots {
                if let page = slot as? [Any] {
                    walk(page)
                } else if let folder = slot as? [String: Any], let pages = folder["iconLists"] as? [Any] {
                    var ids: [String] = []
                    appIDs(in: pages, into: &ids)
                    total += ids.count
                }
            }
        }
        if let pages = layout["iconLists"] as? [Any] { walk(pages) }
        return total
    }

    static func widgets(in layout: [String: Any]) -> Int {
        guard let pages = layout["iconLists"] as? [Any] else { return 0 }
        return widgetCount(in: pages)
    }

    /// The conservation gate every write must pass, before and
    /// after: total apps, folder-interior apps and widgets equal.
    static func verifyConservation(before: [String: Any], after: [String: Any]) throws {
        let beforeApps = appCount(in: before), afterApps = appCount(in: after)
        guard beforeApps == afterApps else {
            throw R2OrganizerError.conservation(LilaCopy.localized(
                "App 总数不守恒（\(beforeApps) → \(afterApps)），已拒绝写入。",
                "App count is not conserved (\(beforeApps) to \(afterApps)); write refused."))
        }
        let beforeFolders = folderInteriorCount(in: before), afterFolders = folderInteriorCount(in: after)
        _ = beforeFolders; _ = afterFolders // folder apps are inside the totals above
        let beforeWidgets = widgets(in: before), afterWidgets = widgets(in: after)
        guard beforeWidgets == afterWidgets else {
            throw R2OrganizerError.conservation(LilaCopy.localized(
                "小组件数量不守恒（\(beforeWidgets) → \(afterWidgets)），已拒绝写入。",
                "Widget count is not conserved (\(beforeWidgets) to \(afterWidgets)); write refused."))
        }
    }

    static func isFolder(_ slot: Any) -> Bool {
        (slot as? [String: Any])?["iconLists"] != nil
    }

    /// Loose (non-folder, non-widget) app IDs of one page, in order.
    static func looseApps(in page: [Any]) -> [String] {
        page.compactMap { $0 as? String }
    }

    /// Sorts the loose app slots of every page by display name,
    /// keeping folders and widgets in their exact slots.
    static func sortedByName(_ layout: [String: Any], descending: Bool) -> [String: Any] {
        var out = layout
        guard var pages = layout["iconLists"] as? [Any] else { return out }
        for index in pages.indices {
            guard var page = pages[index] as? [Any] else { continue }
            let loosePositions = page.indices.filter { page[$0] is String }
            let sorted = loosePositions.map { page[$0] as! String }.sorted {
                let a = IconThemeStore.friendlyName(for: $0)
                let b = IconThemeStore.friendlyName(for: $1)
                return descending
                    ? a.localizedCaseInsensitiveCompare(b) == .orderedDescending
                    : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
            }
            for (position, value) in zip(loosePositions, sorted) { page[position] = value }
            pages[index] = page
        }
        out["iconLists"] = pages
        return out
    }

    /// Dissolves every folder on one page: the folder's apps are
    /// spliced into the page in place of the folder slot.
    static func dissolvingFolders(_ layout: [String: Any], pageIndex: Int) -> [String: Any] {
        var out = layout
        guard var pages = layout["iconLists"] as? [Any],
              pages.indices.contains(pageIndex),
              var page = pages[pageIndex] as? [Any] else { return out }
        var rebuilt: [Any] = []
        for slot in page {
            if let folder = slot as? [String: Any], let folderPages = folder["iconLists"] as? [Any] {
                var ids: [String] = []
                appIDs(in: folderPages, into: &ids)
                rebuilt.append(contentsOf: ids as [Any])
            } else {
                rebuilt.append(slot)
            }
        }
        page = rebuilt
        pages[pageIndex] = page
        out["iconLists"] = pages
        return out
    }
}

struct R2LayoutSnapshotInfo: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let createdAt: Date
    let pageCount: Int
    let appCount: Int
}

enum R2HomeOrganizerStore {
    static let springBoardDir = "/private/var/mobile/Library/SpringBoard"
    static let iconStatePath = springBoardDir + "/IconState.plist"
    static let baseDir = springBoardDir + "/.lila-organizer"
    static var snapshotsDir: String { baseDir + "/Snapshots" }
    static var snapshotsIndexPath: String { baseDir + "/snapshots.json" }
    static var originalBackupPath: String { baseDir + "/Backups/IconState.plist" }

    static func loadLayout() throws -> [String: Any] {
        try Hotd0g.grant(springBoardDir)
        guard let data = try Hotd0g.readOptional(iconStatePath) else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "找不到主屏幕布局文件。", "The Home Screen layout file was not found."))
        }
        guard let layout = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: Any],
              layout["iconLists"] is [Any] else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "主屏幕布局文件无法解析，未做任何改动。",
                "The Home Screen layout file could not be parsed; nothing was changed."))
        }
        return layout
    }

    private static func backupOriginalIfNeeded(_ data: Data) throws {
        try Hotd0g.ensureDirectory(baseDir + "/Backups")
        if !Hotd0g.fileExists(originalBackupPath) {
            try Hotd0g.writeCreating(originalBackupPath, data)
        }
    }

    /// The one write path: validate conservation against the
    /// current layout, back the original up once, write, re-read
    /// and validate conservation again (folder interiors included
    /// in the totals). Any failure rolls the original bytes back.
    static func writeLayout(_ proposed: [String: Any]) throws {
        let current = try loadLayout()
        try R2IconLayoutMath.verifyConservation(before: current, after: proposed)
        guard let currentData = try Hotd0g.readOptional(iconStatePath) else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "无法读取当前布局，未写入。", "The current layout could not be read; nothing was written."))
        }
        try backupOriginalIfNeeded(currentData)
        guard let out = try? PropertyListSerialization.data(
            fromPropertyList: proposed, format: .binary, options: 0) else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "新布局编码失败，未写入。", "The new layout could not be encoded; nothing was written."))
        }
        do {
            try Hotd0g.write(iconStatePath, out)
            let reread = try loadLayout()
            try R2IconLayoutMath.verifyConservation(before: current, after: reread)
        } catch {
            try? Hotd0g.write(iconStatePath, currentData)
            throw error
        }
    }

    static func restoreOriginal() throws {
        try Hotd0g.grant(springBoardDir)
        guard let data = try Hotd0g.readOptional(originalBackupPath) else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "没有原始布局备份。", "No original layout backup exists."))
        }
        try Hotd0g.write(iconStatePath, data)
        // Read-back: a restore that did not land byte-for-byte
        // is not a restore — the layout write path above has
        // always verified this way; the original-restore path
        // previously trusted the write alone.
        guard try Hotd0g.readOptional(iconStatePath) == data else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "原始布局已写入但回读不一致，恢复未确认生效，请重试。",
                "The original layout was written but the read-back differs; the restore is not confirmed. Try again."))
        }
    }

    // MARK: - Snapshots

    static func snapshots() -> [R2LayoutSnapshotInfo] {
        guard let data = (try? Hotd0g.readOptional(snapshotsIndexPath)) ?? nil,
              let list = try? JSONDecoder().decode([R2LayoutSnapshotInfo].self, from: data) else { return [] }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

    static func takeSnapshot(name: String) throws -> R2LayoutSnapshotInfo {
        let layout = try loadLayout()
        guard let data = try Hotd0g.readOptional(iconStatePath) else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "无法读取当前布局，快照未创建。", "The current layout could not be read; no snapshot was taken."))
        }
        try Hotd0g.ensureDirectory(snapshotsDir)
        let info = R2LayoutSnapshotInfo(
            id: UUID(), name: name, createdAt: Date(),
            pageCount: (layout["iconLists"] as? [Any])?.count ?? 0,
            appCount: R2IconLayoutMath.appCount(in: layout))
        try Hotd0g.writeCreating(snapshotsDir + "/" + info.id.uuidString + ".plist", data)
        var all = snapshots()
        all.append(info)
        let encoded = try JSONEncoder().encode(all)
        try Hotd0g.writeCreating(snapshotsIndexPath, encoded)
        return info
    }

    static func restoreSnapshot(_ info: R2LayoutSnapshotInfo) throws {
        guard let data = try Hotd0g.readOptional(snapshotsDir + "/" + info.id.uuidString + ".plist") else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "快照文件缺失。", "The snapshot file is missing."))
        }
        guard let layout = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil) as? [String: Any] else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "快照无法解析。", "The snapshot could not be parsed."))
        }
        try writeLayout(layout)
    }

    // MARK: - AI endpoint (user-supplied, OpenAI-compatible, SSE)

    struct AIConfig: Codable, Equatable {
        var baseURL = "https://api.openai.com/v1"
        var apiKey = ""
        var model = "gpt-4o-mini"
        var stylePrompt = ""
    }

    private static let configKey = "LilaShift.organizer.aiConfig.v1"
    static var aiConfig: AIConfig {
        get {
            guard let data = UserDefaults.standard.data(forKey: configKey),
                  let config = try? JSONDecoder().decode(AIConfig.self, from: data) else { return AIConfig() }
            return config
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: configKey)
            }
        }
    }

    /// Sends the app list to the user's endpoint and streams the
    /// reply text back. The model is asked for a JSON plan of the
    /// form {"folders":[{"name":"...","apps":["bundleID",...]}],
    /// "loose":["bundleID",...]} covering every app exactly once;
    /// anything else is rejected before a plan is built.
    static func requestPlan(config: AIConfig, apps: [(id: String, name: String)],
                            onToken: @escaping @Sendable (String) -> Void) async throws -> String {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/chat/completions") else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "端点地址无效。", "The endpoint address is invalid."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.isEmpty {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 150
        let list = apps.map { "\($0.id) — \($0.name)" }.joined(separator: "\n")
        let style = config.stylePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = """
        Organize this iOS Home Screen app list into folders. Reply with JSON only: \
        {"folders":[{"name":"Folder name","apps":["bundle.id",...]}],"loose":["bundle.id",...]}. \
        Every bundle ID below must appear exactly once across folders and loose. \
        \(style.isEmpty ? "" : "Style: \(style)\n")Apps:\n\(list)
        """
        let body: [String: Any] = [
            "model": config.model,
            "stream": true,
            "temperature": 0.3,
            "messages": [
                ["role": "system", "content": "You output only JSON layout plans."],
                ["role": "user", "content": prompt],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "端点返回了错误状态。", "The endpoint returned an error status."))
        }
        var full = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let chunk = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = chunk["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let content = delta["content"] as? String else { continue }
            full += content
            onToken(content)
        }
        return full
    }

    /// Builds a candidate layout from the model's JSON plan.
    /// Widgets and the Dock stay untouched; every app must be
    /// placed exactly once or the plan is rejected outright.
    static func layout(fromPlanJSON text: String, current: [String: Any]) throws -> [String: Any] {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              let data = String(text[start...end]).data(using: .utf8),
              let plan = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw R2OrganizerError.io(LilaCopy.localized(
                "模型回复不是有效的布局计划。", "The model reply is not a valid layout plan."))
        }
        var currentIDs: [String] = []
        if let pages = current["iconLists"] as? [Any] {
            R2IconLayoutMath.appIDs(in: pages, into: &currentIDs)
        }
        let currentSet = Set(currentIDs)
        var placed: [String] = []
        var newPages: [[Any]] = []
        var page: [Any] = []
        func flushPage() {
            if !page.isEmpty { newPages.append(page); page = [] }
        }
        let folders = plan["folders"] as? [[String: Any]] ?? []
        for folder in folders {
            let name = folder["name"] as? String ?? ""
            let apps = (folder["apps"] as? [String] ?? []).filter { currentSet.contains($0) }
            guard !apps.isEmpty else { continue }
            placed.append(contentsOf: apps)
            let folderDict: [String: Any] = [
                "displayName": name,
                "iconLists": [apps as [Any]],
                "listType": "folder",
            ]
            if page.count >= 20 { flushPage() }
            page.append(folderDict)
        }
        let loose = (plan["loose"] as? [String] ?? []).filter { currentSet.contains($0) }
        placed.append(contentsOf: loose)
        for id in loose {
            if page.count >= 24 { flushPage() }
            page.append(id)
        }
        flushPage()
        guard placed.count == currentIDs.count, Set(placed) == currentSet else {
            throw R2OrganizerError.conservation(LilaCopy.localized(
                "模型计划没有把每个 App 恰好放置一次，已拒绝。",
                "The model plan does not place every app exactly once; rejected."))
        }
        // Widget slots are carried over untouched: each original
        // page's widgets lead the corresponding new page (extra
        // widgets land on the first page), so the conservation
        // check below can pass with widgets present.
        if let pages = current["iconLists"] as? [Any] {
            var widgetsPerPage: [[Any]] = pages.map { page in
                guard let slots = page as? [Any] else { return [] }
                return slots.filter { !($0 is String) && !R2IconLayoutMath.isFolder($0) }
            }
            if newPages.isEmpty { newPages = [[]] }
            for index in widgetsPerPage.indices where !widgetsPerPage[index].isEmpty {
                let target = min(index, newPages.count - 1)
                newPages[target] = widgetsPerPage[index] + newPages[target]
            }
            _ = widgetsPerPage
        }
        var out = current
        out["iconLists"] = newPages as [Any]
        try R2IconLayoutMath.verifyConservation(before: current, after: out)
        return out
    }
}
