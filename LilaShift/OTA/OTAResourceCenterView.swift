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
        .navigationTitle("远程资源中心")
        .task { await center.refreshResources() }
    }

    // MARK: - 操作

    private var actionsSection: some View {
        Section {
            Button {
                Task { await center.refreshResources() }
            } label: {
                Label("刷新资源清单", systemImage: "arrow.clockwise")
            }
            .accessibilityLabel("刷新资源清单")

            Button {
                Task { await center.syncResources() }
            } label: {
                Label("全部更新", systemImage: "arrow.down.to.line")
            }
            .accessibilityLabel("更新全部可更新资源")

            Text("增量更新按文件哈希比对，只下载发生变化的资源项，未变化的资源不会重复下载。")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("操作")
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
                    Text("暂无数据，下拉或点刷新获取最新资源清单。")
                        .foregroundStyle(.secondary)
                    Button("刷新") {
                        Task { await center.refreshResources() }
                    }
                    .accessibilityLabel("刷新资源清单")
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("暂无资源数据")
            }
        } header: {
            Text("资源")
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

            Text("本地版本：\(record.map { "\($0.version)" } ?? "未安装") · 远程版本：\(entry.version)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("大小：\(Self.formatBytes(entry.fileSize)) · 更新时间：\(Self.displayDateTime(entry.updatedAt))")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                Button("回滚") {
                    Task { await center.rollbackResource(entry) }
                }
                .disabled(record == nil)
                .accessibilityLabel("回滚资源 \(entry.id) 到上一版本")

                Button("恢复默认") {
                    Task { await center.restoreDefaultResource(entry) }
                }
                .accessibilityLabel("把资源 \(entry.id) 恢复为默认版本")
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("资源 \(entry.category.displayName)，标识 \(entry.id)，\(statusText(for: entry, record: record))")
    }

    /// 资源同步状态文案：未安装 / 已是最新 / 可更新。
    private func statusText(for entry: OTAResourceEntry, record: OTAResourceSyncRecord?) -> String {
        guard let record else { return "未安装" }
        return record.version == entry.version ? "已是最新" : "可更新"
    }

    private func statusTint(for entry: OTAResourceEntry, record: OTAResourceSyncRecord?) -> Color {
        guard record != nil else { return .secondary }
        return record?.version == entry.version ? GlassTokens.successColor : GlassTokens.warningColor
    }

    // MARK: - 更新记录

    private var historySection: some View {
        Section {
            if center.resourceHistory.isEmpty {
                Text("暂无更新记录")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("暂无资源更新记录")
            } else {
                ForEach(Array(center.resourceHistory.enumerated()), id: \.offset) { _, record in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.id)
                            .font(.subheadline.weight(.semibold))
                        Text("版本 \(record.version) · \(Self.displayDateTime(record.appliedAt))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("资源 \(record.id)，版本 \(record.version)，应用时间 \(Self.displayDateTime(record.appliedAt))")
                }
            }
        } header: {
            Text("更新记录")
        }
    }
}
