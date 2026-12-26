// SPDX-License-Identifier: GPL-3.0-only
// The multi-open clone page (roadmap batch 2, item 19).
//
// Flow: pick an IPA -> the planner generates a clone plan
// (clone identifier + distinguishing display name) from the
// saved signing material -> the user confirms the honest
// risk/limitation list -> SigningCenter installs it through
// the existing pipeline with the confirmed rename target and
// display-name enhancement -> the plan is persisted so an
// updated original IPA re-clones under the same identifier.
//
// Everything signing-related is a CALL into the existing
// machinery (SigningCenter.shared, SigningStorage,
// SigningPolicy); this file owns only the clone-specific
// state and copy. Inherent limits are stated, never hidden:
// clones get no remote push, share no data with the
// original, cannot use in-app purchase / Sign in with Apple
// / universal links, and only keep their data when re-signed
// with the same certificate. Nothing here promises any form
// of detection evasion.
import SwiftUI
import UniformTypeIdentifiers

struct AppCloneView: View {
    @ObservedObject private var center = SigningCenter.shared
    private let store = AppClonePlanStore()

    @State private var showingImporter = false
    @State private var package: AppClonePackageInfo?
    @State private var cloneID = ""
    @State private var displayName = ""
    @State private var displayNameAuto = true
    @State private var problem: String?
    @State private var deviceCheck: DeviceCheck = .notRun
    @State private var confirmedRisk = false
    @State private var installing = false
    @State private var savedNote: String?
    @State private var storedPlans: [AppClonePlan] = []

    private enum DeviceCheck {
        case notRun, running, free, occupied, unavailable
    }

    // MARK: Derived state

    /// Saved-material facts in the exact shape the signing
    /// center builds for its own diagnosis (call-only reuse
    /// of SigningStorage / SigningProfile / SigningPolicy).
    private func materialFacts() -> [SigningPolicy.ProfileMatchFacts] {
        guard let material = try? SigningStorage.load(),
              let identity = try? material.identity() else { return [] }
        return material.profiles.compactMap { data in
            (try? SigningProfile(data: data)).map {
                SigningPolicy.ProfileMatchFacts(
                    identifier: $0.identifier, expiration: $0.expiration,
                    containsCertificate: $0.certificates.contains(identity.certificate))
            }
        }
    }

    private var takenIDs: Set<String> {
        var ids = Set(center.overview.signedApps.map(\.bundleID))
        ids.formUnion(store.allCloneIDs())
        if deviceCheck == .occupied { ids.insert(cloneID) }
        return ids
    }

    private var evaluation: Result<AppClonePlan, AppCloneBlock>? {
        guard let package else { return nil }
        return AppClonePlanner.evaluate(
            originalID: package.bundleID,
            componentIDs: package.componentIDs,
            cloneID: cloneID, displayName: displayName,
            profiles: materialFacts(),
            installedIDs: takenIDs,
            ownCloneIDs: store.ownCloneIDs(originalID: package.bundleID),
            now: Date())
    }

    private var pendingMatches: Bool {
        guard let package, let pending = center.overview.pendingImport
        else { return false }
        return pending.bundleID == package.bundleID
    }

    private var canInstall: Bool {
        guard case .success = evaluation ?? .failure(.noUsableMaterial),
              pendingMatches, confirmedRisk, !installing else { return false }
        return true
    }

    // MARK: Body

