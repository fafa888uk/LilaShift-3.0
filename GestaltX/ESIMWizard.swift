// SPDX-License-Identifier: GPL-3.0-only
//
//  ESIMWizard.swift
//  国行 iPhone 18 Pro Max (A3718) eSIM 写卡分步向导 (58000061).
//
//  The settled eSIM flow rewritten as a guided flow for
//  first-time users: a device
//  self-check first, then six steps, one page each, in plain
//  language. Key steps need an explicit "done" check before the
//  next step unlocks. Steps that change system values go through
//  the existing real write paths only — `GestaltManager`'s
//  cache-option staging + `apply()` (commit verifies the write)
//  and `restoreCacheOption()` — and the wizard re-reads the
//  committed document afterwards: the next step unlocks only
//  when the read-back matches, otherwise the wizard stops on
//  that step and shows the real reason. Nothing here writes
//  MobileGestalt values itself.
//
//  Settled scope, do not drift: this wizard is only for the
//  China-mainland iPhone 18 Pro Max (regulatory model A3718).
//  The region code (LL) exists for China-model Apple
//  Intelligence; writing eSIMs does not need it and this wizard
//  never touches it. The sales region is never changed either
//  (it affects resale inspection). iOS 27.3 beta 2+ (build
//  24C5049d) blocks the legacy worse_query mechanism the
//  sentinel classifies; since the GX D-layer route was
//  integrated, the wizard follows the actual lease instead of
//  the build number alone: a sentinel-blocked build whose live
//  access is granted can start, a build where every route is
//  denied cannot — the self-check says which one it is on the
//  first page, and the user learns it before touching anything.
//  An eSIM that is already written may keep working either way.

import SwiftUI
import UIKit

/// Pure self-check result for the wizard's first page. Built
/// from values the app already reads; nothing is guessed — an
/// unreadable value stays nil and is shown as unread.
struct ESIMWizardEligibility: Equatable, Sendable {
    var productType: String?
    var modelNumber: String?
    var regionCode: String?
    var salesRegionSuffix: String?
    var sentinel: VersionSentinelState

    enum ModelVerdict: Equatable, Sendable {
        /// Regulatory model number read back as A3718.
        case confirmed
        /// Product type is the 18 Pro Max's, but the regulatory
        /// model number could not be read; a human must confirm.
        case likely
        /// A different model was read: this wizard does not apply.
        case mismatch
        /// Nothing readable at all.
        case unknown
    }

    var modelVerdict: ModelVerdict {
        if let modelNumber, !modelNumber.isEmpty {
            return modelNumber == "A3718" ? .confirmed : .mismatch
        }
        if let productType, !productType.isEmpty {
            return productType == "iPhone19,7" ? .likely : .mismatch
        }
        return .unknown
    }

    /// Whether the actual device-access lease was granted at the
    /// last authorization refresh (`GestaltManager.liveAccessVerdict`).
    /// False until a refresh has probed — never assumed granted.
    var liveAccessAvailable: Bool = false

    /// New core writes are unavailable: the build sentinel gates
    /// this build *and* no live access route granted a lease. The
    /// sentinel classifies the legacy worse_query mechanism only;
    /// with the GX D-layer route behind the same acquisition, a
    /// sentinel-blocked build whose actual lease succeeds (27.3+)
    /// can write, so the wizard follows the lease — the real
    /// check — instead of the build number alone.
    var writeBlocked: Bool {
        VersionSentinel.gatesFunction(sentinel) && !liveAccessAvailable
    }

    var canStart: Bool {
        !writeBlocked && (modelVerdict == .confirmed || modelVerdict == .likely)
    }
}

struct ESIMWizardView: View {
    @EnvironmentObject private var model: GestaltManager

    /// 0 = self-check, 1...6 = the six settled steps, 7 = done.
    @State private var step = 0
    @State private var confirmed: Set<Int> = []
    /// Whether this session's step-0 backup actually
    /// succeeded. The "I have a backup" confirmation alone
    /// must not open the write flow: the checkbox is a claim,
    /// this flag is the evidence.
    @State private var backupSucceeded = false
    @State private var actionNote: String?
    @State private var actionFailed = false
    @State private var isActing = false

    private var document: GestaltDocument? {
        model.snapshot?.document ?? model.working
    }

