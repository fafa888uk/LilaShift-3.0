// SPDX-License-Identifier: GPL-3.0-only
//
//  FolderAnalysis.swift
//  文件夹深度分析 (2-36): one folder, measured recursively —
//  total size, file/folder counts, and a Top 100 largest
//  files ranking on its own page.
//
//  Design reference: Erosion-CN by Kianuni (GPL-3.0), whose
//  FolderAnalysisSheet presents exactly this shape (recursive
//  statistics + a Top 100 largest-files ranking) as a
//  standalone analysis sheet. No upstream code is copied; the
//  bounded walk below is LilaShift's own, reusing the same
//  honesty rules as `W6FileBrowser.measureDirectory`
//  (symlinks never followed, a file cap that reports
//  `truncated` instead of presenting a lower bound as a
//  complete total).
//
//  Relationship to the browser's Largest list: the file
//  browser shows the largest files of the folder currently on
//  screen; this page is the standalone analysis form — pick
//  any root or app container, get the full recursive totals
//  plus the Top 100 ranking in one place.

import Foundation
import SwiftUI

/// The result of one folder analysis.
struct FolderAnalysisReport: Equatable, Sendable {
    struct LargestFile: Identifiable, Equatable, Sendable {
        /// Path relative to the analyzed root.
        let relativePath: String
        let byteCount: Int64
        var id: String { relativePath }
    }

    let totalBytes: Int64
    let fileCount: Int
    let folderCount: Int
    /// Largest files first, at most `FolderAnalysis.topLimit`.
    let largest: [LargestFile]
    /// The walk hit the file cap: totals are a lower bound.
    let truncated: Bool
    /// The root could not be opened at all.
    let reachable: Bool
    /// Totals came from the leased measurement fallback; the
    /// largest-file list is unavailable on that route and is
    /// empty rather than fabricated.
    let usedLeaseFallback: Bool
}

enum FolderAnalysis {
    /// Ranking size: Top 100 largest files.
    static let topLimit = 100
    /// Walk cap, matching the browser's measurement bound.
    static let maximumFiles = 100_000

    static func analyze(root: URL) -> FolderAnalysisReport {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey,
                                      .isSymbolicLinkKey, .fileSizeKey]
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              let enumerator = FileManager.default.enumerator(
                  at: root, includingPropertiesForKeys: keys,
                  options: [.skipsHiddenFiles], errorHandler: nil) else {
            // Not directly readable: totals via the leased
            // measurement, with the ranking honestly absent.
            if let leased = GXCustomizationAccess.leasedDirectoryMeasurement(
                atPath: root.path, maximumFiles: maximumFiles) {
                return FolderAnalysisReport(
                    totalBytes: leased["byteCount"]?.int64Value ?? 0,
                    fileCount: leased["fileCount"]?.intValue ?? 0,
                    folderCount: 0,
                    largest: [],
                    truncated: leased["truncated"]?.boolValue ?? false,
                    reachable: true,
                    usedLeaseFallback: true)
            }
            return FolderAnalysisReport(totalBytes: 0, fileCount: 0, folderCount: 0,
                                        largest: [], truncated: false,
                                        reachable: false, usedLeaseFallback: false)
        }
        var total: Int64 = 0
        var files = 0
        var folders = 0
        var truncated = false
        var largest: [FolderAnalysisReport.LargestFile] = []
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { continue }
            if values.isDirectory == true {
                folders += 1
                continue
            }
            guard values.isRegularFile == true else { continue }
            files += 1
            let size = Int64(values.fileSize ?? 0)
            total += size
            let relative = String(fileURL.path.dropFirst(root.path.count + 1))
            largest.append(.init(relativePath: relative, byteCount: size))
            if largest.count > topLimit * 4 {
                largest.sort { $0.byteCount > $1.byteCount }
                largest = Array(largest.prefix(topLimit))
            }
            if files >= maximumFiles {
                truncated = true
                break
            }
        }
        largest.sort { $0.byteCount > $1.byteCount }
        return FolderAnalysisReport(
            totalBytes: total, fileCount: files, folderCount: folders,
            largest: Array(largest.prefix(topLimit)),
            truncated: truncated, reachable: true, usedLeaseFallback: false)
    }
}

/// The standalone folder-analysis page: pick a browser root
/// or an app container, run the recursive analysis, and read
/// the totals plus the Top 100 ranking.
struct FolderAnalysisView: View {
    @State private var roots: [W6BrowserRoot] = []
    @State private var apps: [W6CrossAppTarget] = []
    @State private var selectedID: String?
    @State private var report: FolderAnalysisReport?
    @State private var isWorking = false

    private var selectedRoot: URL? {
        if let selectedID,
           let root = roots.first(where: { $0.id == selectedID }) {
            return root.url
        }
        if let selectedID,
           let app = apps.first(where: { $0.bundleID == selectedID }) {
            return app.containerURL
        }
        return roots.first?.url
    }

    var body: some View {
        List {
            Section {
                Picker(L("Folders"), selection: $selectedID) {
                    ForEach(roots) { root in
                        Text(root.title).tag(String?.some(root.id))
                    }
                    ForEach(apps) { app in
                        Text(app.name).tag(String?.some(app.bundleID))
                    }
                }
                Button(L("Analyze folder")) { analyze() }
                    .disabled(isWorking || selectedRoot == nil)
                if isWorking { ProgressView() }
            }
            if let report {
                Section {
                    if !report.reachable {
                        Text(L("Cannot open this container"))
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        LabeledContent(L("Total size"),
                                       value: CacheCleanSections.byteText(report.totalBytes))
                        LabeledContent(L("Files"),
                                       value: "\(report.fileCount)")
                        LabeledContent(L("Folders"),
                                       value: "\(report.folderCount)")
                        if report.truncated {
                            Text(L("The walk hit the file cap; totals are a lower bound."))
                                .font(.caption).foregroundStyle(.orange)
                        }
                        if report.usedLeaseFallback {
                            Text(L("Totals were measured through the access channel; the largest-file list is not available on this route."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(L("Folder Analysis"))
                }
                if !report.largest.isEmpty {
                    Section {
                        ForEach(report.largest) { file in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.relativePath)
                                    .font(.caption).lineLimit(2)
                                Text(CacheCleanSections.byteText(file.byteCount))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 1)
                        }
                    } header: {
                        Text(L("Top 100 largest files"))
                    }
                }
            }
        }
        .navigationTitle(L("Folder Analysis"))
        .task {
            roots = W6FileBrowser.roots()
            if selectedID == nil { selectedID = roots.first?.id }
            apps = await Task.detached(priority: .userInitiated) {
                W6CrossAppBrowser.installedApps()
            }.value
        }
    }

    private func analyze() {
        guard let root = selectedRoot else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let result = FolderAnalysis.analyze(root: root)
            await MainActor.run {
                report = result
                isWorking = false
            }
        }
    }
}