    var body: some View {
        Form {
            introSection
            importSection
            if let package {
                planSection(package)
                deviceSection(package)
                riskSection(package)
                installSection(package)
            }
            if !storedPlans.isEmpty { plansSection }
        }
        .navigationTitle(cloneCopy("多开克隆", "App Clone"))
        .task {
            await center.readOverview()
            storedPlans = store.load()
        }
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [UTType.item],
                      allowsMultipleSelection: false) { result in
            handleImport(result)
        }
    }

    private var introSection: some View {
        Section {
            Text(cloneCopy(
                "把一份 IPA 改包名重签，装成与原版并存的第二个应用。只支持通配描述文件，或已为克隆包名备好的显式描述文件；绑定包名证书做不了多开。",
                "Re-signs an IPA under a new bundle identifier so it installs beside the original as a second app. Only wildcard profiles, or an explicit profile prepared for the clone identifier, can do this; a bound-identifier certificate cannot."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if !center.overview.materialSaved {
                Label(cloneCopy(
                    "还没有保存签名材料：请先在「签名与自动续签」里保存证书与描述文件。",
                    "No signing material saved yet: save a certificate and profiles under Signing & Auto-Renewal first."),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }
        }
    }

    private var importSection: some View {
        Section {
            Button {
                showingImporter = true
            } label: {
                Label(cloneCopy("选择 IPA", "Choose IPA"),
                      systemImage: "square.and.arrow.down")
            }
            if let package {
                LabeledContent(cloneCopy("原应用", "Original"),
                               value: package.displayName ?? package.bundleID)
                LabeledContent(cloneCopy("原包名", "Original ID"),
                               value: package.bundleID)
                if let version = package.version {
                    LabeledContent(cloneCopy("版本", "Version"),
                                   value: package.build.map { "\(version) (\($0))" } ?? version)
                }
                LabeledContent(cloneCopy("组件数", "Components"),
                               value: "\(package.componentIDs.count)")
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text(cloneCopy("待克隆的包", "Package to clone"))
        } footer: {
            Text(cloneCopy(
                "需要未加密（已砸壳）的 IPA；App Store 直接下载的加密包无法重签。",
                "An unencrypted (decrypted) IPA is required; encrypted App Store downloads cannot be re-signed."))
                .font(.footnote)
        }
    }

    private func planSection(_ package: AppClonePackageInfo) -> some View {
        Section {
            TextField(cloneCopy("克隆包名", "Clone identifier"), text: $cloneID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
                .onChange(of: cloneID) { _, _ in
                    deviceCheck = .notRun
                    if displayNameAuto {
                        displayName = AppClonePlanner.defaultDisplayName(
                            originalName: package.displayName ?? package.bundleID,
                            cloneID: cloneID)
                    }
                }
            TextField(cloneCopy("分身显示名", "Clone display name"), text: $displayName)
                .onChange(of: displayName) { _, _ in displayNameAuto = false }
            switch evaluation {
            case .success(let plan):
                Label(cloneCopy(
                    "计划可生成：将改名 \(plan.componentMapping.count) 个组件，描述文件 \(plan.coveringProfilePattern) 覆盖克隆包名。",
                    "Plan ready: \(plan.componentMapping.count) components will be renamed; profile \(plan.coveringProfilePattern) covers the clone identifier."),
                      systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.green)
            case .failure(let block):
                Label(block.userMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            case nil:
                EmptyView()
            }
        } header: {
            Text(cloneCopy("克隆计划", "Clone plan"))
        } footer: {
            Text(cloneCopy(
                "克隆包名可自选；改过之后果断换名等于换一个新应用，旧克隆的数据不会跟过去。",
                "The clone identifier is yours to choose; changing it later means a brand-new app — the old clone's data does not follow."))
                .font(.footnote)
        }
    }

    private func deviceSection(_ package: AppClonePackageInfo) -> some View {
        Section {
            Button {
                checkDevice()
            } label: {
                Label(cloneCopy("检查机上是否已有同包名应用", "Check the device for this identifier"),
                      systemImage: "iphone.and.arrow.forward")
            }
            .disabled(deviceCheck == .running || cloneID.isEmpty)
            switch deviceCheck {
            case .notRun:
                Text(cloneCopy("尚未检查。注册表与已存计划里没有冲突时也会在安装后由设备回读确认。",
                               "Not checked yet. With no conflict in the registry or saved plans, the install itself is still verified by device readback."))
                    .font(.footnote).foregroundStyle(.secondary)
            case .running:
                Text(cloneCopy("正在检查…", "Checking…"))
                    .font(.footnote).foregroundStyle(.secondary)
            case .free:
                Label(cloneCopy("机上没有同包名应用。", "No app with this identifier is installed."),
                      systemImage: "checkmark.circle")
                    .font(.footnote).foregroundStyle(.green)
            case .occupied:
                Label(cloneCopy("机上已有同包名应用，安装会替换它，已按冲突拦截。",
                                "An app with this identifier is already installed; installing would replace it, so this is treated as a conflict."),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            case .unavailable:
                Text(cloneCopy("这次没能连上设备检查（配对或通道不可用），结论未知；请连好设备后再检查，或确认注册表里没有同名记录后再装。",
                               "The device could not be reached for this check (pairing or channel unavailable), so the result is unknown. Re-check with the device connected, or confirm the registry has no same-identifier record before installing."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(cloneCopy("机上冲突检查", "On-device conflict check"))
        }
    }

    private func riskSection(_ package: AppClonePackageInfo) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                riskLine(cloneCopy("克隆体收不到远程推送（推送按原包名投递），本地通知不受影响。",
                                   "The clone receives no remote push (push is delivered to the original identifier); local notifications still work."))
                riskLine(cloneCopy("克隆体与原版数据完全独立：原版的登录状态和数据不会带过来。",
                                   "The clone's data is fully separate from the original: logins and data do not carry over."))
                riskLine(cloneCopy("克隆体内购、苹果登录、通用链接不可用；分享扩展、小组件等可能不可用或行为异常。",
                                   "In-app purchase, Sign in with Apple and universal links do not work in the clone; share extensions and widgets may fail or behave unexpectedly."))
                riskLine(cloneCopy("克隆体不能通过 App Store 更新；出新版要重新导入新版包，按同一克隆计划重签覆盖安装，数据才保留。",
                                   "The clone cannot update through the App Store; a new version must be imported again and re-signed under the same clone plan to keep its data."))
                riskLine(cloneCopy("续签和更新必须用同一张证书；换证书重签会丢克隆体的数据与登录状态。",
                                   "Renewals and updates must use the same certificate; re-signing with a different certificate loses the clone's data and logins."))
                if AppClonePlanner.isWeChat(package.bundleID) {
                    riskLine(cloneCopy(
                        "微信特别提示：腾讯《微信个人账号使用规范》明文禁止使用微信多开插件、外挂、软件或系统，克隆微信属于非官方客户端，可能被限制功能、短期或长期封号直至永久封号。风险真实存在且无法消除，请使用小号，不要用重要账号。",
                        "WeChat warning: Tencent's WeChat usage rules expressly prohibit multi-open plug-ins, tools and systems. A cloned WeChat is a non-official client and may face feature limits, temporary or permanent bans. The risk is real and cannot be removed — use a secondary account, never an important one."))
                }
            }
            Toggle(isOn: $confirmedRisk) {
                Text(cloneCopy("我已了解以上风险与限制", "I understand these risks and limits"))
                    .font(.footnote)
            }
        } header: {
            Text(cloneCopy("风险与限制（请先确认）", "Risks and limits (confirm first)"))
        }
    }

    private func riskLine(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func installSection(_ package: AppClonePackageInfo) -> some View {
        Section {
            Button {
                installClone()
            } label: {
                if installing {
                    ProgressView()
                } else {
                    Label(cloneCopy("签名并安装克隆", "Sign and install clone"),
                          systemImage: "square.on.square")
                }
            }
            .disabled(!canInstall)
            if center.overview.pendingImport != nil, !pendingMatches {
                Text(cloneCopy(
                    "签名中心有一份别的待安装包；先在签名中心处理它，或重新选择本包导入。",
                    "The signing center holds a different pending package; handle it there first, or re-import this package."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let savedNote {
                Text(savedNote).font(.footnote).foregroundStyle(.green)
            }
            if !center.message.isEmpty {
                Text(center.message)
                    .font(.footnote)
                    .foregroundStyle(center.messageFailed ? .red : .secondary)
            }
        } footer: {
            Text(cloneCopy(
                "安装走签名中心现有管线（签名、设备安装、回读确认），完成后克隆体按克隆包名进已签注册表走自动续签；克隆计划同时存盘，导入新版原包时按同一计划重签。",
                "Install runs through the signing center's existing pipeline (sign, device install, readback); the clone then joins the signed registry under its clone identifier for auto-renewal, and the plan is saved so an updated original re-signs under the same plan."))
                .font(.footnote)
        }
    }

    private var plansSection: some View {
        Section {
            ForEach(storedPlans, id: \.cloneID) { plan in
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.displayName).font(.body)
                    Text("\(plan.originalID) → \(plan.cloneID)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(cloneCopy("已保存的克隆计划", "Saved clone plans"))
        }
    }

    // MARK: Actions

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        problem = nil
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let info = try AppCloneInspector.inspect(url)
                package = info
                if let existing = store.plans(originalID: info.bundleID).first {
                    cloneID = existing.cloneID
                    displayName = existing.displayName
                    displayNameAuto = false
                } else {
                    let taken = Set(center.overview.signedApps.map(\.bundleID))
                        .union(store.allCloneIDs())
                    cloneID = AppClonePlanner.suggestedCloneID(
                        originalID: info.bundleID, profiles: materialFacts(),
                        takenIDs: taken, now: Date())
                        ?? "\(info.bundleID).clone1"
                    displayName = AppClonePlanner.defaultDisplayName(
                        originalName: info.displayName ?? info.bundleID,
                        cloneID: cloneID)
                    displayNameAuto = true
                }
                deviceCheck = .notRun
                confirmedRisk = false
                savedNote = nil
                await center.importIPA(url)
            } catch let error as AppCloneInspectError {
                problem = error.userMessage
            } catch {
                problem = cloneCopy("读取所选 IPA 失败。", "The chosen IPA could not be read.")
            }
        }
    }

    private func checkDevice() {
        let target = cloneID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        deviceCheck = .running
        Task {
            do {
                let transport = DVTFFITransport(pairingStore: DVTPairingStore())
                _ = try await transport.verifyPairing()
                try await transport.persistPairingFileIfNeeded()
                _ = try await transport.createTunnel()
                try await transport.persistPairingFileIfNeeded()
                let found = try await transport.makeInstallTransport()
                    .lookupInstalledApp(bundleID: target)
                await transport.close()
                deviceCheck = found == nil ? .free : .occupied
            } catch {
                deviceCheck = .unavailable
            }
        }
    }

    private func installClone() {
        guard case .success(let plan) = evaluation ?? .failure(.noUsableMaterial),
              let pending = center.overview.pendingImport else { return }
        installing = true
        Task {
            let ok = await center.installPending(
                pending, renameTarget: plan.cloneID,
                enhancements: SigningEnhancements(displayName: plan.displayName))
            installing = false
            if ok {
                store.upsert(plan)
                storedPlans = store.load()
                savedNote = cloneCopy(
                    "克隆计划已存盘：以后导入新版原包会按同一克隆包名与显示名重签。",
                    "Clone plan saved: an updated original will re-sign under the same clone identifier and display name.")
            }
        }
    }
}