    /// Whether an authorization refresh has produced a verdict
    /// yet. `eligibility.writeBlocked` treats "no verdict" as
    /// "no live access", so on a sentinel-gated build the wizard
    /// would declare "cannot write" the moment it opens — before
    /// the refresh the page itself kicks off has run — even when
    /// the GX route is about to succeed (the same false alarm the
    /// 63 device report showed). Until a verdict exists the page
    /// presents a neutral "checking" state; the blocked card and
    /// the red capability label are conclusions and wait for it.
    /// `canStart` still requires a real verdict, so nothing can
    /// proceed on the unchecked state.
    private var accessChecked: Bool { model.liveAccessVerdict != nil }

    private var eligibility: ESIMWizardEligibility {
        let identity = SystemDeviceIdentitySource()
        return ESIMWizardEligibility(
            productType: (document?.extra[GestaltKeys.productType] as? String)
                ?? identity.productType,
            modelNumber: document?.extra[GestaltKeys.modelNumber] as? String,
            regionCode: document?.extra[GestaltKeys.regionCode] as? String,
            salesRegionSuffix: (document?.extra[GestaltKeys.regionInfo] as? String)
                ?? (document?.extra[GestaltKeys.legacyRegionInfo] as? String),
            sentinel: VersionSentinel.state(forBuild: identity.osBuild),
            liveAccessAvailable: model.liveAccessVerdict == true)
    }

