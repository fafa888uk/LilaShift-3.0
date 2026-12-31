// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// Shared feature cards; the application window is hosted only by AuroraRootView.
import SwiftUI
import UniformTypeIdentifiers
import NetworkHubCore

/// Region write mode selector shared by the China Unlock and China
/// eSIM Unlock cards: region-code-only is the default and the
/// historical one-tap behavior; Full US is an explicit opt-in that
/// also stages the sales-region suffix, and shows the risk warning
/// while it is selected. The US regulatory model number is a
/// separate switch of its own (default off since 2026-12-26: it is
/// a hardware-identity field and Apple Intelligence does not need
/// it), shown under Full US with its own warning, plus a note when
/// this device has no verified US model, in which case no model
/// number is written either way.
private struct ChinaUnlockRegionModeRow: View {
    @EnvironmentObject private var model: GestaltManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("Region Mode"), selection: Binding(
                get: { model.chinaUnlockRegionMode },
                set: { model.setChinaUnlockRegionMode($0) }
            )) {
                ForEach(ChinaUnlockRegionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("china-unlock-region-mode")
            if model.chinaUnlockRegionMode == .fullUS {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(L("Full US also changes the sales region. If the sales suffix does not match the hardware, the system may rebuild the entire device configuration cache from factory values at restart, and this change and all previous ones will be lost. China-model dual-SIM may also be affected. Region Code Only has none of these risks."))
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Toggle(isOn: Binding(
                    get: { model.chinaUnlockIncludesUSModel },
                    set: { model.setChinaUnlockIncludesUSModel($0) }
                )) {
                    Text(L("Also write the US model number"))
                        .font(.subheadline)
                }
                .accessibilityIdentifier("china-unlock-us-model")
                if model.chinaUnlockIncludesUSModel {
                    Text(L("The model number is a hardware-identity field. One that does not match the hardware can affect identity-bound services (Face ID, iMessage and FaceTime activation) and can make the system rebuild the whole cache at restart. Apple Intelligence does not need it, so it is off by default."))
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if model.hasDocument && model.chinaUnlockUSModelPreset == nil {
                    Text(L("This device's model is not in the supported table, so Full US will not write a model number."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The dedicated rule set for the unlock wizard's model
/// download step: Apple's service domains go through the VPN,
/// everything else stays direct, so only the model download
/// leaves the country — the user's other traffic is untouched.
/// Coverage note: the suffix rules cover every *.apple.com
/// host (activation, MobileAsset and update servers alike)
/// plus Apple's content/compute domains that live outside
/// apple.com. Whether that covers 100% of the real download
/// endpoints can only be proven on a device mid-download; the
/// wizard copy never promises more than "model traffic goes
/// through the VPN".
enum AIDownloadRules {
    static let text = """
    DOMAIN-SUFFIX,apple.com,PROXY
    DOMAIN-SUFFIX,aaplimg.com,PROXY
    DOMAIN-SUFFIX,cdn-apple.com,PROXY
    DOMAIN-SUFFIX,apple-cloudcompute.com,PROXY
    DOMAIN-SUFFIX,icloud.com,PROXY
    DOMAIN-SUFFIX,icloud-content.com,PROXY
    FINAL,DIRECT
    """
}

struct ChinaUnlockCard: View {
    let onReviewChanges: () -> Void
    @EnvironmentObject private var model: GestaltManager
    // Beginner checklist state. Every switch starts at its
    // recommended position, so a first-time user can apply without
    // changing anything; the region code is forced on whenever any
    // AI item is selected, because AI will not come up without it.
    // The checklist is persisted (@AppStorage, audit P3-6): it
    // used to be plain @State, so leaving the page or an app
    // restart silently reset every switch to the recommended
    // position and the user could apply a combination they did
    // not choose.
    @AppStorage("chinaUnlockChecklist.includeESIM.v1") private var includeESIM = true
    @AppStorage("chinaUnlockChecklist.includeRegion.v1") private var includeRegion = true
    /// The region the region step writes. Same storage key as
    /// `ChinaUnlockRegionChoice`, so the eSIM+region preset
    /// follows the same choice. US (LL) unless changed.
    @AppStorage(ChinaUnlockRegionChoice.userDefaultsKey) private var regionChoiceID = ChinaUnlock.regionCodeID
    @AppStorage("chinaUnlockChecklist.aiSelection.v1") private var aiSelectionStored =
        ChinaUnlock.recommendedAIIDs.sorted().joined(separator: ",")
    /// The wizard's step-three completion, recorded once when
    /// the user disconnects after the model download (audit
    /// P3-7) so the finished step stays visible as finished.
    @AppStorage("chinaUnlockWizard.step3Done.v1") private var wizardStep3Done = false
    private var aiSelection: Set<String> {
        aiSelectionStored.isEmpty ? [] : Set(aiSelectionStored.split(separator: ",").map(String.init))
    }
    private func setAISelected(_ id: String, _ on: Bool) {
        var next = aiSelection
        if on { next.insert(id) } else { next.remove(id) }
        aiSelectionStored = next.sorted().joined(separator: ",")
    }
    @State private var wizardNodeID: UUID?

    private var regionForced: Bool {
        !aiSelection.isEmpty && !model.isNativeAppleIntelligence
    }

    private var currentSelection: ChinaUnlockSelection {
        ChinaUnlockSelection(
            includeESIM: includeESIM,
            includeRegionCode: includeRegion || regionForced,
            aiCapabilityIDs: model.isNativeAppleIntelligence ? [] : aiSelection,
            regionCodeID: regionChoiceID)
    }

    private var chosenRegionPreset: RegionPreset {
        RegionPreset.all.first { $0.id == regionChoiceID }
            ?? RegionPreset.all.first { $0.id == ChinaUnlock.regionCodeID }!
    }

    var body: some View {
        let enabledAI = model.chinaUnlockEnabledAICapabilityIDs
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            HStack(spacing: GlassTokens.rowSpacing) {
                GlassIconPedestal(systemImage: "lock.open.fill", tint: .gestaltAccent, size: GlassTokens.iconSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("China Unlock"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(L("Set up eSIM, region code and Apple Intelligence in one tap."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            // Native Apple Intelligence hardware already enables the
            // seven AI presets: one-tap stages eSIM and region code
            // only, and the AI column below reads Native.
            if model.isNativeAppleIntelligence {
                Text(L("Apple Intelligence is already enabled natively — one-tap stages eSIM and region code only."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 0) {
                statusColumn(title: "eSIM", value: esimStatus ?? L("Not read yet"))
                Divider().frame(height: 36).background(Color.primary.opacity(0.12))
                statusColumn(title: L("Region Code"), value: model.previewRegionCode ?? L("Not read yet"))
                Divider().frame(height: 36).background(Color.primary.opacity(0.12))
                statusColumn(title: L("Apple Intelligence"), value: aiStatusText)
            }

            ChinaUnlockRegionModeRow()

            if model.hasDocument {
                unlockChecklist
            }

            if model.hasDocument {
                if !model.stagedChinaUnlockSelection.isEmpty && model.changeCount > 0 {
                    Button(L("Review Changes")) { onReviewChanges() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    Button(L("Restore pre-unlock state")) { stageChanges(restoring: true) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                        .frame(maxWidth: .infinity)
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                } else if model.isChinaUnlockedInPreview {
                    Button(L("Restore pre-unlock state")) { stageChanges(restoring: true) }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                } else {
                    Button(LilaCopy.localized("应用所选项目", "Apply Selected Items")) { stageChanges(restoring: false) }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(model.isBusy || currentSelection.isEmpty
                                  || (currentSelection.includeESIM && model.previewESIMFlags == nil))
                        .opacity(model.isBusy || currentSelection.isEmpty
                                 || (currentSelection.includeESIM && model.previewESIMFlags == nil) ? 0.5 : 1)
                }

                if model.previewESIMFlags == nil && currentSelection.includeESIM {
                    Text(model.cacheLayoutError ?? L("eSIM settings are unavailable. You can still configure region and AI under Intelligence."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if model.previewESIMFlags == nil {
                    Text(LilaCopy.localized("eSIM 这台机器读不到，已按你的选择跳过它；地区和 AI 照常。",
                                            "eSIM cannot be read on this device and is skipped, as you chose; region and AI still apply."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L(model.sourceIsDevice
                           ? "Review the changes, apply them, then restart the device."
                           : "This edits the opened file in LilaShift. Export it to save a copy; the system file is not changed."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button(L(model.isBusy ? "Reading…" : "Read Device")) {
                    Task { await model.connect() }
                }
                .buttonStyle(GlassPrimaryButtonStyle())
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.5 : 1)
                Text(L("Read the device before choosing a preset."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if showDownloadWizard {
                Divider()
                downloadWizard
            }
        }
            .padding(GlassTokens.cardPadding)
        }
    }

    private var esimStatus: String? {
        guard model.hasDocument else { return nil }
        guard let flags = model.previewESIMFlags else { return L("Unsupported") }
        return L(flags == .enabled ? "Configured" : "Not Configured")
    }

    /// The Apple Intelligence status: Native on hardware that
    /// natively supports it (the seven presets are skipped, not
    /// staged), otherwise the enabled count out of seven.
    private var aiStatusText: String {
        guard model.hasDocument else { return L("Not read yet") }
        if model.isNativeAppleIntelligence { return L("Native") }
        return "\(model.chinaUnlockAIEnabledCount)/\(ChinaUnlock.aiCapabilities.count)"
    }

    private func statusColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func stageChanges(restoring: Bool) {
        let staged = restoring ? model.restoreChinaUnlock() : model.stageChinaUnlock(selection: currentSelection)
        if staged && model.changeCount > 0 { onReviewChanges() }
    }

    // MARK: Beginner checklist

    private var unlockChecklist: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LilaCopy.localized("解锁项目", "Unlock Items"))
                    .font(.subheadline.weight(.semibold))
                Text(LilaCopy.localized("开关已经按推荐摆好，不懂就别动，直接点下面的「应用所选项目」。",
                                        "The switches are already at their recommended positions — if unsure, change nothing and tap Apply Selected Items below."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            checklistRow(
                title: "eSIM",
                tag: LilaCopy.localized("按需开启", "As needed"), tagTint: .orange,
                note: LilaCopy.localized("国行机插外国卡、用 eSIM 才需要；不是国行可以关掉，开着也无害。",
                                         "Only needed on a China model with a foreign SIM or eSIM; safe to leave on, fine to turn off otherwise."),
                isOn: $includeESIM)

            checklistRow(
                title: L("Region Code"),
                tag: LilaCopy.localized("推荐开启", "Recommended"), tagTint: .green,
                note: regionForced
                    ? LilaCopy.localized("开 AI 必须先改这个，已随 AI 项目自动打开。只改地区码，不改机型，双卡不受影响。",
                                         "AI needs this first, so it turns on automatically with the AI items. Region code only — the model is untouched and dual SIM is unaffected.")
                    : LilaCopy.localized("把地区码改成 \(chosenRegionPreset.code)。只改地区码，不改机型，双卡不受影响。",
                                         "Sets the region code to \(chosenRegionPreset.code). Region code only — the model is untouched and dual SIM is unaffected."),
                isOn: regionForced ? .constant(true) : $includeRegion,
                disabled: regionForced)

            if includeRegion || regionForced {
                // Region choice for the step above: US (LL) is
                // the default and the one AI/eSIM eligibility
                // needs; any other preset can be picked here and
                // is written through the same region path.
                Picker(LilaCopy.localized("地区", "Region"), selection: $regionChoiceID) {
                    ForEach(RegionPreset.all.filter { $0.id != "keep" }) { preset in
                        Text("\(L(preset.title)) · \(preset.code)").tag(preset.id)
                    }
                }
                .pickerStyle(.menu)
                if regionForced && regionChoiceID != ChinaUnlock.regionCodeID {
                    Text(LilaCopy.localized("提醒：Apple 智能与 eSIM 资格认的是美国 LL；选了其他地区，地区码照常写入，但 AI 项目不会因此生效。",
                                            "Note: Apple Intelligence and eSIM eligibility key on US (LL). Another region is written as chosen, but the AI items will not take effect from it."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if model.isNativeAppleIntelligence {
                Text(LilaCopy.localized("这台机器原生支持 Apple Intelligence，下面七项不用设置。",
                                        "This device supports Apple Intelligence natively; the seven items below need no setup."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(ChinaUnlock.aiCapabilities) { capability in
                    let guidance = Self.aiGuidance(capability.id)
                    checklistRow(
                        title: L(capability.title),
                        tag: guidance.tag, tagTint: guidance.tint,
                        note: guidance.note,
                        isOn: Binding(
                            get: { aiSelection.contains(capability.id) },
                            set: { on in setAISelected(capability.id, on) }))
                }
            }
        }
    }

    private func checklistRow(title: String, tag: String, tagTint: Color, note: String,
                              isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title).font(.subheadline.weight(.medium))
                Text(tag)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(tagTint.opacity(0.15), in: Capsule())
                    .foregroundStyle(tagTint)
                Spacer()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .disabled(disabled)
            }
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }

    private static func aiGuidance(_ id: String) -> (tag: String, tint: Color, note: String) {
        switch id {
        case "ai":
            return (LilaCopy.localized("推荐开启", "Recommended"), .green,
                    LilaCopy.localized("总开关。不开它，下面几项开了也不算数。",
                                       "The master switch — without it, the items below do not count."))
        case "siriAIMode":
            return (LilaCopy.localized("推荐开启", "Recommended"), .green,
                    LilaCopy.localized("让 Siri 用新版 AI 模式。这里不改机型身份，面容不受影响。",
                                       "Puts Siri into the new AI mode. No identity change here, so Face ID is unaffected."))
        case "audioIntelligence":
            return (LilaCopy.localized("推荐开启", "Recommended"), .green,
                    LilaCopy.localized("录音、通话里的智能摘要这类音频 AI。",
                                       "Audio AI such as smart summaries for recordings and calls."))
        case "personalTranslator":
            return (LilaCopy.localized("推荐开启", "Recommended"), .green,
                    LilaCopy.localized("个人翻译能力，翻译类功能会用到。",
                                       "The personal translator capability that translation features rely on."))
        case "photosCleanUp":
            return (LilaCopy.localized("推荐开启", "Recommended"), .green,
                    LilaCopy.localized("照片里的「清除」修图，就是把路人、杂物抹掉的那个。",
                                       "The Photos Clean Up editor — the one that erases bystanders and clutter."))
        case "handwritingSynthesis":
            return (LilaCopy.localized("按需开启", "As needed"), .orange,
                    LilaCopy.localized("手写笔迹合成，平时不用手写就不用开。",
                                       "Handwriting synthesis; skip it if you never write by hand."))
        case "alwaysListeningSiri":
            return (LilaCopy.localized("默认关", "Off by default"), .secondary,
                    LilaCopy.localized("不用动手、直接喊「嘿 Siri」也能唤醒；更耗电，也一直占着麦克风，想要再开。",
                                       "Wake Siri by voice alone, hands-free; costs battery and keeps the microphone listening — turn it on only if you want that."))
        default:
            return (LilaCopy.localized("按需开启", "As needed"), .orange, "")
        }
    }

    // MARK: Download wizard (steps two and three)

    /// The wizard appears once the unlock is actually in effect
    /// on the read-back device state and nothing is staged: that
    /// is the "applied and restarted" moment, which is exactly
    /// when the customer needs the VPN step next.
    private var showDownloadWizard: Bool {
        model.hasDocument && model.isChinaUnlockedInPreview
            && model.stagedChinaUnlockSelection.isEmpty && model.changeCount == 0
    }

    private var downloadWizard: some View {
        let hub = NetworkHubSession.shared
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Color.gestaltAccent)
                Text(LilaCopy.localized("第二步：连 VPN 下载模型", "Step 2: Connect the VPN and download the models"))
                    .font(.subheadline.weight(.semibold))
            }
            Text(LilaCopy.localized("解锁已经生效。连上 VPN 后，去系统设置打开 Apple Intelligence，模型会自动下载。只有苹果下载模型的流量走 VPN，其他流量直连，不影响正常上网。下不动的时候关掉 Wi-Fi、改用数据流量再试。",
                                    "The unlock is in effect. With the VPN connected, open Apple Intelligence in Settings and the models download automatically. Only Apple's model-download traffic goes through the VPN; everything else stays direct. If the download stalls, turn Wi-Fi off and retry on cellular."))
                .font(.caption)
                .foregroundStyle(.secondary)

            if hub.tunnel.state == .connected {
                Label(LilaCopy.localized("VPN 已连接，可以去系统设置看下载进度了。", "VPN is connected — check the download progress in Settings."), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.green)
                // Step three as its own block (audit P3-7): it
                // used to be a sentence inside the step-two text
                // with no heading and no completion record, so
                // the flow just fell back to the start state when
                // the VPN disconnected.
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.gestaltAccent)
                    Text(LilaCopy.localized("第三步：下载完成后恢复身份并断开", "Step 3: After the download, restore the identity and disconnect"))
                        .font(.subheadline.weight(.semibold))
                }
                Text(LilaCopy.localized("下完后回伪装页恢复原始身份（用过伪装的话），面容会回来，AI 保留。最后回到这里断开 VPN。",
                                        "When the download finishes, restore the original identity on the spoof page (if you spoofed): Face ID comes back and AI stays. Then disconnect the VPN here."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(LilaCopy.localized("下载完成，断开 VPN", "Done downloading — disconnect VPN")) {
                    wizardStep3Done = true
                    hub.tunnel.stop()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.gestaltAccent)
                .frame(maxWidth: .infinity)
            } else if hub.tunnel.state == .connecting || hub.tunnel.busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(LilaCopy.localized("正在连接…", "Connecting…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                if hub.model.nodes.isEmpty {
                    Text(LilaCopy.localized("还没有可用节点：先到「网络」页导入订阅或选一个节点，再回到这里连接。内置免费订阅的节点也能用。",
                                            "No node is available yet: import a subscription or pick a node on the Network page first, then come back here to connect. The built-in free subscription's nodes work too."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker(LilaCopy.localized("下载节点", "Download node"), selection: Binding(
                        get: { wizardNodeID ?? hub.model.nodes.first?.id },
                        set: { wizardNodeID = $0 }
                    )) {
                        ForEach(hub.model.nodes) { node in
                            Text(node.displayName).tag(Optional(node.id))
                        }
                    }
                    Button(LilaCopy.localized("连接 VPN 并开始下载", "Connect VPN and start downloading")) {
                        connectAIDownloadVPN()
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                }
                if let error = hub.tunnel.error, !error.isEmpty {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if hub.tunnel.state == .unsupported {
                    Text(LilaCopy.localized("这个安装包没有 VPN 隧道权限，连不了 VPN；请用带隧道权限的签名包安装紫序。",
                                            "This install has no VPN tunnel entitlement and cannot connect; install LilaShift with a build signed for the tunnel entitlement."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if wizardStep3Done {
                Label(LilaCopy.localized("第三步已完成过：模型下载、恢复身份与断开 VPN 都做完了。需要重新下载时再连一次即可。",
                                        "Step 3 was completed before: the download, the identity restore and the VPN disconnect are all done. Connect again only if you need to download once more."),
                      systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .onAppear {
            hub.model.open()
            Task { await hub.tunnel.load() }
        }
    }

    private func connectAIDownloadVPN() {
        let hub = NetworkHubSession.shared
        guard let node = hub.model.nodes.first(where: { $0.id == wizardNodeID })
            ?? hub.model.nodes.first else { return }
        // Derive from the user's saved settings, changing only
        // mode and node (audit P2-5): `start` remembers what it
        // connects with, so a fresh default settings value here
        // silently reset the DNS and rule sources the user had
        // saved on the Network page. The connection is marked
        // as the wizard's (audit P2-6) so it never arms
        // on-demand and the Network page can banner it as the
        // temporary configuration it is.
        let settings = hub.tunnel.settings.replacingModeAndNode(.rules, node.id)
        Task {
            await hub.tunnel.start(
                settings: settings, node: node, automaticNodes: [],
                rules: AIDownloadRules.text, filter: HubDNSFilter(),
                presetFreeSubscriptionNodeIDs: hub.model.library.presetFreeSubscriptionNodeIDs,
                origin: .unlockWizard)
        }
    }
}

/// Standalone AI-only preset: stages only the seven Apple Intelligence
/// presets (the AI part of the one-tap unlock), without eSIM or region.
/// Not blocked by the eSIM cache layout. Mirrors the one-tap card.
struct ChinaAIOnlyCard: View {
    let onReviewChanges: () -> Void
    @EnvironmentObject private var model: GestaltManager
    @State private var showsFileImporter = false
    @State private var fileImportOffer: PlistImportOffer?

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            HStack(spacing: GlassTokens.rowSpacing) {
                GlassIconPedestal(systemImage: "sparkles", tint: .gestaltAccent, size: GlassTokens.iconSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("China AI"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(L("Enable the seven Apple Intelligence features on a China-model iPhone."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 0) {
                statusColumn(title: L("Apple Intelligence"), value: aiStatusText)
            }

            if model.hasDocument {
                if model.isNativeAppleIntelligence {
                    // Native hardware already enables all seven presets:
                    // there is nothing to stage, so no Enable button.
                    // Restore stays available when anything reads as
                    // enabled, to undo a change applied earlier.
                    Text(L("Apple Intelligence is already enabled natively on this device — nothing to stage."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if model.chinaUnlockAIEnabledCount > 0 {
                        Button(L("Restore AI")) { stageChanges(restoring: true) }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(model.isBusy)
                            .opacity(model.isBusy ? 0.5 : 1)
                    }
                } else if model.isChinaAIOnlyStaged && model.changeCount > 0 {
                    Button(L("Review Changes")) { onReviewChanges() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    Button(L("Restore AI")) { stageChanges(restoring: true) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                        .frame(maxWidth: .infinity)
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                } else {
                    let restoring = model.isChinaAIOnlyApplied
                    Button(L(restoring ? "Restore AI" : "Enable China AI")) { stageChanges(restoring: restoring) }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                }

                Text(L(model.sourceIsDevice
                       ? "Review the changes, apply them, then restart the device."
                       : "This edits the opened file in LilaShift. Export it to save a copy; the system file is not changed."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                if let profile = model.publicProfile {
                    profileRows(profile)
                }
                if let note = model.deviceAccessNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button(L(model.isBusy ? "Reading…" : "Read Device Status")) {
                    Task { await model.refreshDeviceAccess() }
                }
                .buttonStyle(GlassPrimaryButtonStyle())
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.5 : 1)
                Button(L("Import MobileGestalt File")) { showsFileImporter = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.gestaltAccent)
                    .frame(maxWidth: .infinity)
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.5 : 1)
                Text(L("Public device info comes from system APIs. Document features need this device's MobileGestalt plist — import it here, or share it to LilaShift from Files."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
            .padding(GlassTokens.cardPadding)
        }
        .sheet(isPresented: $showsFileImporter) {
            CopyDocumentPicker { url in
                Task {
                    if let offer = await model.prepareFileImport(url) { fileImportOffer = offer }
                }
            }
        }
        .alert(L("Import Plist"), isPresented: Binding(
            get: { fileImportOffer != nil },
            set: { if !$0 { fileImportOffer = nil } })) {
            Button(L("Cancel"), role: .cancel) { fileImportOffer = nil }
            Button(L("Import")) {
                guard let offer = fileImportOffer else { return }
                fileImportOffer = nil
                Task { await model.acceptImport(offer) }
            }
        } message: {
            Text(verbatim: (fileImportOffer?.name ?? "") + "\n\n" + (fileImportOffer?.verificationText ?? ""))
        }
        .task {
            if model.publicProfile == nil { await model.refreshDeviceAccess() }
        }
    }

    /// The Apple Intelligence status: Native on hardware that
    /// natively supports it (there is nothing to stage), otherwise
    /// the enabled count out of seven.
    private var aiStatusText: String {
        if model.hasDocument {
            if model.isNativeAppleIntelligence { return L("Native") }
            return "\(model.chinaUnlockAIEnabledCount)/\(ChinaUnlock.aiCapabilities.count)"
        }
        // Native eligibility is a hardware fact: tier A answers it
        // without any document. The seven feature states still need a
        // document, so they stay "Not read yet" until one is opened.
        if let native = model.publicProfile?.nativeAppleIntelligence, native { return L("Native") }
        return L("Not read yet")
    }

    /// Tier A public facts, each measured on this device. Values the
    /// system does not expose render as Unknown — never a guess.
    @ViewBuilder
    private func profileRows(_ profile: PublicDeviceProfile) -> some View {
        let systemText = [profile.systemVersion, profile.systemBuild.map { "(\($0))" }]
            .compactMap { $0 }.joined(separator: " ")
        VStack(alignment: .leading, spacing: 4) {
            profileRow(L("Device"), profile.productType ?? L("Unknown"))
            profileRow(L("System"), systemText.isEmpty ? L("Unknown") : systemText)
            profileRow(L("Native Apple Intelligence"),
                       profile.nativeAppleIntelligence.map { $0 ? L("Supported") : L("Not supported") } ?? L("Unknown"))
            profileRow(L("Live probe — AI enabled"),
                       model.liveAIEnabled.map { $0 ? L("Enabled") : L("Not enabled") } ?? L("Unknown"))
        }
    }

    private func profileRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
        }
    }

    private func statusColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func stageChanges(restoring: Bool) {
        let staged = restoring ? model.restoreChinaAIOnly() : model.stageChinaAIOnly()
        if staged && model.changeCount > 0 { onReviewChanges() }
    }
}

/// 「老机型 AI 实验开启」: the reviewed identity experiment for
/// devices older than the iPhone 15 Pro. Shown only on a live
/// device document whose PHYSICAL hardware is not natively
/// AI-capable (kernel identity, never the spoofable cache value).
/// One tap runs the whole flow — pre-flow record, standard backup,
/// and the write through the narrow identity transaction — and the
/// same card carries both restore entries, so the way back is
/// visible before the way in is taken. Copy is deliberately plain:
/// what it does, what can break, and that an entry appearing in
/// Settings is not proof any feature works.
struct LegacyAIExperimentCard: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var confirmsApply = false
    @State private var confirmsRollback = false
    @State private var confirmsDiscardPrepared = false
    @State private var confirmsDiscardUnresolved = false

    private var record: LegacyAIExperimentRecord? { model.legacyAIExperimentRecord }
    private var physicalName: String {
        guard let physical = model.legacyAIPhysicalIdentity else { return "—" }
        let name = R2DeviceSupportTable.entry(forProductType: physical.product)?.marketingName
        return name.map { "\($0)（\(physical.product)）" } ?? physical.product
    }
    private var cacheName: String {
        model.preview?.extra[GestaltKeys.productType] as? String ?? "—"
    }

    var body: some View {
        if model.hasDocument, model.sourceIsDevice, model.legacyAIExperimentTargetsThisDevice {
            GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
                VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
                    HStack(spacing: GlassTokens.rowSpacing) {
                        GlassIconPedestal(systemImage: "flask.fill", tint: .orange, size: GlassTokens.iconSize)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(LilaCopy.localized("老机型 AI 实验开启", "Legacy-Device AI Experiment"))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(LilaCopy.localized("实验", "EXPERIMENT"))
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                            Text(LilaCopy.localized("把本机伪装成 iPhone 15 Pro，尝试开启 Apple Intelligence。", "Report this device as an iPhone 15 Pro and try to enable Apple Intelligence."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        infoRow(LilaCopy.localized("真实机型", "Real model"), physicalName)
                        infoRow(LilaCopy.localized("当前报告机型", "Reported model"), cacheName)
                        infoRow(LilaCopy.localized("目标机型", "Target model"), "iPhone 15 Pro")
                    }

                    Text(LilaCopy.localized("这是实验功能，不保证 Apple Intelligence 可以使用：模型能否下载、功能能否运行，还取决于系统资格判断与苹果服务器。设置里出现入口、出现开关或开始下载，都不等于已经开启成功。", "This is an experiment and does not guarantee Apple Intelligence will work: whether models download and features run also depends on the system's own eligibility checks and Apple's servers. An entry or a switch appearing in Settings is not proof of success."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(LilaCopy.localized("伪装期间，iMessage 与 FaceTime 可能无法激活，面容 ID 与听写可能异常；伪装状态下不要升级系统。出现异常先在本卡恢复身份，不要重复写入。", "While spoofed, iMessage and FaceTime may fail to activate, and Face ID and dictation may misbehave. Do not update the system while spoofed. If anything misbehaves, restore the identity from this card instead of writing again."))
                        .font(.footnote)
                        .foregroundStyle(.red)

                    actions
                }
                .padding(GlassTokens.cardPadding)
            }
            .confirmationDialog(
                LilaCopy.localized("确认开启实验？", "Start the experiment?"),
                isPresented: $confirmsApply, titleVisibility: .visible
            ) {
                Button(LilaCopy.localized("开启实验", "Start Experiment")) {
                    Task { await model.applyLegacyAIExperiment() }
                }
                Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(LilaCopy.localized("将写入：地区 LL、七个 AI 键，以及 iPhone 15 Pro 的机型身份（机型、主板、芯片）。不会写监管型号、销售后缀与 eSIM 标志。开启前会自动保存完整备份与原始身份记录。伪装期间 iMessage / FaceTime 可能无法激活，面容 ID 与听写可能异常，伪装状态下不要升级系统。", "This writes: region LL, the seven AI keys, and the iPhone 15 Pro identity (model, board, chip). It never writes the model number, the sales suffix or the eSIM flags. A full backup and the original identity record are saved first. While spoofed, iMessage / FaceTime may fail to activate, Face ID and dictation may misbehave, and the system must not be updated."))
            }
            .confirmationDialog(
                LilaCopy.localized("确认全部回滚？", "Roll back everything?"),
                isPresented: $confirmsRollback, titleVisibility: .visible
            ) {
                Button(LilaCopy.localized("全部回滚", "Roll Back Everything"), role: .destructive) {
                    Task { await model.rollbackLegacyAIExperiment() }
                }
                Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(LilaCopy.localized("只回滚本实验改过的内容：身份、地区与七个 AI 键回到开启前的值。你在本实验之外自己改过的设置不会被动。", "Only what this experiment changed is rolled back: identity, region and the seven AI keys return to their pre-experiment values. Anything you changed outside this experiment is untouched."))
            }
            .confirmationDialog(
                LilaCopy.localized("确认放弃这条准备记录？", "Discard this prepared record?"),
                isPresented: $confirmsDiscardPrepared, titleVisibility: .visible
            ) {
                Button(LilaCopy.localized("放弃记录", "Discard Record"), role: .destructive) {
                    model.discardLegacyAIExperimentRecord()
                }
                Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(LilaCopy.localized("只删除这条实验记录文件：不改动设备数据，也不删除备份库里的完整备份。核对结果显示上一轮写入没有生效；若你不确定，先不要放弃——重启后重新读取设备，再核对一次。", "This deletes only the experiment record file: it changes no device data and does not delete the full backups in the library. The check showed the previous write did not land; if you are unsure, do not discard — restart, re-read the device, and check again."))
            }
            .confirmationDialog(
                LilaCopy.localized("确认删除这条实验记录？", "Delete this experiment record?"),
                isPresented: $confirmsDiscardUnresolved, titleVisibility: .visible
            ) {
                Button(LilaCopy.localized("删除记录", "Delete Record"), role: .destructive) {
                    model.discardLegacyAIExperimentRecord()
                }
                Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(LilaCopy.localized("这条记录当前无法读取，删除后将失去它包含的原始身份信息；备份库里的完整备份不受影响。删除记录不会恢复伪装中的身份——若设备仍在伪装，请先从备份恢复身份。确定要删除时才继续。", "This record cannot be read; deleting it loses the original-identity information it holds. The full backups in the library are unaffected. Deleting the record does not undo a spoofed identity — if the device is still spoofed, restore the identity from a backup first. Continue only if you are sure."))
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let issue = model.legacyAIExperimentRecordIssue {
            recordIssueActions(issue)
        } else if record?.phase == .prepared {
            preparedActions
        } else {
            phaseActions
        }
    }

    /// A record file is present but this build cannot consume it:
    /// the read-only diagnosis is shown, a still-spoofed device
    /// gets an explicit warning (deleting the record would NOT
    /// restore the identity), and deletion is offered only as an
    /// explicitly confirmed last resort.
    @ViewBuilder
    private func recordIssueActions(_ issue: String) -> some View {
        Text(LilaCopy.localized("当前状态：实验记录异常，需要先处理。", "State: the experiment record needs attention first."))
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.primary)
        Text(issue)
            .font(.footnote)
            .foregroundStyle(.secondary)
        if model.legacyAIDeviceReadsSpoofed {
            Text(LilaCopy.localized("设备当前报告的机型仍是目标机型，身份可能仍处于伪装状态。删除记录不会恢复身份；请先从备份恢复原始身份。", "The device still reports the target model, so the identity may still be spoofed. Deleting the record will not restore it; restore the original identity from a backup first."))
                .font(.footnote)
                .foregroundStyle(.red)
        }
        Button(LilaCopy.localized("删除这条无法读取的记录", "Delete This Unreadable Record")) { confirmsDiscardUnresolved = true }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity)
            .disabled(model.isBusy)
            .opacity(model.isBusy ? 0.5 : 1)
    }

    /// A leftover prepared record: its write outcome is unknown,
    /// so the only way forward is checking it against the device.
    /// The discard entry appears only after the check proves the
    /// write did not land, and always behind a confirmation.
    @ViewBuilder
    private var preparedActions: some View {
        Text(LilaCopy.localized("当前状态：上一次实验留下了一条准备记录，写入结果未知。它不能被直接覆盖，也不能在它之上开始新实验。", "State: the previous run left a prepared record whose write outcome is unknown. It must not be overwritten, and no new experiment may start on top of it."))
            .font(.footnote)
            .foregroundStyle(.secondary)
        Button(LilaCopy.localized("核对上一轮写入是否生效", "Check Whether the Previous Write Landed")) {
            model.checkPreparedLegacyAIExperimentRecord()
        }
        .buttonStyle(GlassPrimaryButtonStyle())
        .disabled(model.isBusy)
        .opacity(model.isBusy ? 0.5 : 1)
        if model.legacyAIExperimentPreparedWriteDidNotLand {
            Button(LilaCopy.localized("放弃这条准备记录", "Discard This Prepared Record")) { confirmsDiscardPrepared = true }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity)
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.5 : 1)
        }
    }

    @ViewBuilder
    private var phaseActions: some View {
        switch record?.phase {
        case .applied:
            Text(LilaCopy.localized("当前状态：实验已开启（伪装中）。重启后到系统设置查看入口与模型下载，并逐项实际使用验证。", "State: experiment applied (spoofed). After restarting, check Settings for the entry and the model download, and verify each feature by using it."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(LilaCopy.localized("仅恢复身份（保留 AI）", "Restore Identity Only (Keep AI)")) {
                Task { await model.restoreLegacyAIExperimentIdentity() }
            }
            .buttonStyle(GlassPrimaryButtonStyle())
            .disabled(model.isBusy)
            .opacity(model.isBusy ? 0.5 : 1)
            Button(LilaCopy.localized("全部回滚", "Roll Back Everything")) { confirmsRollback = true }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.gestaltAccent)
                .frame(maxWidth: .infinity)
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.5 : 1)
        case .identityRestored:
            Text(LilaCopy.localized("当前状态：身份已恢复，地区与 AI 键仍保留。重启后复验面容 ID、听写、iMessage，并逐项复测 AI 是否还在。", "State: identity restored; region and AI keys remain. After restarting, re-test Face ID, dictation and iMessage, and re-check whether each AI feature survived."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(LilaCopy.localized("全部回滚", "Roll Back Everything")) { confirmsRollback = true }
                .buttonStyle(GlassPrimaryButtonStyle())
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.5 : 1)
        default:
            if let reason = model.legacyAIExperimentBlockReason {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button(LilaCopy.localized("开启实验（伪装为 iPhone 15 Pro）", "Start Experiment (as iPhone 15 Pro)")) { confirmsApply = true }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.5 : 1)
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
        }
    }
}

/// Standalone Siri AI Mode preset: stages only SiriMode=2 — the
/// single-item switch — without eSIM, region, or the other AI keys.
/// Unlike the AI-only preset this one is allowed on hardware that
/// natively supports Apple Intelligence: an explicit single-item
/// opt-in, with the experimental warning shown on the card.
/// Not blocked by the eSIM cache layout. Mirrors the AI-only card.
struct ChinaSiriAIModeCard: View {
    let onReviewChanges: () -> Void
    @EnvironmentObject private var model: GestaltManager

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            HStack(spacing: GlassTokens.rowSpacing) {
                GlassIconPedestal(systemImage: "waveform", tint: .gestaltAccent, size: GlassTokens.iconSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Siri AI Mode"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(L("Switch Siri to AI mode alone — no eSIM, region, or other AI changes."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 0) {
                statusColumn(title: L("Siri AI Mode"), value: siriAIModeStatusText)
            }

            if model.hasDocument {
                if model.isNativeAppleIntelligence {
                    // Native hardware already runs Siri AI: this
                    // switch is experimental and usually unnecessary
                    // here — but it stays available as an explicit
                    // single-item opt-in, unlike the AI-only preset.
                    Text(L("Apple Intelligence is already enabled natively on this device — Siri AI Mode is experimental and usually unnecessary here."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if model.isChinaSiriAIModeStaged && model.changeCount > 0 {
                    Button(L("Review Changes")) { onReviewChanges() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    Button(L("Restore Siri AI Mode")) { stageChanges(restoring: true) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                        .frame(maxWidth: .infinity)
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                } else {
                    let restoring = model.isChinaSiriAIModeApplied
                    Button(L(restoring ? "Restore Siri AI Mode" : "Enable Siri AI Mode")) { stageChanges(restoring: restoring) }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                }

                Text(L(model.sourceIsDevice
                       ? "Review the changes, apply them, then restart the device."
                       : "This edits the opened file in LilaShift. Export it to save a copy; the system file is not changed."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button(L(model.isBusy ? "Reading…" : "Read Device")) {
                    Task { await model.connect() }
                }
                .buttonStyle(GlassPrimaryButtonStyle())
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.5 : 1)
                Text(L("Read the device before choosing a preset."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
            .padding(GlassTokens.cardPadding)
        }
    }

    /// The SiriMode key state: On when the preview already shows
    /// SiriMode set to 2, Off otherwise. This reports the key, not
    /// whether Siri itself works — on native hardware Siri AI works
    /// with the key absent.
    private var siriAIModeStatusText: String {
        guard model.hasDocument else { return L("Not read yet") }
        return model.isChinaSiriAIModeApplied ? L("On") : L("Off")
    }

    private func statusColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func stageChanges(restoring: Bool) {
        let staged = restoring ? model.restoreChinaSiriAIMode() : model.stageChinaSiriAIMode()
        if staged && model.changeCount > 0 { onReviewChanges() }
    }
}

/// Standalone eSIM+region preset: stages only the eSIM cache flags and
/// the region code US (LL) — the eSIM+region part of the one-tap unlock,
/// without the seven AI presets. Blocked by the eSIM cache layout, exactly
/// like the one-tap. Mirrors the one-tap card.
struct ChinaESIMRegionCard: View {
    let onReviewChanges: () -> Void
    let openPlist: () -> Void
    @EnvironmentObject private var model: GestaltManager

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
            HStack(spacing: GlassTokens.rowSpacing) {
                GlassIconPedestal(systemImage: "simcard.fill", tint: .gestaltAccent, size: GlassTokens.iconSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("China eSIM Unlock"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(L("Enable eSIM and set the region code to US (LL)."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 0) {
                statusColumn(title: "eSIM", value: esimStatus ?? L("Not read yet"))
                Divider().frame(height: 36).background(Color.primary.opacity(0.12))
                statusColumn(title: L("Region Code"), value: model.previewRegionCode ?? L("Not read yet"))
            }

            ChinaUnlockRegionModeRow()

            if model.hasDocument {
                if model.isChinaESIMRegionStaged && model.changeCount > 0 {
                    Button(L("Review Changes")) { onReviewChanges() }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    Button(L("Restore China eSIM Unlock")) { stageChanges(restoring: true) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.gestaltAccent)
                        .frame(maxWidth: .infinity)
                        .disabled(model.isBusy)
                        .opacity(model.isBusy ? 0.5 : 1)
                } else {
                    let restoring = model.isChinaESIMRegionApplied
                    Button(L(restoring ? "Restore China eSIM Unlock" : "Enable China eSIM Unlock")) { stageChanges(restoring: restoring) }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(model.isBusy || model.previewESIMFlags == nil)
                        .opacity(model.isBusy || model.previewESIMFlags == nil ? 0.5 : 1)
                }

                if model.previewESIMFlags == nil {
                    Text(model.cacheLayoutError ?? L("eSIM settings are unavailable. You can still configure region and AI under Intelligence."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L(model.sourceIsDevice
                           ? "Review the changes, apply them, then restart the device."
                           : "This edits the opened file in LilaShift. Export it to save a copy; the system file is not changed."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if model.isBusy {
                ProgressView(L(model.isReading ? "Reading device data…" : "Loading…"))
            } else {
                if model.liveReadBlocked {
                    Text(AL("This installation cannot read the system MobileGestalt file. Import a plist to view its eSIM and region values."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("aurora-esim-read-blocked")
                    Button(L("Import MobileGestalt File"), action: openPlist)
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .accessibilityIdentifier("aurora-esim-import")
                } else {
                    if let note = model.deviceAccessNote {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button(L("Read MobileGestalt")) {
                        Task { await model.connectForAuroraIfNeeded() }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .accessibilityIdentifier("aurora-esim-read")
                    Button(L("Import MobileGestalt File"), action: openPlist)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("aurora-esim-import")
                }
            }
        }
            .padding(GlassTokens.cardPadding)
        }
    }

    private var esimStatus: String? {
        guard model.hasDocument else { return nil }
        guard let flags = model.previewESIMFlags else { return L("Unsupported") }
        return L(flags == .enabled ? "Configured" : "Not Configured")
    }

    private func statusColumn(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func stageChanges(restoring: Bool) {
        let staged = restoring ? model.restoreChinaESIMRegion() : model.stageChinaESIMRegion()
        if staged && model.changeCount > 0 { onReviewChanges() }
    }
}

/// Apple Intelligence readiness checkup (item 4): four factors with live
/// on-device state when the probe can answer, and a one-tap Fix button.
/// Read-only until Fix is tapped: Fix only stages through the normal
/// review flow, and slot repairs go through review + backup + readback.
/// Uses the existing Liquid Glass card and tokens; no new colors.
struct AppleIntelligenceCheckupCard: View {
    let onReviewChanges: () -> Void
    @EnvironmentObject private var model: GestaltManager

    var body: some View {
        Group {
            if let checkup = model.aiReadinessCheckup {
                GlassCard(cornerRadius: GlassTokens.cardRadius) {
                    VStack(alignment: .leading, spacing: GlassTokens.rowSpacing) {
                        HStack(spacing: GlassTokens.rowSpacing) {
                            GlassIconPedestal(systemImage: "sparkles", tint: .gestaltAccent, size: GlassTokens.iconSize)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Apple Intelligence readiness"))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(String(format: L("Ready %d/4"), checkup.readyCount))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        ForEach(checkup.factors, id: \.title) { factor in
                            factorRow(factor)
                        }
                        if !model.aiConflicts.isEmpty {
                            ForEach(model.aiConflicts) { conflict in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                    Text(conflict.detail)
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                        if !checkup.isReady {
                            Button(L("Fix")) {
                                if model.fixAIReadiness() && model.changeCount > 0 { onReviewChanges() }
                            }
                            .buttonStyle(GlassPrimaryButtonStyle())
                            .disabled(model.isBusy)
                            .opacity(model.isBusy ? 0.5 : 1)
                        }
                    }
                    .padding(GlassTokens.cardPadding)
                }
                .task { await model.refreshLiveProbe() }
            }
        }
    }

    private func factorRow(_ factor: AIReadinessFactor) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: factor.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(factor.isReady ? Color.green : Color.orange)
                .font(.subheadline)
            VStack(alignment: .leading, spacing: 2) {
                Text(factor.title)
                    .font(.subheadline.weight(.medium))
                Text(factor.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(liveStatusText(for: factor))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The live line names the probe, not the feature: the AI factor's
    /// probe reads the CacheExtra `ai` key (see `refreshLiveProbe`), so
    /// "on" means the key reads on — it is not proof Apple Intelligence
    /// is actually working on the device.
    private func liveStatusText(for factor: AIReadinessFactor) -> String {
        switch factor.isLiveActive {
        case true: return L("Live probe: on")
        case false: return L("Live probe: off — restart to apply")
        case nil: return L("Live status unknown")
        }
    }
}

/// Read-only "Modified Values" card: lists every field in the
/// live-read document whose current value differs from its recorded
/// original, showing original → current. It stages nothing and writes
/// nothing. A field appears only when both its original and its
/// current value are known and verified; a field with no recorded
/// original is never shown with a made-up original. An empty list
/// after a comparison honestly means no modification was found,
/// because a baseline existed to compare against — but "no recorded
/// originals" is a different, honestly labeled state, never a claim
/// that nothing was modified.
struct ModifiedValuesCard: View {
    @EnvironmentObject private var model: GestaltManager

    var body: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius, tint: GlassTokens.heroTint) {
            VStack(alignment: GlassTokens.cardAlignment, spacing: GlassTokens.cardSpacing) {
                HStack(spacing: GlassTokens.rowSpacing) {
                    GlassIconPedestal(systemImage: "list.bullet", tint: .gestaltAccent, size: GlassTokens.iconSize)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Modified Values"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(L("Fields whose current value differs from the recorded original."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                switch model.modifiedValuesReport {
                case .noDocument:
                    Text(L("Read the device first to see modified values."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button(L(model.isBusy ? "Reading…" : "Read Device")) {
                        Task { await model.connect() }
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.5 : 1)
                case .noRecordedOriginals:
                    Text(L("No recorded originals. Whether anything was modified cannot be determined."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(L("Only changes with a recorded original are listed."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .compared(let rows):
                    if rows.isEmpty {
                        Text(L("No modifications found"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(String(format: L("Modified %d fields"), rows.count))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(rows) { row in
                                // One line per row: name on the left, the
                                // "original → current" value right-aligned,
                                // so all values line up in a column instead
                                // of stacking under each name.
                                HStack(spacing: 8) {
                                    Text(L(row.title))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    HStack(spacing: 4) {
                                        Text(row.originalText)
                                        Text("→")
                                        Text(row.currentText)
                                    }
                                    .font(.subheadline.monospaced())
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                    Text(L("Only changes with a recorded original are listed."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(GlassTokens.cardPadding)
            // Full width: this card has no full-width button, so without
            // this the .leading-aligned parent VStack sized it to its
            // widest text and it rendered noticeably narrower than every
            // other card on the Tools tab.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Presentation groups for the Tools home screen. They regroup the
/// existing presets by task (screen, network, intelligence, charging,
/// iPad, personalization, diagnostics) without changing any preset
/// behavior: each group only filters `Capability.all` and reuses the
/// same staging, restore and review flow.
/// The seven user-visible tool groups on the Tools page (Stage 14:
/// the single user-facing classification). Internal, not private:
/// the mapping tests assert the group routing, and
/// `FeatureCatalog.destination(for:)` must agree with it — see
/// `init(for: FeatureCatalogCategory)` below.
enum ToolGroup: String, CaseIterable, Identifiable {
    case screenLock, networkEsim, intelligenceRegion, chargingButtons, ipadMultitasking, personalization, advancedDiagnostics
    var id: String { rawValue }

    /// The six preset groups shown in the two-column grid on the Tools home.
    static let categories: [ToolGroup] = [.screenLock, .networkEsim, .intelligenceRegion, .chargingButtons, .ipadMultitasking, .personalization]

    /// Maps the upstream preset category used by the simulator preview
    /// launch argument to the matching presentation group.
    /// Stage 14 fix: `.device` used to map to `.networkEsim`, but
    /// that group only holds the two call-audio capabilities
    /// (audioMix, spatialFaceTimeAudio). Six of the eleven `.device`
    /// capabilities live in `.chargingButtons`, which is the
    /// majority group; the remaining three (spatialAudioRecording,
    /// responsiveShutter, hypertensionNotifications) have no group
    /// section at all and stage from the catalog / MG Control only.
    init(for category: CapabilityCategory) {
        switch category {
        case .display: self = .screenLock
        case .device: self = .chargingButtons
        case .intelligence: self = .intelligenceRegion
        case .ipad: self = .ipadMultitasking
        case .advanced: self = .advancedDiagnostics
        }
    }

    /// The Tools-page group that shows a feature-catalog category's
    /// presets, or `nil` when the category is staged on its own
    /// destination page instead of the Tools page. This is the
    /// single mapping the catalog routing must agree with:
    /// `FeatureCatalog.destination(for:)` returns `.advanced` for
    /// every category that has a tool group here (screenLock,
    /// personalization, launchArtwork, advancedTools); the
    /// categories without one stage on their own page — except
    /// `.systemSettings`, whose presets still stage on the tools
    /// page, across three groups. The `nil` cases:
    /// smartUnlock / appleIntelligence / esimRegion have their own
    /// unlock-family pages; deviceDiagnostics and backupRestore
    /// have the diagnostics / restore pages; modifiedRecords is
    /// shown on the unlock page; systemSettings spans three groups
    /// (chargingButtons, ipadMultitasking, advancedDiagnostics for
    /// the model number), so no single group contains it.
    init?(for category: FeatureCatalogCategory) {
        switch category {
        case .screenLock: self = .screenLock
        case .personalization: self = .personalization
        case .launchArtwork: self = .personalization
        case .advancedTools: self = .advancedDiagnostics
        case .smartUnlock, .appleIntelligence, .esimRegion,
             .systemSettings, .deviceDiagnostics, .modifiedRecords,
             .backupRestore:
            return nil
        }
    }

    var title: String {
        switch self {
        case .screenLock: L("Screen & Lock Screen")
        case .networkEsim: L("Network & eSIM")
        case .intelligenceRegion: L("Apple Intelligence & Region")
        case .chargingButtons: L("Charging & Buttons")
        case .ipadMultitasking: L("iPad & Multitasking")
        case .personalization: L("Personalization")
        case .advancedDiagnostics: L("Advanced & Diagnostics")
        }
    }

    var subtitle: String {
        switch self {
        case .screenLock: L("Dynamic Island, Always-On Display")
        case .networkEsim: L("Digital SIM, Wi-Fi options")
        case .intelligenceRegion: L("Region code, translation and Clean Up")
        case .chargingButtons: L("Charge limit, tap to wake")
        case .ipadMultitasking: L("Stage Manager, Apple Pencil")
        case .personalization: L("Wallpapers, Lock Screen text, launch images")
        case .advancedDiagnostics: L("Model, sales region, run log")
        }
    }

    var description: String {
        switch self {
        case .screenLock: L("Lock screen display, screen brightness and display effects.")
        case .networkEsim: L("Check device support and explore more ways to use eSIM")
        case .intelligenceRegion: L("Region code and Apple Intelligence features.")
        case .chargingButtons: L("Charging limits, buttons and alerts.")
        case .ipadMultitasking: L("iPad features on iPhone.")
        case .personalization: L("Wallpapers, Lock Screen text and app launch images.")
        case .advancedDiagnostics: L("Device identity, internal features and diagnostics.")
        }
    }

    var symbol: String {
        switch self {
        case .screenLock: "display"
        case .networkEsim: "simcard"
        case .intelligenceRegion: "sparkles"
        case .chargingButtons: "bolt.fill"
        case .ipadMultitasking: "ipad.landscape"
        case .personalization: "paintpalette"
        case .advancedDiagnostics: "wrench.and.screwdriver"
        }
    }

    var tint: Color {
        switch self {
        case .screenLock: .indigo
        case .networkEsim: .lavenderBlue
        case .intelligenceRegion: .purple
        case .chargingButtons: .green
        case .ipadMultitasking: .teal
        case .personalization: .pink
        case .advancedDiagnostics: .orange
        }
    }

    /// Personalization links work without a document; every other group
    /// needs a document read first.
    var requiresDocument: Bool { self != .personalization }

    var sections: [ToolGroupSection] {
        switch self {
        case .screenLock:
            [ToolGroupSection(title: L("Lock Screen Display"), capabilityIDs: ["aod", "aodVibrancy", "aodHighLuminance", "aodFlipbook", "aodFlipbookCount"]),
             ToolGroupSection(title: L("Display Effects"), capabilityIDs: ["dynamicIsland", "parallax", "hdrPhotoDisplay", "liquidGlass", "pwm", "displayPort"])]
        case .networkEsim:
            [ToolGroupSection(title: L("Digital SIM"), capabilityIDs: []),
             ToolGroupSection(title: L("Wi-Fi & Calls"), capabilityIDs: ["audioMix", "spatialFaceTimeAudio"])]
        case .intelligenceRegion:
            [ToolGroupSection(title: L("Region"), capabilityIDs: []),
             ToolGroupSection(title: L("Apple Intelligence"), capabilityIDs: ["ai", "siriOnDevice", "audioIntelligence", "personalTranslator", "photosCleanUp", "handwritingSynthesis", "alwaysListeningSiri"])]
        case .chargingButtons:
            [ToolGroupSection(title: L("Charging & Buttons"), capabilityIDs: ["chargeLimit", "tapToWake", "cameraControl", "actionButton", "bootChime", "collisionSOS"])]
        case .ipadMultitasking:
            [ToolGroupSection(title: L("Multitasking"), capabilityIDs: ["stageManager", "ipadApps", "pencil"])]
        case .personalization:
            []
        case .advancedDiagnostics:
            [ToolGroupSection(title: L("Internal Features"), capabilityIDs: ["internal", "storage", "srd", "internalSettings", "storeDemo"]),
             ToolGroupSection(title: L("Diagnostics"), capabilityIDs: [])]
        }
    }

    var showsDynamicIslandPicker: Bool { self == .screenLock }
    var showsAdditionalOptions: Bool { self == .networkEsim }
    var showsWAPI: Bool { self == .networkEsim }
    var showsRegionPicker: Bool { self == .intelligenceRegion }
    var showsCustomizationLinks: Bool { self == .personalization }
    var showsLogLink: Bool { self == .advancedDiagnostics }
    var showsExperimentalNote: Bool { self == .ipadMultitasking || self == .advancedDiagnostics }
}

struct ToolGroupSection: Identifiable {
    let title: String
    let capabilityIDs: [String]
    var id: String { title }
    var capabilities: [Capability] {
        capabilityIDs.compactMap { id in Capability.all.first { $0.id == id } }
    }
}

struct ToolGroupView: View {
    let group: ToolGroup
    let systemSettings: SystemSettingsModel
    let customizations: CustomizationModel
    let wallpaperLibrary: WallpaperLibraryModel
    /// The owning Aurora document page presents and cleans up exports.
    let share: (TemporaryExport) -> Void
    @EnvironmentObject private var model: GestaltManager
    @State private var asksInternalBuild = false
    @State private var customSubtypeText = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(group.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if model.isReading {
                    GlassReadProgressCard(title: L("Reading related settings…"))
                }

                if group == .networkEsim {
                    sectionCard(title: LilaCopy.localized("eSIM 写卡向导", "eSIM Setup Wizard")) {
                        NavigationLink {
                            ESIMWizardView()
                        } label: {
                            HStack {
                                Label(LilaCopy.localized("打开写卡向导", "Open the wizard"),
                                      systemImage: "simcard.fill")
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if group == .advancedDiagnostics {
                    sectionCard(title: L("Device Information")) {
                        modelNameRow
                        LabeledContent("iOS", value: "\(UIDevice.current.systemVersion) (\(VersionSupport.label))")
                        if let document = model.working {
                            LabeledContent("CacheExtra", value: String(document.extra.count))
                        }
                        Divider()
                        salesRegionPicker
                        Divider()
                        modelNumberPicker
                    }
                }

                ForEach(group.sections) { section in
                    sectionCard(title: section.title) {
                        if section.title == L("Display Effects") && group.showsDynamicIslandPicker {
                            dynamicIslandPicker
                            if !section.capabilities.isEmpty { Divider() }
                        }
                        if section.title == L("Region") && group.showsRegionPicker {
                            regionPicker
                        }
                        if section.title == L("Digital SIM") && group.showsAdditionalOptions {
                            AdditionalOptionsRow()
                        }
                        if section.title == L("Wi-Fi & Calls") && group.showsWAPI {
                            WAPIPresetRow()
                            if !section.capabilities.isEmpty { Divider() }
                        }
                        ForEach(section.capabilities) { capability in
                            PresetRow(capability: capability, onStageInternalBuild: { asksInternalBuild = true })
                            if capability.id != section.capabilities.last?.id { Divider() }
                        }
                        if section.title == L("Diagnostics") && group.showsLogLink {
                            NavigationLink { SessionLogView() } label: {
                                HStack {
                                    Label(L("Log"), systemImage: "text.alignleft")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { BatteryTelemetryView() } label: {
                                HStack {
                                    Label(L("Battery Telemetry"), systemImage: "battery.100.bolt")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { CrashDiagnosticsView() } label: {
                                HStack {
                                    Label(L("Crash Diagnostics"), systemImage: "exclamationmark.triangle")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { DiagnosticsCentreView(share: share) } label: {
                                HStack {
                                    Label(L("Diagnostics Centre"), systemImage: "stethoscope")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { AppArchiveView(share: share) } label: {
                                HStack {
                                    Label(L("App Archive & Cache"), systemImage: "archivebox")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { SupervisionAuditView() } label: {
                                HStack {
                                    Label(L("Supervision Audit"), systemImage: "shield.checkered")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { ProxyRulesView() } label: {
                                HStack {
                                    Label(L("Proxy Rules"), systemImage: "network")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { AppGroupBrowserView() } label: {
                                HStack {
                                    Label(L("AppGroup Browser"), systemImage: "folder.badge.gearshape")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { AppGroupHubView() } label: {
                                HStack {
                                    Label(L("AppGroup Hub"), systemImage: "square.grid.2x2")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { AITriChannelDiagnosticsView() } label: {
                                HStack {
                                    Label(L("AI Tri-Channel Diagnostics"), systemImage: "waveform.path.ecg")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { MGThreeSourceProbeView() } label: {
                                HStack {
                                    Label(L("MG Three-Source Probe"), systemImage: "tablecells")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { VoiceMemoExportView() } label: {
                                HStack {
                                    Label(L("Voice Memo Export"), systemImage: "mic")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { ModelCacheProbeView() } label: {
                                HStack {
                                    Label(L("Model Cache Probe"), systemImage: "cpu")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { AssetTagView() } label: {
                                HStack {
                                    Label(L("Asset Tag"), systemImage: "tag")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { DialerSkinView() } label: {
                                HStack {
                                    Label(L("Dialer Skin"), systemImage: "phone")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { SiriHubGuardView() } label: {
                                HStack {
                                    Label(L("SiriHub Guard"), systemImage: "shield.lefthalf.filled")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { BatterTemplatesView() } label: {
                                HStack {
                                    Label(LilaCopy.localized("模板", "Templates"), systemImage: "doc.badge.gearshape")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { RegionToolView() } label: {
                                HStack {
                                    Label(L("Region"), systemImage: "globe")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { MGKeysTableView() } label: {
                                HStack {
                                    Label(L("MobileGestalt Keys"), systemImage: "key")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { MGMonitorView() } label: {
                                HStack {
                                    Label(L("MG Monitor"), systemImage: "waveform.path.ecg")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { CompatibilityMatrixView() } label: {
                                HStack {
                                    Label(L("Compatibility"), systemImage: "checklist")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            NavigationLink { PresetLabView() } label: {
                                HStack {
                                    Label(L("Preset Lab"), systemImage: "flask")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                            Divider()
                            // Wave 1 wiring (LilaShift 5.0.0, W6): the file
                            // browser lives in this Diagnostics list, next
                            // to AppGroup Browser — the same list already
                            // hosts the other file tools, so no new
                            // section was added. `osBuild` comes from
                            // `SystemDeviceIdentitySource`, the same
                            // call-site pattern used elsewhere in this
                            // file; the home view forwards it to the
                            // cross-app pages, which need it for the
                            // version sentinel.
                            NavigationLink(value: AuroraCatalogRoute(featureID: "page.fileBrowser")) {
                                HStack {
                                    Label(L("File Browser"), systemImage: "folder")
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if group.showsCustomizationLinks {
                    sectionCard(title: group.title) {
                        NavigationLink { SystemSettingsView(model: systemSettings) } label: {
                            GlassCategoryTile(
                                title: L("System Settings"),
                                detail: L("Add your own text at the bottom of the Lock Screen."),
                                symbol: "gearshape",
                                tint: .indigo
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isBusy)
                        Divider()
                        NavigationLink { WallpapersView(model: customizations) } label: {
                            GlassCategoryTile(
                                title: L("Wallpaper Settings"),
                                detail: L("Import and apply wallpaper packs."),
                                symbol: "photo.on.rectangle.angled",
                                tint: .teal
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isBusy)
                        Divider()
                        NavigationLink { WallpaperLibraryView(model: wallpaperLibrary) } label: {
                            GlassCategoryTile(
                                title: L("Wallpaper Library"),
                                detail: L("Your own images: crop, convert, save to Photos."),
                                symbol: "photo",
                                tint: .purple
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isBusy)
                        Divider()
                        NavigationLink(value: AuroraCatalogRoute(featureID: "page.launchArtwork")) {
                            GlassCategoryTile(
                                title: L("App Launch Images"),
                                detail: L("Change the image shown when an app opens."),
                                symbol: "app.badge",
                                tint: .pink
                            )
                        }
                        .buttonStyle(.plain)
                        Divider()
                        NavigationLink { AppSoundApplicationsView(customizations: customizations) } label: {
                            GlassCategoryTile(
                                title: L("App Audio Library"),
                                detail: L("Replace an app's notification sounds with your own audio."),
                                symbol: "bell.badge",
                                tint: .orange
                            )
                        }
                        .buttonStyle(.plain)
                        // No build-number gate on this tile
                        // (60000011): the tile used to disable
                        // itself wherever VersionSentinel gated
                        // the build, on the premise that sound
                        // replacement rides the legacy
                        // worse_query lease. It does not —
                        // AppSoundStore resolves and leases app
                        // containers through GXCustomizationAccess
                        // (the GestaltX four-way route dispatch,
                        // hotd0g first), and the page measures
                        // availability per app itself
                        // (LaunchArtworkAvailability, retryable
                        // partial scans). The sentinel-only stamp
                        // disabled a working feature on every
                        // iOS 27.3+ device; the page's own
                        // measurements are the verdict now.
                    }
                }

                if group == .chargingButtons {
                    mediaHealthSlotCard
                }

                if group.showsExperimentalNote {
                    Text(L("Experimental settings. Back up before applying."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.large)
        .disabled(model.isBusy)
        .safeAreaInset(edge: .bottom) {
            if model.changeCount > 0 {
                GlassBottomBar {
                    NavigationLink { ChangeReviewView(isSheet: false) } label: {
                        Text(String(format: L("View %lld pending changes"), model.changeCount))
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                }
            }
        }
        .alert(L("Enable Internal Build?"), isPresented: $asksInternalBuild) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Enable"), role: .destructive) {
                guard !model.isBusy, model.hasDocument else { return }
                model.choices["storage"] = .enable
            }
        } message: {
            Text(L("This stages the system-wide InternalBuild flag. It can affect system services beyond the storage screen. You can review the change before applying it."))
        }
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        GlassCard(cornerRadius: GlassTokens.smallRadius) {
            VStack(alignment: .leading, spacing: GlassTokens.rowSpacing) {
                Text(title).font(.headline)
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var slotProductType: String {
        model.snapshot?.document.extra[GestaltKeys.productType] as? String ?? ""
    }

    /// Media/health CacheData slot features (58000062): three-state
    /// rows — native (locked, badge only), supported (a normal
    /// switch), slot unresolvable (disabled, with the reason). The
    /// card is hidden entirely when no feature passes its hardware
    /// gate. Detection is the real slot read plus the first-record
    /// factory baseline (`SlotBaseline`); nothing here judges from
    /// the model name alone.
    @ViewBuilder
    private var mediaHealthSlotCard: some View {
        let features = MediaHealthSlotFeature.visible(productType: slotProductType)
        if model.hasDocument, !features.isEmpty {
            sectionCard(title: L("Media & Health Slots")) {
                ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                    MediaHealthSlotRow(feature: feature, productType: slotProductType)
                    if index != features.count - 1 { Divider() }
                }
            }
        }
    }

    private var dynamicIslandPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("Dynamic Island Layout"), selection: $model.subtype) {
                Text(L("Keep Current")).tag(0)
                Text("X / SE · 2436").tag(2436)
                Text("iPhone 14 Pro · 2556").tag(2556)
                Text("iPhone 14 Pro Max · 2796").tag(2796)
                Text("iPhone Air · 2736").tag(2736)
                Text("iPhone 16 Pro · 2622").tag(2622)
                Text("iPhone 16 Pro Max · 2868").tag(2868)
            }
            .pickerStyle(.menu)
            .onChange(of: model.subtype) { _, value in if value != 0 { model.choices["dynamicIsland"] = .keep } }
            Text(L("Choose the Dynamic Island layout size.")).font(.caption).foregroundStyle(.secondary)
            // Line I2 (Gester parity): custom subtype — any numeric
            // ArtworkDeviceSubType value, staged through the exact
            // same write set as the six fixed presets above.
            HStack {
                TextField(LilaCopy.localized("自定义子类型值", "Custom subtype value"), text: $customSubtypeText)
                    .keyboardType(.numberPad).autocorrectionDisabled()
                Button(LilaCopy.localized("使用自定义", "Use Custom")) {
                    if let value = Int(customSubtypeText), value > 0 {
                        model.subtype = value
                        model.choices["dynamicIsland"] = .keep
                    }
                }
                .disabled(Int(customSubtypeText) == nil)
            }
            if ![0, 2436, 2556, 2796, 2736, 2622, 2868].contains(model.subtype) {
                Text(String(format: LilaCopy.localized("自定义子类型 %lld 已暂存。", "Custom subtype %lld is staged."), Int64(model.subtype))).font(.caption).foregroundStyle(.secondary)
            }
            if let error = model.artworkEditingError {
                Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(model.artworkEditingError != nil)
    }

    private var modelNameRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("Change Model Name"), isOn: $model.changesName)
            Text(L("Change the device model name shown by the system.")).font(.caption).foregroundStyle(.secondary)
            if model.changesName {
                TextField(L("Model Name"), text: $model.modelName).autocorrectionDisabled()
                Text(L("A device restart may be required.")).font(.caption).foregroundStyle(.secondary)
            }
            if let error = model.artworkEditingError {
                Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(model.artworkEditingError != nil)
    }

    private var regionPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Set the device region code for region-locked features.")).font(.caption).foregroundStyle(.secondary)
            Picker(L("Region Code"), selection: $model.regionCodeID) {
                ForEach(RegionPreset.all) { Text(L($0.title)).tag($0.id) }
            }
            .pickerStyle(.menu)
            if model.regionCodeID != "keep" {
                Text(L("A device restart may be required.")).font(.caption).foregroundStyle(.secondary)
            }
            Text(L("Usually, changing the region code is enough. There is no need to change Sales Region."))
                .font(.caption).foregroundStyle(.secondary)
            Text(L("* If you previously changed Sales Region, restore your device's original sales region and apply it first."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var salesRegionPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Set the sales-region suffix of the device model.")).font(.caption).foregroundStyle(.secondary)
            Picker(L("Sales Region"), selection: $model.regionID) {
                ForEach(RegionPreset.all) { Text(L($0.title)).tag($0.id) }
            }
            .pickerStyle(.menu)
            if model.regionID != "keep" {
                Text(L("Restart the device after changing the region.")).font(.caption).foregroundStyle(.secondary)
            }
            Text(L("Changing the sales-region suffix may cause verification tools to report a mismatch with factory information."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var modelNumberPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Change the reported device model number.")).font(.caption).foregroundStyle(.secondary)
            Picker(L("Model Number"), selection: $model.modelID) {
                ForEach(ModelPreset.all) { Text(L($0.title)).tag($0.id) }
            }
            .pickerStyle(.menu)
            HStack(alignment: .firstTextBaseline) {
                if model.modelID != "keep" {
                    Text(L("A device restart may be required after changing the model number.")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(L("Revert")) { Task { await model.restoreCapability(ModelPreset.restoration) } }
                    .font(.caption).buttonStyle(.borderless)
                    .disabled(!model.canRestore(ModelPreset.restoration))
            }
            Text(L("Listed values apply to iPhone Air, iPhone 18 Pro and iPhone 18 Pro Max only. Choosing a model number that does not match your hardware can make verification tools report a mismatch."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct PresetRow: View {
    let capability: Capability
    let onStageInternalBuild: () -> Void
    @EnvironmentObject private var model: GestaltManager

    private var choice: PresetChoice { model.choices[capability.id] ?? .keep }
    private var canEnable: Bool { capability.availableChoices.contains(.enable) }

    private enum Status { case pending, configured, unconfigured, keep, notRead }
    private var status: Status {
        if !model.hasDocument { return .notRead }
        if choice != .keep { return .pending }
        if !canEnable { return .keep }
        return capability.isEnabled(in: model.preview) ? .configured : .unconfigured
    }

    var body: some View {
        GlassFeatureRow(
            symbol: symbol(for: capability),
            tint: tint(for: capability),
            title: L(capability.title),
            detail: L(capability.detail),
            caution: capability.caution,
            effectHint: choice != .keep ? L(capability.effectHint) : nil,
            statusText: statusText,
            statusTint: statusTint,
            actionTitle: status == .unconfigured ? L("Enable") : nil,
            actionEnabled: model.hasDocument,
            onAction: { stage(.enable, for: capability) },
            menu: optionsMenu
        )
    }

    private var statusText: String {
        switch status {
        case .pending: L("Pending")
        case .configured: L("Configured")
        case .unconfigured: L("Not Configured")
        case .keep: L("Keep Current")
        case .notRead: L("Not read yet")
        }
    }

    private var statusTint: Color {
        switch status {
        case .pending: .orange
        case .configured: .green
        case .unconfigured, .keep, .notRead: .secondary
        }
    }

    private var optionsMenu: some View {
        Menu {
            Text(L(capability.effectHint))
            ForEach(capability.availableChoices) { option in
                Button(L(optionTitle(option, for: capability))) { stage(option, for: capability) }
            }
            if model.canRestore(capability) {
                Button(L("Revert")) { Task { await model.restoreCapability(capability) } }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityLabel(L("More options"))
        }
    }

    private func tint(for capability: Capability) -> Color {
        switch capability.category {
        case .display: .lavenderBlue
        case .device: .teal
        case .ipad: .purple
        case .intelligence: .indigo
        case .advanced: .orange
        }
    }

    private func stage(_ choice: PresetChoice, for capability: Capability) {
        if capability.requiresEnableConfirmation, choice == .enable,
           model.choices[capability.id] != .enable {
            onStageInternalBuild()
            return
        }
        // Stage Manager stages its CacheData marker patch through
        // the manager: the patch can fail its guards, and the
        // failure must land before the choice is recorded.
        if capability.id == "stageManager" {
            model.stageIPadOSMode(choice)
            return
        }
        model.choices[capability.id] = choice
        if capability.id == "dynamicIsland" && choice != .keep { model.subtype = 0 }
    }

    private func optionTitle(_ choice: PresetChoice, for capability: Capability) -> String {
        if capability.id == "siriOnDevice" && choice == .disable { return "Restore Original" }
        return choice.title
    }

    private func symbol(for capability: Capability) -> String {
        switch capability.id {
        case "dynamicIsland": "display"
        case "aod", "aodVibrancy", "aodHighLuminance": "moon.fill"
        case "aodFlipbook", "aodFlipbookCount": "rectangle.stack.fill"
        case "parallax": "move.3d"
        case "hdrPhotoDisplay": "sun.max.fill"
        case "pwm": "lightbulb"
        case "displayPort": "cable.connector"
        case "liquidGlass": "drop.fill"
        case "bootChime": "speaker.wave.2.fill"
        case "chargeLimit": "battery.100.bolt"
        case "tapToWake": "hand.tap.fill"
        case "cameraControl": "camera.fill"
        case "actionButton": "button.programmable"
        case "collisionSOS": "sos"
        case "audioMix": "waveform"
        case "spatialFaceTimeAudio": "person.wave.2.fill"
        case "pencil": "pencil"
        case "stageManager": "rectangle.3.offgrid"
        case "ipadApps": "apps.ipad"
        case "ai", "siriOnDevice": "sparkles"
        case "audioIntelligence": "waveform"
        case "personalTranslator": "translate"
        case "photosCleanUp": "wand.and.stars"
        case "handwritingSynthesis": "pencil.and.scribble"
        case "alwaysListeningSiri": "ear.fill"
        case "internal": "wrench.and.screwdriver"
        case "storage": "internaldrive.fill"
        case "srd": "shield.fill"
        case "internalSettings": "gearshape.fill"
        default: "gearshape"
        }
    }
}

/// One media/health CacheData slot feature (58000062): its slot
/// key, the capability it mirrors, and its verified hardware gate
/// where one exists.
private struct MediaHealthSlotFeature: Identifiable {
    let slotKey: String
    let capabilityID: String
    var id: String { slotKey }
    var capability: Capability? { Capability.all.first { $0.id == capabilityID } }

    static let all: [MediaHealthSlotFeature] = [
        .init(slotKey: DeviceCacheOptions.audioMixKey, capabilityID: "audioMix"),
        .init(slotKey: DeviceCacheOptions.spatialFaceTimeAudioKey, capabilityID: "spatialFaceTimeAudio"),
        .init(slotKey: DeviceCacheOptions.spatialAudioRecordingKey, capabilityID: "spatialAudioRecording"),
        .init(slotKey: DeviceCacheOptions.responsiveShutterKey, capabilityID: "responsiveShutter"),
        .init(slotKey: DeviceCacheOptions.hypertensionNotificationsKey, capabilityID: "hypertensionNotifications"),
    ]

    /// Hardware gate: spatial audio recording is verified only
    /// for the four-microphone models in
    /// `FeatureEligibilityEvaluator.spatialAudioScope`; the other
    /// four carry no model gate — their gate is whether the slot
    /// itself resolves on this device.
    func passesHardwareGate(productType: String) -> Bool {
        guard capabilityID == "spatialAudioRecording" else { return true }
        guard case .verifiedModels(let models) = FeatureEligibilityEvaluator.spatialAudioScope
        else { return true }
        return models.contains(productType)
    }

    static func visible(productType: String) -> [MediaHealthSlotFeature] {
        all.filter { $0.passesHardwareGate(productType: productType) }
    }
}

/// Three-state row for one media/health slot feature:
/// ① factory-on (slot valid, current on, baseline on) — no
/// switch at all, just the 本机自带 badge and one line; the row
/// offers no action, so a native feature cannot be mistaken for
/// a LilaShift change or switched off here;
/// ② supported but off (or on by staging) — a normal switch;
/// turning it off stages the factory baseline value, not 0;
/// ③ slot unresolvable or bytes invalid — the switch stays
/// visible but disabled, with the reason on the row.
private struct MediaHealthSlotRow: View {
    let feature: MediaHealthSlotFeature
    let productType: String
    @EnvironmentObject private var model: GestaltManager

    var body: some View {
        let document = model.preview
        let current = document.flatMap { DeviceCacheOptions.featureSlotValue(feature.slotKey, in: $0) }
        let native = document.map {
            SlotBaseline.isNativeEnabled(key: feature.slotKey, in: $0, productType: productType)
        } ?? false
        HStack(alignment: .top, spacing: GlassTokens.rowSpacing) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L(feature.capability?.title ?? feature.capabilityID))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(L(feature.capability?.detail ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if native {
                    Text(L("Already on from the factory — no change needed."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if current == nil {
                    Text(L("This slot could not be resolved on this device, so the switch is unavailable."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if native {
                GlassStatusBadge(text: L("Built into this device"), tint: .green)
            } else {
                Toggle(L(feature.capability?.title ?? feature.capabilityID), isOn: Binding(
                    get: { current ?? false },
                    set: { model.stageFeatureSlot(key: feature.slotKey, value: $0) }))
                    .labelsHidden()
                    .disabled(current == nil)
            }
        }
        .padding(.vertical, 6)
    }
}

struct AdditionalOptionsRow: View {
    @EnvironmentObject private var model: GestaltManager

    private var support: Result<CachedOptionFlags, Error> {
        Result {
            guard let document = model.preview else { throw GestaltFailure("Load a document first.") }
            return try DeviceCacheOptions.flags(in: document)
        }
    }

    var body: some View {
        switch support {
        case .success:
            VStack(alignment: .leading, spacing: 8) {
                Picker(L("Additional Options"), selection: Binding(
                    get: { model.cacheOptionChoice },
                    set: { _ = model.stageCacheOption($0) }
                )) {
                    ForEach(CacheOptionChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("cache-option-choice")
                Text(L("Enable or disable the eSIM-related system options."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(L("Some changes require a device restart."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline) {
                    Spacer(minLength: 8)
                    Button(L("Revert")) { Task { await model.restoreCacheOption() } }
                        .font(.caption).buttonStyle(.borderless)
                        .disabled(!model.canRestoreCacheOption)
                        .accessibilityIdentifier("cache-option-revert")
                }
            }
        case .failure(let error):
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent(L("Additional Options")) { Text(L("Unsupported")).foregroundStyle(.secondary) }
                Text(error.localizedDescription).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct WAPIPresetRow: View {
    @EnvironmentObject private var model: GestaltManager
    private var supported: Bool {
        guard let document = model.preview else { return false }
        return (try? DeviceCacheOptions.wapi(in: document)) != nil
    }
    var body: some View {
        if supported {
            VStack(alignment: .leading, spacing: 8) {
                Picker("WAPI", selection: Binding(get: { model.wapiChoice }, set: { model.stageWAPI($0) })) {
                    ForEach(WAPIChoice.allCases) { choice in Text(choice.title).tag(choice) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("wapi-choice")
                Text(L("Use the WAPI wireless security standard."))
                    .font(.caption).foregroundStyle(.secondary)
                Text(L("Disabling may show Wi-Fi and change some network options. Restart to apply."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            LabeledContent("WAPI") { Text(L("Unsupported")).foregroundStyle(.secondary) }
        }
    }
}

struct BrandMark: View {
    var size: CGFloat = 44
    var body: some View {
        // Brand mark (owner decision 2026-12-07, overriding the
        // design plan's direction 1): the ORIGINAL logo, made
        // transparent. AppMark carries the transparent original —
        // the light variant in light appearance, the dark variant
        // in dark appearance (trait-adaptive imageset) — so the
        // mark is shown as-is: no plate, no tile, no rounded clip.
        // The desktop AppIcon is the same artwork composited onto
        // the #101018 night background, because iOS icons may not
        // be transparent.
        Image(GestaltBrand.markAsset, bundle: LilaResources.bundle)
            .resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
struct ShareSheet: UIViewControllerRepresentable {
    let export: TemporaryExport
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [export.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in export.cleanUp() }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
