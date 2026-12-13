// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import SwiftUI
import UniformTypeIdentifiers

struct SigningView: View {
    private enum Intake { case identity, profiles, team, app }
    @ObservedObject private var center = SigningCenter.shared
    @State private var picker: Intake = .identity
    @State private var picking = false
    @State private var archive: Data?
    @State private var profiles: [Data] = []
    @State private var password = ""
    @State private var teamEnabled = false
    @State private var issuer = ""
    @State private var keyID = ""
    @State private var device = ""
    @State private var teamKey = ""
    @State private var problem = ""
    @State private var confirmingErase = false
    @State private var confirmInstall = false
    @State private var confirmRenew = false

    /// .p12 / .mobileprovision / .p8 / .ipa do not all conform to
    /// public.data in Files and were greyed out; declare them by
    /// extension so they are selectable.
    private static var importTypes: [UTType] {
        [.data, .item] + ["p12", "mobileprovision", "provisionprofile", "p8", "ipa", "cer", "crt"]
            .compactMap { UTType(filenameExtension: $0) }
    }

    private func pick(_ kind: Intake) {
        problem = ""
        picker = kind
        picking = true
    }

    var body: some View {
        Form {
            Section {
                if let installed = center.overview.installed {
                    LabeledContent(signCopy("当前描述文件到期日", "Current profiles expire"),
                                   value: installed.expiry.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent(signCopy("已安装版本", "Installed version"),
                                   value: "\(installed.version) (\(installed.build))")
                } else if let error = center.overview.installedError {
                    Text(error).foregroundStyle(.secondary)
                }
                Toggle(signCopy("到期提醒与续签通知", "Expiry and renewal alerts"), isOn: Binding(
                    get: { center.alerts }, set: { value in Task { await center.setAlerts(value) } }))
                Toggle(signCopy("到期前自动续签", "Renew automatically"), isOn: Binding(
                    get: { center.automatic }, set: { value in Task { await center.setAutomatic(value) } }))
                Button { confirmRenew = true } label: {
                    Label(signCopy("立即续签紫序", "Renew LilaShift now"), systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(center.overview.certificateExpiry == nil || center.overview.installed == nil)
                .accessibilityIdentifier("signing-renew")
            } header: {
                Text(GestaltBrand.productTitle)
            } footer: {
                Text(signCopy("到期前 3 天提醒，前 2 天起在系统允许的后台时段或返回前台时尝试续签。需完成本机配对并连接回环。重新打开后才确认续签结果。",
                              "Alerts start three days before expiry. In the last two days, renewal runs when iOS grants background time or you reopen the app. Pair this device and connect the loopback first. Reopen to verify."))
            }
            if center.busy || !center.message.isEmpty || !center.deliveryWarning.isEmpty || !problem.isEmpty {
                Section {
                    if center.busy { ProgressView() }
                    if !center.message.isEmpty { Text(center.message).textSelection(.enabled) }
                    if !center.deliveryWarning.isEmpty { Text(center.deliveryWarning).foregroundStyle(.red) }
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                }
            }
            appleIDSection
            material
            Section {
                Button { pick(.app) } label: {
                    Label(signCopy("导入 IPA", "Import IPA"), systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("signing-ipa")
                if let app = center.overview.extraApp {
                    Text(app).font(.footnote.monospaced()).textSelection(.enabled)
                    Button(signCopy("签名并安装", "Sign and install")) { confirmInstall = true }
                        .disabled(center.overview.certificateExpiry == nil)
                }
            } header: {
                Text(signCopy("其他应用", "Other apps"))
            } footer: {
                Text(signCopy("仅导入有权签名的未加密应用。主程序和每个扩展都要有标识符匹配的描述文件。安装后请打开应用验证。",
                              "Import only unencrypted apps you are authorized to sign. Each app and extension needs a matching explicit profile. Open the installed app to verify it."))
            }
            if center.overview.certificateExpiry != nil || center.overview.profileCount > 0 || center.overview.hasTeam {
                Button(signCopy("清除本机签名资料", "Remove signing material"), role: .destructive) { confirmingErase = true }
            }
        }
        .disabled(center.busy)
        .lilaPageBackground()
        .tint(LilaColors.brand)
        .navigationTitle(signCopy("签名与续签", "Signing & Renewal"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await center.readOverview()
            if device.isEmpty, let peer = try? DVTPairingStore().loadPeerDevice(),
               !peer.udid.isEmpty {
                device = peer.udid
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.importTypes, allowsMultipleSelection: picker == .profiles) { result in
            do {
                let urls = try result.get()
                guard let first = urls.first else { return }
                switch picker {
                case .identity: archive = try SigningArchive.read(first)
                case .profiles:
                    guard urls.count <= 24 else { throw SigningLocalError.importLimit }
                    profiles = try urls.map { try SigningArchive.read($0) }
                case .team:
                    let key = try SigningArchive.read(first, limit: 16384)
                    guard let pem = String(data: key, encoding: .utf8) else { throw ProvisioningError.configuration }
                    teamKey = pem
                case .app: Task { await center.importIPA(first) }
                }
            } catch { problem = signingDescription(error) }
        }
        .confirmationDialog(signCopy("清除证书、密钥、描述文件和导入包并关闭自动续签？", "Delete local material and disable renewal?"),
                            isPresented: $confirmingErase, titleVisibility: .visible) {
            Button(signCopy("清除", "Remove"), role: .destructive) { reset(); Task { await center.forget() } }
        }
        .confirmationDialog(center.overview.extraApp ?? "", isPresented: $confirmInstall, titleVisibility: .visible) {
            Button(signCopy("确认安装或覆盖", "Install or replace")) { Task { await center.install(renewSelf: false) } }
        }
        .confirmationDialog(signCopy("用当前签名资料覆盖安装本机紫序？", "Reinstall this copy of LilaShift?"),
                            isPresented: $confirmRenew, titleVisibility: .visible) {
            Button(signCopy("续签并安装", "Renew and install")) { Task { await center.install(renewSelf: true) } }
        }
    }


    /// Free Apple ID signing needs Apple's anisette authentication
    /// layer, which is not integrated yet. Show the entry and the
    /// real status instead of a button that cannot work; certificate
    /// import below is the working path today.
    @ViewBuilder private var appleIDSection: some View {
        Section {
            Label(signCopy("Apple ID 签名（免费账号）", "Apple ID signing (free account)"),
                  systemImage: "person.crop.circle.badge.checkmark")
            Text(signCopy("尚未接通：免费 Apple ID 签名需要苹果 anisette 认证层，本版本还没有集成，不能假装可用。现在请用下方导入证书（.p12）+ 描述文件签名续签；接通后这里会直接登录 Apple ID 自动申请证书。",
                          "Not connected yet: free Apple ID signing needs Apple's anisette authentication layer, which this build does not integrate. Use certificate import below for now."))
                .font(.footnote).foregroundStyle(.secondary)
        } header: {
            Text(signCopy("Apple ID 签名", "Apple ID signing"))
        }
    }

    @ViewBuilder private var material: some View {
        Section {
            if let expiry = center.overview.certificateExpiry {
                LabeledContent(signCopy("证书到期日", "Certificate expires"), value: expiry.formatted(date: .abbreviated, time: .omitted))
                LabeledContent(signCopy("已保存描述文件", "Saved profiles"), value: String(center.overview.profileCount))
                if center.overview.hasTeam { Text(signCopy("已配置团队密钥", "Team key configured")) }
            }
            Button { pick(.identity) } label: {
                Label(archive == nil ? signCopy("导入证书 (.p12)", "Import certificate (.p12)") : signCopy("已选证书，重新选择", "Replace selection"),
                      systemImage: "checkmark.seal")
            }
            SecureField(signCopy("证书密码", "Certificate password"), text: $password)
            Button { pick(.profiles) } label: {
                Label(signCopy("选择描述文件", "Choose profiles") + " (\(profiles.count))", systemImage: "doc.on.doc")
            }
            Toggle(signCopy("通过 Apple 开发者团队申请描述文件", "Request profiles through an Apple Developer team"), isOn: $teamEnabled)
            if teamEnabled {
                Group {
                    TextField("Issuer ID", text: $issuer)
                    TextField("Key ID", text: $keyID)
                    TextField(signCopy("本机 UDID（配对后自动获取）", "Device UDID (auto-filled after pairing)"), text: $device)
                    if device.isEmpty {
                        Text(signCopy("未识别到 UDID：先在虚拟定位页完成本机配对，返回这里会自动填入；也可以手动填写。iOS 不允许 App 直接读取 UDID，描述文件回跳获取需要服务器端点，本版本用配对记录自动识别。",
                                      "UDID not detected yet: pair this device on the location page and it will auto-fill here, or enter it manually."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(teamKey.isEmpty ? signCopy("导入团队 API 密钥 (.p8)", "Import team API key (.p8)") : signCopy("重新选择团队密钥", "Change team key")) { pick(.team) }
                Text(signCopy("续签需要新文件时，将向 Apple 为已注册的本机申请紫序和两个扩展的开发描述文件。不会注册新设备或吊销证书。",
                              "When needed, request development profiles from Apple for this registered device and both extensions. No devices are added or certificates revoked."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if archive != nil {
                Text(signCopy("证书已选择。描述文件可稍后补导入；没有描述文件时只能保存证书，不能续签。",
                              "Certificate selected. Profiles can be added later; renewal needs profiles."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !profiles.isEmpty {
                Text(signCopy("已选择 \(profiles.count) 个描述文件。", "\(profiles.count) profiles selected."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(signCopy("验证并保存签名资料", "Validate and save")) { save() }
                .disabled(archive == nil)
        } header: {
            Text(signCopy("签名资料", "Signing material"))
        } footer: {
            Text(signCopy("保存将替换旧资料并关闭自动续签。资料加密保存在本机，首次解锁后可供后台任务使用。请勿输入 Apple 账户密码。",
                          "Saving replaces existing material and turns off automatic renewal. Files are encrypted on this device and accessible after first unlock. Never enter your Apple Account password."))
        }
    }

    private func save() {
        guard let archive else { return }
        do {
            let team = teamEnabled ? try DeveloperTeam(issuer: issuer, keyID: keyID, deviceUDID: device, privateKeyPEM: teamKey) : nil
            problem = ""
            Task {
                if await center.save(archive: archive, password: password, profiles: profiles, team: team) { reset() }
            }
        } catch { problem = signingDescription(error) }
    }

    private func reset() {
        archive = nil
        password = ""
        profiles = []
        teamKey = ""
        device = ""
        issuer = ""
        keyID = ""
        teamEnabled = false
        problem = ""
    }
}
