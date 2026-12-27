// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// 远程资源中心：展示可远程更新的资源清单与本地同步状态，
/// 支持刷新、全部增量更新、单项回滚与恢复默认。
struct OTAResourceCenterView: View {
    @ObservedObject private var center = OTAUpdateCenter.shared

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// 索引与记录中的时间为 ISO8601 字符串，解析后按本地格式展示，解析失败时原样显示。
    private static func displayDateTime(_ isoString: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: isoString) else { return isoString }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        List {
            LiveSections()
            actionsSection
            resourcesSection
            historySection
        }
        .navigationTitle(L("远程资源中心"))
        .task { await center.refreshResources() }
    }

    // MARK: - 操作

    private var actionsSection: some View {
        let refreshTitle: String = LilaCopy.localized("刷新资源清单", "Refresh Resource List")
        let updateAllTitle: String = LilaCopy.localized("全部更新", "Update All")
        let updateAllLabel: String = LilaCopy.localized("更新全部可更新资源", "Update all updatable resources")
        let note: String = LilaCopy.localized("增量更新按文件哈希比对，只下载发生变化的资源项，未变化的资源不会重复下载。", "Incremental updates compare file hashes and download only changed resources.")
        let header: String = LilaCopy.localized("操作", "Actions")
        return Section {
            Button {
                Task { await center.refreshResources() }
            } label: {
                Label(refreshTitle, systemImage: "arrow.clockwise")
            }
            .accessibilityLabel(refreshTitle)

            Button {
                Task { await center.syncResources() }
            } label: {
                Label(updateAllTitle, systemImage: "arrow.down.to.line")
            }
            .accessibilityLabel(updateAllLabel)

            Text(note)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text(header)
        }
    }

    // MARK: - 资源列表

    private var resourcesSection: some View {
        let header: String = LilaCopy.localized("资源", "Resources")
        return Section {
            if let resources = center.resourceIndex?.resources, !resources.isEmpty {
                ForEach(Array(resources.enumerated()), id: \.offset) { _, entry in
                    resourceRow(entry)
                }
            } else {
                emptyResourcesView
            }
        } header: {
            Text(header)
        }
    }

    private var emptyResourcesView: some View {
        let message: String = LilaCopy.localized("暂无数据，下拉或点刷新获取最新资源清单。", "No data yet. Pull or tap Refresh to load the latest resource list.")
        let refreshTitle: String = LilaCopy.localized("刷新", "Refresh")
        let refreshLabel: String = LilaCopy.localized("刷新资源清单", "Refresh Resource List")
        let emptyLabel: String = LilaCopy.localized("暂无资源数据", "No resource data")
        return VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .foregroundStyle(.secondary)
            Button(refreshTitle) {
                Task { await center.refreshResources() }
            }
            .accessibilityLabel(refreshLabel)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(emptyLabel)
    }

    private func resourceRow(_ entry: OTAResourceEntry) -> some View {
        let record: OTAResourceSyncRecord? = center.resourceRecords[entry.id]
        let status: String = statusText(for: entry, record: record)
        let tint: Color = statusTint(for: entry, record: record)
        let versionLine: String = versionLine(entry: entry, record: record)
        let sizeLine: String = sizeLine(entry: entry)
        let rowLabel: String = resourceRowLabel(entry: entry, status: status)
        return VStack(alignment: .leading, spacing: 6) {
            resourceHeader(entry: entry, status: status, tint: tint)
            Text(versionLine)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(sizeLine)
                .font(.caption)
                .foregroundStyle(.secondary)
            resourceActions(entry: entry, hasRecord: record != nil)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(rowLabel)
    }

    private func resourceHeader(entry: OTAResourceEntry, status: String, tint: Color) -> some View {
        let categoryName: String = entry.category.displayName
        let entryID: String = entry.id
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(categoryName)
                    .font(.subheadline.weight(.semibold))
                Text(entryID)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            GlassStatusBadge(text: status, tint: tint)
        }
    }

    private func resourceActions(entry: OTAResourceEntry, hasRecord: Bool) -> some View {
        let rollbackTitle: String = LilaCopy.localized("回滚", "Roll Back")
        let restoreTitle: String = LilaCopy.localized("恢复默认", "Restore Default")
        let rollbackLabel: String = rollbackLabel(entryID: entry.id)
        let restoreLabel: String = restoreLabel(entryID: entry.id)
        return HStack(spacing: 16) {
            Button(rollbackTitle) {
                Task { await center.rollbackResource(entry) }
            }
            .disabled(!hasRecord)
            .accessibilityLabel(rollbackLabel)

            Button(restoreTitle) {
                Task { await center.restoreDefaultResource(entry) }
            }
            .accessibilityLabel(restoreLabel)
        }
        .font(.subheadline.weight(.semibold))
    }

    // MARK: - 资源行文案（先拼成显式 String，避免在 ViewBuilder 里做多段拼接推断）

    private func versionLine(entry: OTAResourceEntry, record: OTAResourceSyncRecord?) -> String {
        let localPrefix: String = LilaCopy.localized("本地版本：", "Local: ")
        let localVersion: String
        if let record {
            localVersion = String(record.version)
        } else {
            localVersion = LilaCopy.localized("未安装", "Not installed")
        }
        let remotePrefix: String = LilaCopy.localized(" · 远程版本：", " · Remote: ")
        let remoteVersion: String = String(entry.version)
        return "\(localPrefix)\(localVersion)\(remotePrefix)\(remoteVersion)"
    }

    private func sizeLine(entry: OTAResourceEntry) -> String {
        let sizePrefix: String = LilaCopy.localized("大小：", "Size: ")
        let size: String = Self.formatBytes(entry.fileSize)
        let updatedPrefix: String = LilaCopy.localized(" · 更新时间：", " · Updated: ")
        let updatedAt: String = Self.displayDateTime(entry.updatedAt)
        return "\(sizePrefix)\(size)\(updatedPrefix)\(updatedAt)"
    }

    private func rollbackLabel(entryID: String) -> String {
        let prefix: String = LilaCopy.localized("回滚资源 ", "Roll back resource ")
        let suffix: String = LilaCopy.localized(" 到上一版本", " to the previous version")
        return "\(prefix)\(entryID)\(suffix)"
    }

    private func restoreLabel(entryID: String) -> String {
        let prefix: String = LilaCopy.localized("把资源 ", "Restore resource ")
        let suffix: String = LilaCopy.localized(" 恢复为默认版本", " to the default version")
        return "\(prefix)\(entryID)\(suffix)"
    }

    private func resourceRowLabel(entry: OTAResourceEntry, status: String) -> String {
        let prefix: String = LilaCopy.localized("资源 ", "Resource ")
        let categoryName: String = entry.category.displayName
        let idPrefix: String = LilaCopy.localized("，标识 ", ", ID ")
        let separator: String = LilaCopy.localized("，", ", ")
        return "\(prefix)\(categoryName)\(idPrefix)\(entry.id)\(separator)\(status)"
    }

    /// 资源同步状态文案：未安装 / 已是最新 / 可更新。
    private func statusText(for entry: OTAResourceEntry, record: OTAResourceSyncRecord?) -> String {
        guard let record else { return LilaCopy.localized("未安装", "Not installed") }
        return record.version == entry.version ? LilaCopy.localized("已是最新", "Up to date") : LilaCopy.localized("可更新", "Update available")
    }

    private func statusTint(for entry: OTAResourceEntry, record: OTAResourceSyncRecord?) -> Color {
        guard record != nil else { return .secondary }
        return record?.version == entry.version ? GlassTokens.successColor : GlassTokens.warningColor
    }

    // MARK: - 更新记录

    private var historySection: some View {
        let header: String = LilaCopy.localized("更新记录", "Update History")
        return Section {
            if center.resourceHistory.isEmpty {
                emptyHistoryView
            } else {
                ForEach(Array(center.resourceHistory.enumerated()), id: \.offset) { _, record in
                    historyRow(record)
                }
            }
        } header: {
            Text(header)
        }
    }

    private var emptyHistoryView: some View {
        let message: String = LilaCopy.localized("暂无更新记录", "No update history")
        let label: String = LilaCopy.localized("暂无资源更新记录", "No resource update history")
        return Text(message)
            .foregroundStyle(.secondary)
            .accessibilityLabel(label)
    }

    private func historyRow(_ record: OTAResourceSyncRecord) -> some View {
        let recordID: String = record.id
        let detailLine: String = historyDetailLine(record)
        let rowLabel: String = historyRowLabel(record)
        return VStack(alignment: .leading, spacing: 2) {
            Text(recordID)
                .font(.subheadline.weight(.semibold))
            Text(detailLine)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowLabel)
    }

    private func historyDetailLine(_ record: OTAResourceSyncRecord) -> String {
        let versionPrefix: String = LilaCopy.localized("版本 ", "Version ")
        let version: String = String(record.version)
        let appliedAt: String = Self.displayDateTime(record.appliedAt)
        return "\(versionPrefix)\(version) · \(appliedAt)"
    }

    private func historyRowLabel(_ record: OTAResourceSyncRecord) -> String {
        let prefix: String = LilaCopy.localized("资源 ", "Resource ")
        let versionPrefix: String = LilaCopy.localized("，版本 ", ", version ")
        let version: String = String(record.version)
        let appliedPrefix: String = LilaCopy.localized("，应用时间 ", ", applied ")
        let appliedAt: String = Self.displayDateTime(record.appliedAt)
        return "\(prefix)\(record.id)\(versionPrefix)\(version)\(appliedPrefix)\(appliedAt)"
    }
}
