// SPDX-License-Identifier: GPL-3.0-only
//
//  KernelChannelLabView.swift
//  LilaShift
//
//  The experimental kernel channel's lab page. Honesty rules for
//  this page: the three gate states (supported / unsupported /
//  channel not enabled) are always shown as three different
//  states; the measurement annotation is always shown as what
//  it is — a recorded pair is labelled measured, an in-window
//  pair with no record is labelled untested (and still opens);
//  a session that ended with the process or a reboot
//  is shown as expired, never as still active; and the payload
//  switch reflects the journal's recorded state, not the last
//  tap.
//

import SwiftUI

struct KernelChannelLabView: View {
    @StateObject private var session = KernelSession()
    @State private var isBusy = false
    @State private var actionError: String?
    @State private var selfTestResult: String?
    @State private var proofResult: String?

    private var identity: SystemDeviceIdentitySource { SystemDeviceIdentitySource() }

    var body: some View {
        Form {
            statusSection
            if case .unsupported = session.gateState {
                // Nothing actionable: the reason is the content.
            } else if case .channelClosed = session.gateState {
                consentSection
            } else {
                sessionSection
                payloadSection
            }
            if !session.logLines.isEmpty {
                logSection
            }
        }
        .navigationTitle(LilaCopy.localized("内核实验通道", "Kernel Channel Lab"))
        .alert(LilaCopy.localized("操作失败", "Action failed"),
               isPresented: .constant(actionError != nil)) {
            Button(LilaCopy.localized("好", "OK")) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
    }

    // MARK: - Status

    private var statusSection: some View {
        Section(LilaCopy.localized("通道状态", "Channel status")) {
            switch session.gateState {
            case .supported:
                LabeledContent(LilaCopy.localized("门控结论", "Gate"),
                               value: LilaCopy.localized("支持", "Supported"))
                LabeledContent(LilaCopy.localized("实测标注", "Measurement"),
                               value: measurementText())
            case .unsupported(let reason):
                LabeledContent(LilaCopy.localized("门控结论", "Gate"),
                               value: LilaCopy.localized("不支持", "Unsupported"))
                Text(reason).font(.footnote).foregroundStyle(.secondary)
            case .channelClosed:
                LabeledContent(LilaCopy.localized("门控结论", "Gate"),
                               value: LilaCopy.localized("通道未开启", "Channel not enabled"))
            }
            LabeledContent(LilaCopy.localized("机型", "Model"),
                           value: identity.productType ?? "—")
            LabeledContent(LilaCopy.localized("系统构建", "OS build"),
                           value: identity.osBuild ?? "—")
            if let profile = session.profileVerdict.matchedProfile {
                Text(profile.note).font(.footnote).foregroundStyle(.secondary)
            }
            if case .inWindow = session.profileVerdict,
               session.profileVerdict.matchedProfile == nil {
                Text(LilaCopy.localized(
                    "这台设备的机型/构建组合还没有实测记录，属于未实测；系统在支持范围内，通道可以开启，只是稳定性没有实测背书。",
                    "This device/build pair has no measurement record yet, so it counts as untested. The system is inside the supported range and the channel can open; it just has no measurement backing its stability."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LabeledContent(LilaCopy.localized("会话", "Session"),
                           value: phaseText)
            if session.phase == .expired {
                Text(LilaCopy.localized(
                    "上一次会话已失效；它做的改动可能仍残留在桌面进程中，重启设备后恢复原状，在这里无法恢复。下面可以重新开启。",
                    "The previous session has expired. Changes it made may still be in effect inside the SpringBoard process; they only clear when the device reboots, and they cannot be undone from here. You can start a new one below."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// The annotation layer's label for this device/build pair:
    /// a recorded pair is measured (its grade says where the
    /// measurement ran); a pair with no record whose live proof
    /// passed on this channel is measured by this channel; a
    /// failed proof is labelled failed, with its reason in the
    /// session section; no record and no proof is untested —
    /// a label, never a block.
    private func measurementText() -> String {
        switch session.proofAnnotation {
        case .recordedProfile(let profile):
            return profile.grade == .verified
                ? LilaCopy.localized("已实测", "Measured")
                : LilaCopy.localized("已实测（下游实测记录，本通道未验）",
                                     "Measured (downstream record; not verified on this channel)")
        case .liveProven:
            return LilaCopy.localized("已实测（本通道活证通过）",
                                     "Measured (live proof passed on this channel)")
        case .proofFailed:
            return LilaCopy.localized("活证失败", "Live proof failed")
        case .untested:
            return LilaCopy.localized("未实测", "Untested")
        }
    }

    /// This session's live-proof standing, shown in the session
    /// section: not run yet, proven (with the backend's summary),
    /// or failed with the resolver's own reason.
    private var liveProofText: String {
        switch session.liveProof {
        case .notRun:
            return LilaCopy.localized("未运行", "Not run")
        case .proven(let summary):
            return LilaCopy.localized("已通过", "Passed") + " · " + summary
        case .failed(let reason):
            return LilaCopy.localized("失败", "Failed") + " · "
                + KernelLiveProofReasonText.localized(reason)
        }
    }

    private var phaseText: String {
        switch session.phase {
        case .off: return LilaCopy.localized("未开启", "Off")
        case .starting: return LilaCopy.localized("建立中", "Starting")
        case .ready: return LilaCopy.localized("已就绪", "Ready")
        case .closing: return LilaCopy.localized("关闭中", "Closing")
        case .failed(let reason): return reason
        case .expired: return LilaCopy.localized("已失效", "Expired")
        }
    }

    // MARK: - Consent

    private var consentSection: some View {
        Section(LilaCopy.localized("风险说明", "Before you enable")) {
            Text(LilaCopy.localized(
                "这个通道会在当前系统里建立一个临时内核读写会话，支持 iOS 27.0–27.2.1：系统在这个范围内就能开启，已收录的机型/构建组合有实测记录，未收录的组合属于未实测、开启前会如实标注。它可能不稳定，极端情况下可能导致系统或桌面重启；会话在 App 退出或设备重启后结束，它做的改动只存在于桌面进程的内存里，设备重启后恢复原状。它不是越狱，不会安装任何常驻组件。",
                "This channel opens a temporary kernel read/write session on this system. It supports iOS 27.0–27.2.1: any system inside that range can open it. Recorded device/build pairs carry measurement records; an unrecorded pair counts as untested and is labelled as such before you enable. It can be unstable and may, in the worst case, restart the system or SpringBoard. The session ends when the app exits or the device reboots; changes it makes live only in the SpringBoard process's memory and are undone when the device reboots. It is not a jailbreak and installs nothing persistent."))
                .font(.footnote)
            Button(LilaCopy.localized("我了解风险，开启实验通道", "I understand the risk — enable the experimental channel")) {
                session.acceptConsent()
            }
        }
    }

    // MARK: - Session

    private var sessionSection: some View {
        Section(LilaCopy.localized("会话", "Session")) {
            if session.phase == .ready {
                LabeledContent(LilaCopy.localized("远程调用面", "Remote-call surface"),
                               value: session.remoteCallAvailable
                                   ? LilaCopy.localized("可用", "Available")
                                   : LilaCopy.localized("不可用", "Unavailable"))
                LabeledContent(LilaCopy.localized("活证状态", "Live proof"),
                               value: liveProofText)
                if case .proven = session.liveProof {
                    // Already proven this session; no re-run offered.
                } else {
                    Button(LilaCopy.localized("运行活证", "Run live proof")) {
                        run { proofResult = await session.runLiveProof() }
                    }
                    .disabled(isBusy)
                    Text(LilaCopy.localized(
                        "活证通过前，远程调用面保持关闭：未证明的布局不会被当作可用。",
                        "Until the live proof passes, the remote-call surface stays off: an unproven layout is never treated as usable."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let proofResult {
                    Text(proofResult).font(.footnote).foregroundStyle(.secondary)
                }
                Button(LilaCopy.localized("运行远程调用自检", "Run remote-call self test")) {
                    run { selfTestResult = await session.runRemoteSelfTest() }
                }
                .disabled(isBusy || !session.remoteCallAvailable)
                if let selfTestResult {
                    Text(selfTestResult).font(.footnote).foregroundStyle(.secondary)
                }
                Button(LilaCopy.localized("关闭会话（先回滚改动）", "Close session (rolls changes back first)"),
                       role: .destructive) {
                    run { await session.close() }
                }
                .disabled(isBusy)
            } else {
                Button(LilaCopy.localized("开启会话", "Start session")) {
                    run { await session.start() }
                }
                .disabled(isBusy || session.phase == .starting)
                if case .failed(let reason) = session.phase {
                    Text(reason).font(.footnote).foregroundStyle(.red)
                }
                Text(LilaCopy.localized(
                    "首次开启可能需要下载与本机完全匹配的内核缓存，耗时取决于网络。",
                    "The first start may download the exact kernelcache for this device; how long that takes depends on the network."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Payload

    private var payloadSection: some View {
        Section(LilaCopy.localized("载荷", "Payload")) {
            HStack {
                VStack(alignment: .leading) {
                    Text(LilaCopy.localized("关闭背光渐变", "Backlight fade off"))
                    Text(LilaCopy.localized(
                        "把唤醒/休眠时背光的渐变时长改为 0；关会话时按记录原样恢复。",
                        "Sets the wake/sleep backlight fade duration to zero; closing the session restores the recorded originals."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Text(session.backlightFadeApplied
                     ? LilaCopy.localized("已应用", "Applied")
                     : LilaCopy.localized("未应用", "Not applied"))
                    .foregroundStyle(.secondary)
            }
            if session.backlightFadeApplied {
                Button(LilaCopy.localized("恢复背光渐变", "Restore backlight fade")) {
                    run {
                        if let message = await session.restoreBacklightFade() {
                            actionError = message
                        }
                    }
                }
                .disabled(isBusy || session.phase != .ready)
            } else {
                Button(LilaCopy.localized("应用", "Apply")) {
                    run {
                        if let message = await session.applyBacklightFadeOff() {
                            actionError = message
                        }
                    }
                }
                .disabled(isBusy || session.phase != .ready || !session.remoteCallAvailable)
            }
            HStack {
                VStack(alignment: .leading) {
                    Text(LilaCopy.localized("关闭唤醒动画", "Wake animation off"))
                    Text(LilaCopy.localized(
                        "把唤醒动画的速度倍率拉满、时长改为 0，唤醒直接到最终画面；关会话时按记录原样恢复。",
                        "Pushes the wake animation's speed multipliers to 1000x and its duration to zero, so a wake lands on its final frame at once; closing the session restores the recorded originals."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Text(session.wakeAnimationApplied
                     ? LilaCopy.localized("已应用", "Applied")
                     : LilaCopy.localized("未应用", "Not applied"))
                    .foregroundStyle(.secondary)
            }
            if session.wakeAnimationApplied {
                Button(LilaCopy.localized("恢复唤醒动画", "Restore wake animation")) {
                    run {
                        if let message = await session.restoreWakeAnimation() {
                            actionError = message
                        }
                    }
                }
                .disabled(isBusy || session.phase != .ready)
            } else {
                Button(LilaCopy.localized("应用", "Apply")) {
                    run {
                        if let message = await session.applyWakeAnimationOff() {
                            actionError = message
                        }
                    }
                }
                .disabled(isBusy || session.phase != .ready || !session.remoteCallAvailable)
            }
            if session.journal.pendingCount > 0 {
                LabeledContent(LilaCopy.localized("待恢复记录", "Pending journal entries"),
                               value: "\(session.journal.pendingCount)")
            }
            ForEach(session.lastRollbackOutcomes, id: \.entryID) { outcome in
                Text("\(outcome.label)：\(outcome.restored ? "已恢复" : "未恢复")（\(outcome.detail)）")
                    .font(.footnote)
                    .foregroundStyle(outcome.restored ? Color.secondary : Color.red)
            }
        }
    }

    // MARK: - Log

    private var logSection: some View {
        Section(LilaCopy.localized("会话日志", "Session log")) {
            ForEach(Array(session.logLines.suffix(30).enumerated()),
                    id: \.offset) { _, line in
                Text(line).font(.system(.caption, design: .monospaced))
            }
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        isBusy = true
        Task {
            await action()
            isBusy = false
        }
    }
}