    private var currentFlags: CachedOptionFlags? {
        guard let doc = model.snapshot?.document else { return nil }
        return try? DeviceCacheOptions.flags(in: doc)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                progressHeader
                switch step {
                case 0: selfCheckPage
                case 1: trayPage
                case 2: enablePage
                case 3: rebootPage(first: true)
                case 4: addPage
                case 5: restorePage
                case 6: rebootPage(first: false)
                default: donePage
                }
            }
            .padding()
        }
        .navigationTitle(LilaCopy.localized("eSIM 写卡向导", "eSIM Setup Wizard"))
        .task { await model.refreshMobileGestaltAuthorization() }
    }

    // MARK: - Shared pieces

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(step == 0
                 ? LilaCopy.localized("先检查你的手机合不合适，再开始写卡。",
                                      "First check that your phone can do this, then start.")
                 : step >= 7
                    ? LilaCopy.localized("全部步骤已走完。", "All steps are done.")
                    : String(format: LilaCopy.localized("第 %d 步，共 6 步", "Step %d of 6"), step))
                .font(.headline)
            ProgressView(value: Double(min(step, 7)), total: 7)
        }
    }

    private func card<Content: View>(title: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func confirmToggle(_ forStep: Int, label: String) -> some View {
        Toggle(isOn: Binding(
            get: { confirmed.contains(forStep) },
            set: { on in
                if on { confirmed.insert(forStep) } else { confirmed.remove(forStep) }
            })) {
            Text(label).font(.subheadline)
        }
        .toggleStyle(.switch)
    }

    private func nextButton(enabled: Bool, label: String? = nil) -> some View {
        Button(label ?? LilaCopy.localized("下一步", "Next")) { step += 1 }
            .buttonStyle(.borderedProminent)
            .disabled(!enabled)
    }

    private func backButton() -> some View {
        Button(LilaCopy.localized("上一步", "Back")) { step -= 1 }
            .buttonStyle(.bordered)
    }

    // MARK: - Step 0: self-check

    private var selfCheckPage: some View {
        let check = eligibility
        return VStack(alignment: .leading, spacing: 16) {
            if check.writeBlocked && !accessChecked {
                card(title: LilaCopy.localized("正在检测这台手机能不能写入 eSIM",
                                               "Checking whether this phone can write eSIMs")) {
                    Text(LilaCopy.localized(
                        "你的系统版本在旧通道上是封堵的，紫序正在用实际访问检测确认新通道能不能写。检测出结果前，这里不会先下「写不了」的结论。",
                        "Your iOS build blocks the legacy channel; LilaShift is confirming the newer channel with an actual access check. This page will not conclude \"cannot write\" before that check finishes."))
                        .font(.subheadline)
                    Button(LilaCopy.localized("立即检测", "Check now")) {
                        Task { await model.refreshMobileGestaltAuthorization() }
                    }
                    .buttonStyle(.bordered)
                }
            }
            if check.writeBlocked && accessChecked {
                card(title: LilaCopy.localized("这台手机现在写不了新的 eSIM",
                                               "This phone cannot add new eSIMs right now")) {
                    Text(LilaCopy.localized(
                        "你的系统版本已经封堵了核心写入（iOS 27.3 起），紫序没办法再打开「添加 eSIM」入口。已经写好的 eSIM 可能还能继续用，但新卡写不进去。想写卡只能用停留在 iOS 27.0–27.2.1 的设备，不要再继续下面的步骤。",
                        "Your iOS version blocks new core writes (from iOS 27.3 on), so LilaShift cannot open the Add eSIM entry. eSIMs already written may keep working, but no new one can be added. Use a device still on iOS 27.0–27.2.1 instead; do not continue below."))
                        .font(.subheadline)
                    Text(VersionSentinel.supportedRangeDescription(for: check.sentinel))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            card(title: LilaCopy.localized("设备自检", "Device self-check")) {
                LabeledContent(LilaCopy.localized("机型", "Model"),
                               value: check.productType ?? LilaCopy.localized("未读到", "Not read"))
                LabeledContent(LilaCopy.localized("监管型号", "Regulatory model"),
                               value: check.modelNumber ?? LilaCopy.localized("未读到", "Not read"))
                switch check.modelVerdict {
                case .confirmed:
                    Label(LilaCopy.localized("是国行 iPhone 18 Pro Max（A3718），本向导适用。",
                                             "China-mainland iPhone 18 Pro Max (A3718). This wizard applies."),
                          systemImage: "checkmark.circle").foregroundStyle(.green)
                case .likely:
                    Label(LilaCopy.localized("机型像是 18 Pro Max，但监管型号没读到。请到「设置 → 通用 → 关于本机」核对型号是 A3718 再继续。",
                                             "The model looks like an 18 Pro Max, but the regulatory model could not be read. Check in Settings → General → About that the model is A3718 before continuing."),
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                case .mismatch:
                    Label(LilaCopy.localized("这不是国行 18 Pro Max（A3718）。本向导只适用于 A3718，其他机型不要照这个流程写卡。",
                                             "This is not a China-mainland 18 Pro Max (A3718). This wizard only applies to A3718; do not follow it on other models."),
                          systemImage: "xmark.circle").foregroundStyle(.red)
                case .unknown:
                    Label(LilaCopy.localized("机型没有读到。先回首页等紫序读完设备信息再回来。",
                                             "The model could not be read. Go back and let LilaShift finish reading the device first."),
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Divider()
                LabeledContent("iOS",
                               value: "\(UIDevice.current.systemVersion) (\(SystemDeviceIdentitySource().osBuild ?? "?"))")
                Label(check.writeBlocked
                      ? accessChecked
                        ? LilaCopy.localized("系统能力：不能新增 eSIM（核心写入已封堵）",
                                             "Capability: cannot add eSIMs (core writes blocked)")
                        : LilaCopy.localized("系统能力：尚未检测",
                                             "Capability: not checked yet")
                      : check.sentinel != .supported
                        ? LilaCopy.localized("系统能力：可以写入（经 iOS 27.3 新通道，实际访问已确认）",
                                             "Capability: writes available (live access confirmed through the iOS 27.3 channel)")
                        : LilaCopy.localized("系统能力：可以写入（iOS 27.0–27.2.1 范围）",
                                             "Capability: writes supported (iOS 27.0–27.2.1 range)"),
                      systemImage: check.writeBlocked
                        ? (accessChecked ? "xmark.circle" : "minus.circle")
                        : "checkmark.circle")
                    .foregroundStyle(check.writeBlocked
                                      ? (accessChecked ? .red : .secondary)
                                      : .green)
                Divider()
                LabeledContent(LilaCopy.localized("地区代码", "Region code"),
                               value: check.regionCode ?? LilaCopy.localized("未读到", "Not read"))
                Text(LilaCopy.localized(
                    "地区代码 LL 是给国行机开 Apple Intelligence 用的，只写 eSIM 不需要改它，本向导不会动它。",
                    "The LL region code is for Apple Intelligence on China models. Writing eSIMs does not need it, and this wizard never touches it."))
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent(LilaCopy.localized("销售地区", "Sales region"),
                               value: check.salesRegionSuffix ?? LilaCopy.localized("未读到", "Not read"))
                Text(LilaCopy.localized(
                    "销售地区本向导不会改。改了销售地区，验机时会飘红，还会影响二手价格。",
                    "This wizard never changes the sales region. Changing it flags device inspections and hurts resale value."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            card(title: LilaCopy.localized("开始前先确认两件事", "Confirm two things first")) {
                Text(LilaCopy.localized(
                    "1）EID：打开系统「设置 → 通用 → 关于本机」，确认能看到 EID。看不到 EID 就先停下，不要开始。\n2）备份：先给现在的系统配置做一份备份，写卡出问题时能还原。",
                    "1) EID: open Settings → General → About and make sure an EID is shown. If there is no EID, stop here.\n2) Backup: save a backup of the current system configuration first, so you can restore if anything goes wrong."))
                    .font(.subheadline)
                Button {
                    Task { backupSucceeded = await model.backup() }
                } label: {
                    Label(LilaCopy.localized("立即备份一份", "Back up now"),
                          systemImage: "externaldrive.badge.plus")
                }
                .buttonStyle(.bordered)
                .disabled(model.snapshot == nil || model.isBusy)
                if let message = model.message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                confirmToggle(0, label: LilaCopy.localized("我能在这台手机上看到 EID，也已经备份好了",
                                                           "I can see an EID on this phone and I have a backup"))
            }
            HStack {
                Spacer()
                nextButton(enabled: check.canStart && confirmed.contains(0)
                           && model.snapshot != nil && backupSucceeded,
                           label: LilaCopy.localized("开始写卡", "Start"))
            }
            if model.snapshot == nil {
                Text(LilaCopy.localized("紫序还没读到这台设备的系统文档，先回首页等读取完成再回来。",
                                        "LilaShift has not read this device's system document yet. Go back and wait for the read to finish."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !backupSucceeded {
                Text(LilaCopy.localized("开始写卡前必须先点上方「立即备份一份」并备份成功；只勾选确认框不够，备份失败时请看上方提示处理后再开始。",
                                        "Before starting you must tap Back up now above and have it succeed — ticking the confirmation alone is not enough. If the backup fails, follow the message above and try again."))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Step 1: SIM tray out

    private var trayPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card(title: LilaCopy.localized("第 1 步：拔出卡托，保持空卡",
                                           "Step 1: take the SIM tray out, keep it empty")) {
                Text(LilaCopy.localized(
                    "把卡托拔出来，两张实体卡都取下来收好，卡托保持空的，不要插任何卡。\n为什么：双实体卡插着重启，系统会把「添加 eSIM」入口和 EID 藏起来，写卡就无从下手。这一步不用关机，拔出来就行。",
                    "Pull the tray out, take both physical SIMs out and keep them safe. Leave the tray empty.\nWhy: rebooting with both physical SIMs inserted makes the system hide the Add eSIM entry and the EID, and there is no way to write a card. No need to power off for this step."))
                    .font(.subheadline)
                confirmToggle(1, label: LilaCopy.localized("卡托已经拔出，两张实体卡收好了，卡托是空的",
                                                           "The tray is out, both SIMs are put away, and the tray is empty"))
            }
            HStack { backButton(); Spacer(); nextButton(enabled: confirmed.contains(1)) }
        }
    }

    // MARK: - Step 2: enable additional options (real write + read-back)

    private var enablePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card(title: LilaCopy.localized("第 2 步：只打开「附加选项」",
                                           "Step 2: turn on Additional Options only")) {
                Text(LilaCopy.localized(
                    "点下面的按钮，紫序只会打开数字 SIM 的「附加选项」这一项，然后真正写进系统，并回读核对写对了没有。不会动销售地区，也不会改地区代码。回读不一致就会停在这一步，把真实原因告诉你。",
                    "The button below turns on only the Digital SIM Additional Options, writes it for real, and reads it back to verify. It never touches the sales region or the region code. If the read-back does not match, the wizard stops here and shows the real reason."))
                    .font(.subheadline)
                if currentFlags == .enabled {
                    Label(LilaCopy.localized("回读结果：「附加选项」已经是开启状态，可以继续。",
                                             "Read-back: Additional Options are already on. You can continue."),
                          systemImage: "checkmark.circle").foregroundStyle(.green)
                } else {
                    Button {
                        Task { await enableAdditionalOptions() }
                    } label: {
                        if isActing { ProgressView() }
                        Text(LilaCopy.localized("启用附加选项并应用", "Enable Additional Options and apply"))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isActing || model.isBusy || model.snapshot == nil)
                }
                if let actionNote {
                    Text(actionNote).font(.caption)
                        .foregroundStyle(actionFailed ? .red : .secondary)
                }
            }
            HStack {
                backButton(); Spacer()
                nextButton(enabled: currentFlags == .enabled && !isActing)
            }
        }
    }

    private func enableAdditionalOptions() async {
        isActing = true
        actionNote = nil
        actionFailed = false
        defer { isActing = false }
        guard model.stageCacheOption(.enable) else {
            actionFailed = true
            actionNote = model.message
                ?? LilaCopy.localized("暂存失败，没有写入任何内容。", "Staging failed; nothing was written.")
            return
        }
        await model.apply()
        // Read-back: the committed document must now carry the
        // enabled flags; anything else means the write did not
        // land, so the wizard stops here with the real reason.
        if let flags = currentFlags, flags == .enabled {
            actionNote = LilaCopy.localized("已写入并回读确认：「附加选项」已开启。",
                                            "Written and verified by read-back: Additional Options are on.")
        } else {
            actionFailed = true
            actionNote = model.message
                ?? LilaCopy.localized("回读不一致：「附加选项」没有真正开启，已停在这一步，没有继续。",
                                      "Read-back mismatch: Additional Options did not actually turn on. Stopped here.")
        }
    }

    // MARK: - Steps 3 & 6: cold reboot

    private func rebootPage(first: Bool) -> some View {
        let thisStep = first ? 3 : 6
        return VStack(alignment: .leading, spacing: 16) {
            card(title: first
                 ? LilaCopy.localized("第 3 步：滑动关机，冷重启",
                                      "Step 3: slide to power off (cold reboot)")
                 : LilaCopy.localized("第 6 步：冷重启，再插回双实体卡",
                                      "Step 6: cold reboot, then put both SIMs back")) {
                if first {
                    Text(LilaCopy.localized(
                        "按住电源键，滑动关机，等屏幕完全黑掉、手机彻底关机后，再按电源键开机。注意：要用滑动关机，不要用普通「重启」，普通重启不算数，「添加 eSIM」入口可能出不来。",
                        "Hold the power button, slide to power off, wait until the phone is fully off, then turn it back on. Use slide-to-power-off, not a plain restart: a plain restart does not count and the Add eSIM entry may not appear."))
                        .font(.subheadline)
                    confirmToggle(3, label: LilaCopy.localized("我已经滑动关机，并重新开机了",
                                                               "I slid to power off and turned the phone back on"))
                } else {
                    Text(LilaCopy.localized(
                        "再滑动关机冷重启一次，然后把两张实体卡插回卡托。开机后确认两张实体卡都能识别、信号正常；之前写好的 eSIM 会保留，不会被清掉。提醒：恢复后副卡偶尔可能读不出来，同时在线的线路上限是 2 条。",
                        "Slide to power off once more, then put both physical SIMs back. After it boots, check both SIMs are recognised with signal; the eSIMs you wrote stay and are not erased. Note: occasionally the secondary SIM may not read after a restore, and at most 2 lines can be online at once."))
                        .font(.subheadline)
                    confirmToggle(6, label: LilaCopy.localized("已经冷重启，两张实体卡插回去了，也都能识别",
                                                               "Cold reboot done, both SIMs are back in and recognised"))
                }
            }
            HStack {
                backButton(); Spacer()
                if first {
                    nextButton(enabled: confirmed.contains(3))
                } else {
                    nextButton(enabled: confirmed.contains(6),
                               label: LilaCopy.localized("完成", "Finish"))
                }
            }
        }
    }

    // MARK: - Step 4: add eSIMs one by one

    private var addPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card(title: LilaCopy.localized("第 4 步：一张一张添加 eSIM",
                                           "Step 4: add your eSIMs one by one")) {
                Text(LilaCopy.localized(
                    "打开系统「设置 → 蜂窝网络」，应该能看到「添加 eSIM」。点它，扫运营商给的二维码，一张写完再写下一张，不要急。\n扫码时如果被位置校验拦下：先开飞行模式，再连上 Wi-Fi，并挂一个海外节点，然后重新扫。\n看不到「添加 eSIM」入口：多半是卡托没拔空，或者上一步不是滑动关机冷重启，回去检查这两点。",
                    "Open Settings → Cellular. You should see Add eSIM. Tap it and scan the carrier's QR code, one card at a time.\nIf a location check blocks the scan: turn on Airplane Mode, connect to Wi-Fi, route through an overseas node, then scan again.\nNo Add eSIM entry: usually the tray was not empty, or the last reboot was not a slide-to-power-off cold reboot. Go back and check those two."))
                    .font(.subheadline)
                confirmToggle(4, label: LilaCopy.localized("要写的 eSIM 都添加完了，都出现在蜂窝套餐列表里",
                                                           "All eSIMs are added and appear in the cellular plan list"))
            }
            HStack { backButton(); Spacer(); nextButton(enabled: confirmed.contains(4)) }
        }
    }

    // MARK: - Step 5: restore original values (real write + read-back)

    private var restorePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card(title: LilaCopy.localized("第 5 步：把「附加选项」恢复原值",
                                           "Step 5: restore Additional Options to the original values")) {
                Text(LilaCopy.localized(
                    "卡写完了，把第 2 步打开的「附加选项」关回去、恢复成原来的值。点下面的按钮，紫序会走真正的恢复写路，写完回读核对。已经写好的 eSIM 会保留，不会被清掉。回读不一致就会停在这一步，把真实原因告诉你。",
                    "The cards are written; now turn Additional Options back off and restore the original values. The button below runs the real restore write path and verifies by read-back. eSIMs already written stay and are not erased. If the read-back does not match, the wizard stops here with the real reason."))
                    .font(.subheadline)
                if currentFlags != nil && currentFlags != .enabled && !model.canRestoreCacheOption {
                    Label(LilaCopy.localized("回读结果：「附加选项」已经是原值，可以继续。",
                                             "Read-back: Additional Options are already back at the original values."),
                          systemImage: "checkmark.circle").foregroundStyle(.green)
                } else {
                    Button {
                        Task { await restoreAdditionalOptions() }
                    } label: {
                        if isActing { ProgressView() }
                        Text(LilaCopy.localized("停用附加选项并恢复原值", "Disable and restore original values"))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isActing || model.isBusy || model.snapshot == nil)
                }
                if let actionNote {
                    Text(actionNote).font(.caption)
                        .foregroundStyle(actionFailed ? .red : .secondary)
                }
            }
            HStack {
                backButton(); Spacer()
                nextButton(enabled: currentFlags != nil && currentFlags != .enabled
                           && !model.canRestoreCacheOption && !isActing)
            }
        }
    }

    private func restoreAdditionalOptions() async {
        isActing = true
        actionNote = nil
        actionFailed = false
        defer { isActing = false }
        await model.restoreCacheOption()
        // Read-back: committed flags must equal the recorded
        // originals and nothing may remain staged for restore.
        var restored: CachedOptionFlags?
        if let doc = model.snapshot?.document {
            restored = try? DeviceCacheOptions.flags(in: doc)
        }
        var original: CachedOptionFlags?
        if let snapshot = model.snapshot {
            original = try? snapshot.originalCachedOptionFlags()
        }
        if let restored, let original, restored == original,
           model.cacheOptionChoice == .keep {
            actionNote = LilaCopy.localized("已恢复并回读确认：「附加选项」已回到原值。",
                                            "Restored and verified by read-back: Additional Options are back at the original values.")
        } else {
            actionFailed = true
            actionNote = model.message
                ?? LilaCopy.localized("回读不一致：原值没有真正恢复，已停在这一步，没有继续。",
                                      "Read-back mismatch: the original values were not actually restored. Stopped here.")
        }
    }

    // MARK: - Done

    private var donePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card(title: LilaCopy.localized("写卡完成", "Done")) {
                Label(LilaCopy.localized("双实体卡 + 已写的 eSIM 都应该在「设置 → 蜂窝网络」里能看到。",
                                         "Both physical SIMs and the eSIMs you wrote should now appear under Settings → Cellular."),
                      systemImage: "checkmark.circle").foregroundStyle(.green)
                Text(LilaCopy.localized(
                    "再提醒一次：地区代码（LL）这次没有动，它只和 Apple 智能（国行强开）有关；销售地区也没有改。以后升级系统后，新的 eSIM 能否写入要看当时的访问通道是否可用，先回到向导首页自检确认；已经写好的可能还能用，但不保证，所以别急着升级系统。",
                    "Reminder: the region code (LL) was not touched — it only concerns Apple Intelligence on China models — and neither was the sales region. After a future iOS upgrade, whether new eSIMs can be added depends on whether an access channel is available then — check the wizard's first page first. Ones already written may keep working but that is not guaranteed, so do not rush to update iOS."))
                    .font(.subheadline)
            }
            HStack {
                backButton()
                Spacer()
                Button(LilaCopy.localized("重新开始", "Start over")) {
                    step = 0
                    confirmed = []
                    actionNote = nil
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
