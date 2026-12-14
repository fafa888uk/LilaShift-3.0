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
            actionsSection
            resourcesSection
            historySection
        }
        .navigationTitle(L("远程资源中心"))
        .task { await center.refreshResources() }
    }

    // MARK: - 操作

    private var actionsSection: some View {
        Section {
            Button {
                Task { await center.refreshResources() }
            } label: {
                Label(LilaCopy.localized("刷新资源清单", "Refresh Resource List"), systemImage: "arrow.clockwise")
            }
            .accessibilityLabel(LilaCopy.localized("刷新资源清单", "Refresh Resource List"))

            Button {
                Task { await center.syncResources() }
            } label: {
                Label(LilaCopy.localized("全部更新", "Update All"), systemImage: "arrow.down.to.line")
            }
            .accessibilityLabel(LilaCopy.localized("更新全部可更新资源", "Update all updatable resources"))

            Text(LilaCopy.localized("增量更新按文件哈希比对，只下载发生变化的资源项，未变化的资源不会重复下载。", "Incremental updates compare file hashes and download only changed resources."))
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text(LilaCopy.localized("操作", "Actions"))
        }
    }

    // MARK: - 资源列表

    private var resourcesSection: some View {
        Section {
            if let resources = center.resourceIndex?.resources, !resources.isEmpty {
                ForEach(Array(resources.enumerated()), id: \.offset) { _, entry in
                    resourceRow(entry)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(LilaCopy.localized("暂无数据，下拉或点刷新获取最新资源清单。", "No data yet. Pull or tap Refresh to load the latest resource list."))
                        .foregroundStyle(.secondary)
                    Button(LilaCopy.localized("刷新", "Refresh")) {
                        Task { await center.refreshResources() }
                    }
                    .accessibilityLabel(LilaCopy.localized("刷新资源清单", "Refresh Resource List"))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(LilaCopy.localized("暂无资源数据", "No resource data"))
            }
        } header: {
            Text(LilaCopy.localized("资源", "Resources"))
        }
    }

    private func resourceRow(_ entry: OTAResourceEntry) -> some View {
        let record = center.resourceRecords[entry.id]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.category.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text(entry.id)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                GlassStatusBadge(text: statusText(for: entry, record: record),
                                 tint: statusTint(for: entry, record: record))
            }

            Text(LilaCopy.localized("本地版本：", "Local: ") + (record?.version ?? LilaCopy.localized("未安装", "Not installed")) + LilaCopy.localized(" · 远程版本：", " · Remote: ") + entry.version)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(LilaCopy.localized("大小：", "Size: ") + Self.formatBytes(entry.fileSize) + LilaCopy.localized(" · 更新时间：", " · Updated: ") + Self.displayDateTime(entry.updatedAt))
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                Button(LilaCopy.localized("回滚", "Roll Back")) {
                    Task { await center.rollbackResource(entry) }
                }
                .disabled(record == nil)
                .accessibilityLabel(LilaCopy.localized("回滚资源 ", "Roll back resource ") + entry.id + LilaCopy.localized(" 到上一版本", " to the previous version"))

                Button(LilaCopy.localized("恢复默认", "Restore Default")) {
                    Task { await center.restoreDefaultResource(entry) }
                }
                .accessibilityLabel(LilaCopy.localized("把资源 ", "Restore resource ") + entry.id + LilaCopy.localized(" 恢复为默认版本", " to the default version"))
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LilaCopy.localized("资源 ", "Resource ") + entry.category.displayName + LilaCopy.localized("，标识 ", ", ID ") + entry.id + LilaCopy.localized("，", ", ") + statusText(for: entry, record: record))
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
        Section {
            if center.resourceHistory.isEmpty {
                Text(LilaCopy.localized("暂无更新记录", "No update history"))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(LilaCopy.localized("暂无资源更新记录", "No resource update history"))
            } else {
                ForEach(Array(center.resourceHistory.enumerated()), id: \.offset) { _, record in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.id)
                            .font(.subheadline.weight(.semibold))
                        Text(LilaCopy.localized("版本 ", "Version ") + record.version + " · " + Self.displayDateTime(record.appliedAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(LilaCopy.localized("资源 ", "Resource ") + record.id + LilaCopy.localized("，版本 ", ", version ") + record.version + LilaCopy.localized("，应用时间 ", ", applied ") + Self.displayDateTime(record.appliedAt))
                }
            }
        } header: {
            Text(LilaCopy.localized("更新记录", "Update History"))
        }
    }
}
