// SPDX-License-Identifier: GPL-3.0-only
// Acceptance uses only the last completed device read, never an edited document.
import SwiftUI

struct PostModificationAcceptanceCard: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var evidence: Evidence?
    @State private var issue: String?
    @State private var note: String?
    @State private var saving = false
    @State private var refreshID = UUID()
    @State private var showingDetails = false

    private struct Request: Equatable, Sendable {
        let refresh: UUID
        let snapshotDate: Date?
        let readDate: Date?
        let failed: Bool
    }

    private struct Evidence: Sendable {
        let records: [RecordedChange]
        let report: AcceptanceReport
        let earlier: [ModifiedValueRow]
        let ignoredCount: Int
        let historyFailed: Bool
        let readAt: Date?
        let liveTimedOut: Bool
    }

    private var request: Request {
        Request(refresh: refreshID, snapshotDate: model.snapshot?.openedAt,
                readDate: model.lastLiveReadAt, failed: model.lastLiveReadError != nil)
    }

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    GlassIconPedestal(systemImage: "checkmark.seal", tint: .gestaltAccent, size: GlassTokens.iconSize)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Post-Modification Acceptance")).font(.headline)
                        Text(LilaCopy.localized("应用修改 → 重启设备 → 重新读取", "Apply changes → Restart → Read again"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let issue { warning(issue) }
                if let message = model.changeJournalNotice { warning(message) }
                if let message = model.lastLiveReadError { warning(message) }

                if let evidence {
                    if evidence.historyFailed {
                        warning(LilaCopy.localized("修改历史未通过完整性检查。已保留原文件，仅列出可读的原值差异。",
                                                   "History could not be verified. Original files are preserved. Only available differences are shown."))
                    }
                    status(evidence)
                } else if issue == nil {
                    ProgressView(LilaCopy.localized("正在核对本机记录…", "Reviewing this installation…"))
                }

                Button {
                    Task { await readDevice() }
                } label: {
                    Label(model.readGatePending ? L("Reading…") : LilaCopy.localized("重新读取并核对", "Read and compare"),
                          systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent).tint(NativeDesign.prominentFill)
                .disabled(model.isBusy || model.readGatePending || saving)
                .accessibilityIdentifier("acceptance.readDevice")
                if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                Text(LilaCopy.localized("只核对设备配置字段，不包含桌面、壁纸或应用内设置。字段一致不代表系统已启用对应功能。",
                                        "Checks device fields, not Home Screen, wallpaper, or in-app settings. Matching values do not prove a feature is enabled."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(18)
        }
        .task(id: request) { await reload(request) }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
    }

    @ViewBuilder private func status(_ evidence: Evidence) -> some View {
        let report = evidence.report
        if let time = evidence.readAt {
            Text(LilaCopy.localized("设备读取 · ", "Read · ") + time.formatted(date: .abbreviated, time: .standard))
                .font(.caption).foregroundStyle(.secondary)
        }
        if !report.items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if evidence.readAt == nil {
                    Text(LilaCopy.localized("已记录 \(report.items.count) 项写入，等待读取", "\(report.items.count) saved fields • awaiting read"))
                        .font(.title3.bold())
                } else {
                    Text(LilaCopy.localized("文件一致 \(report.acceptedCount) / \(report.items.count)", "File matches \(report.acceptedCount) of \(report.items.count)"))
                        .font(.title3.bold()).monospacedDigit()
                    ProgressView(value: Double(report.acceptedCount), total: Double(report.items.count))
                        .tint(Color.gestaltAccent)
                    Text(LilaCopy.localized("已还原 \(report.revertedCount)  ·  值有变化 \(report.changedCount)  ·  未读到 \(report.unreadableCount)",
                                            "Reverted \(report.revertedCount)  ·  Changed \(report.changedCount)  ·  Unreadable \(report.unreadableCount)"))
                        .font(.footnote).foregroundStyle(.secondary)
                    if !report.restartConfirmed {
                        warning(LilaCopy.localized("尚未确认最近一次修改后有完整重启，当前结果仅供对照。",
                                                   "A full restart since the latest change is not confirmed. Comparison only."))
                    } else {
                        Label(LilaCopy.localized("已在重启后读取", "Read after restart"), systemImage: "clock.badge.checkmark")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    let conflicts = report.items.filter { $0.liveAgrees == false }.count
                    if conflicts > 0 {
                        warning(LilaCopy.localized("有 \(conflicts) 项系统返回值与目标不同，请展开查看。", "\(conflicts) live answers differ. See details."))
                    }
                    if evidence.liveTimedOut {
                        warning(LilaCopy.localized("实时查询超时，仅显示文件对照。", "Live query timed out. File comparison only."))
                    }
                }
            }
            DisclosureGroup(isExpanded: $showingDetails) {
                ForEach(report.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.title).font(.subheadline.weight(.medium))
                            Spacer(minLength: 8)
                            Text(item.outcome == .accepted ? LilaCopy.localized("文件一致", "File matches") : item.outcome.title)
                                .font(.caption.bold())
                                .foregroundStyle(item.outcome == .accepted ? Color.gestaltAccent : .secondary)
                        }
                        Text(String(format: L("Target %@ · Now %@"), item.target.displayText, item.current?.displayText ?? L("Unknown")))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                        if let agrees = item.liveAgrees {
                            Label(agrees ? LilaCopy.localized("系统返回一致", "Live answer matches") : LilaCopy.localized("系统返回不同", "Live answer differs"),
                                  systemImage: agrees ? "checkmark.circle" : "exclamationmark.circle")
                                .font(.caption).foregroundStyle(agrees ? Color.green : Color.orange)
                        } else if item.current != nil {
                            Text(LilaCopy.localized("仅文件证据", "File evidence only")).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }
            } label: {
                Text(LilaCopy.localized("逐项核对", "Field details")).font(.subheadline.bold())
            }
            if !evidence.liveTimedOut && !report.restartVerifiedCandidateIDs.isEmpty {
                Button(LilaCopy.localized("记录重启后的文件核对结果", "Save post-restart file matches")) {
                    Task { await mark(report, readAt: evidence.readAt) }
                }
                .buttonStyle(.bordered).disabled(saving || model.isBusy || model.readGatePending)
            }
        } else if evidence.earlier.isEmpty && !evidence.historyFailed {
            if evidence.readAt == nil {
                Text(LilaCopy.localized("请先读取本机，再检查已有的修改与原值。", "Read this device to compare recorded changes and originals."))
            } else {
                Text(LilaCopy.localized("当前没有可核对的写入目标或原值差异。", "No recorded write targets or original-value differences to compare."))
            }
        }
        if !evidence.earlier.isEmpty {
            Divider()
            Text(LilaCopy.localized("另有 \(evidence.earlier.count) 项原值差异", "\(evidence.earlier.count) other differences from originals"))
                .font(.headline)
            Text(LilaCopy.localized("原值与上次读取不同，但缺少可核实的写入目标。单独列出，不计入验收。",
                                    "Last read differs from the originals. No verified target was recorded, so these are shown separately."))
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(evidence.earlier) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(L(row.title)).font(.subheadline.weight(.medium))
                    Text("\(row.originalText) → \(row.currentText)").font(.footnote)
                        .lineLimit(3).foregroundStyle(.secondary)
                }
            }
        }
        if evidence.ignoredCount > 0 {
            Text(LilaCopy.localized("\(evidence.ignoredCount) 条历史缺少写入回读证据，未计入验收。", "\(evidence.ignoredCount) history entries lack write evidence and are excluded."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func reload(_ input: Request) async {
        issue = nil
        evidence = nil
        guard let store = model.changeJournal else {
            issue = L("History is unavailable: no installation ID has been recorded yet.")
            return
        }
        let snapshot = model.snapshot
        let boot = AutoRestoreEngine.currentBootTime
        let result: Result<Evidence, Error> = await WorkDeadline.run(stage: L("Post-Modification Acceptance"), seconds: 8) {
            let raw = try? store.load()
            let records = PostModificationAcceptance.latest(raw ?? [], installation: store.deviceID)
            let device = PostModificationAcceptance.readback(snapshot: snapshot, successfulRead: input.readDate,
                lastReadFailed: input.failed, records: records)
            let restarted = PostModificationAcceptance.confirmedBoot(boot, before: device?.openedAt, records: records)
            let report = PostModificationAcceptance.accept(records: records, current: device?.document, restartConfirmed: restarted)
            let earlier = PostModificationAcceptance.unjournaled(snapshot, records: records)
            return Evidence(records: records, report: report, earlier: earlier,
                ignoredCount: raw?.filter { !$0.verified }.count ?? 0, historyFailed: raw == nil,
                readAt: device?.openedAt, liveTimedOut: false)
        }
        guard !Task.isCancelled, input == request else { return }
        switch result {
        case .success(let value):
            guard value.readAt != nil, !value.report.items.isEmpty else { evidence = value; return }
            let live: Result<AcceptanceReport, Error> = await WorkDeadline.run(stage: L("Read Device"), seconds: 4) {
                let records = value.records
                let answers = PostModificationAcceptance.liveValues(for: records)
                return PostModificationAcceptance.accept(records: records, current: snapshot?.document,
                    liveValues: answers, restartConfirmed: value.report.restartConfirmed)
            }
            guard !Task.isCancelled, input == request else { return }
            let resolved = try? live.get()
            evidence = Evidence(records: value.records, report: resolved ?? value.report, earlier: value.earlier, ignoredCount: value.ignoredCount,
                historyFailed: value.historyFailed, readAt: value.readAt, liveTimedOut: resolved == nil)
        case .failure:
            issue = LilaCopy.localized("本机历史读取未完成，请稍后重试。", "History read did not complete. Retry shortly.")
        }
    }

    private func readDevice() async {
        guard !model.isBusy, !model.readGatePending else { return }
        guard model.changeCount == 0, !model.hasDocument || model.sourceIsDevice else {
            note = LilaCopy.localized("请先处理待应用的修改或本地文档，避免重新读取时丢失编辑。", "Resolve staged edits or the local document before re-reading.")
            return
        }
        note = nil
        await model.connect(showErrorAlert: false)
        if model.lastLiveReadError != nil || model.lastLiveReadAt == nil { refreshID = UUID() }
    }

    private func mark(_ report: AcceptanceReport, readAt: Date?) async {
        guard !saving, let store = model.changeJournal, let readAt, model.snapshot?.source == .device,
              model.snapshot?.openedAt == readAt, model.lastLiveReadAt == readAt, model.lastLiveReadError == nil,
              !model.isBusy, !model.readGatePending, report.restartConfirmed else { return }
        saving = true
        defer { saving = false }
        let ids = Set(report.restartVerifiedCandidateIDs)
        do {
            try await Task.detached(priority: .utility) { try store.markRestartVerified(ids) }.value
            note = LilaCopy.localized("已保存 \(ids.count) 项文件核对结果。", "Saved \(ids.count) file matches.")
        } catch {
            note = LilaCopy.localized("历史已变更或未能保存，请重新读取。", "History changed or could not be saved. Read again.")
        }
        refreshID = UUID()
    }
}
