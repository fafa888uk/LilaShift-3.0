// SPDX-License-Identifier: GPL-3.0-only
// PartnerSelfImport tests.
//
// 合作自装包窄例外（与 P1-4 并列的第二条自家包守卫
// 例外）：判定逻辑是纯值函数（PartnerSelfImport），
// 本套件逐项钉设计 §4.3 的验核清单——合作形态准入、
// 分流互斥、解剖失败关闭、profile 标识/团队/设备/
// 过期/降级逐项拒绝、条款判定经收据-lite 复用
// OTAHandoffTerms。worker 级只钉守卫拒绝后待导入区
// 不变（与 OTAUpdateHandoffTests 的先例同口径：有效
// 的 CMS 验签 profile 无法在测试里伪造，准入落区由
// 纯判定全绿＋同一条 pendingStore.save 提交管线保
// 证，与 P1-4 的证据标准一致）。
import Foundation
import XCTest
import ZIPFoundation
@testable import GestaltX

final class PartnerSelfImportTests: XCTestCase {
    /// 合作渠道形态的专属 ID 与团队（与生产全量签记录
    /// 同形态的虚构值）。
    private let partnerID = "app.pepper9258.obsidian3286"
    private let partnerTeam = "H2RAHBBWVV"
    private let deviceUDID = "00008150-000C0C5A14D2401C"
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PartnerSelfImportTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        tempDirectory = nil
        super.tearDown()
    }

    // MARK: 夹具（纯值）

    private func facts(identifier: String? = nil, team: String? = nil,
                       expiration: Date? = nil, devices: [String]? = nil,
                       provisionsAllDevices: Bool = false) -> PartnerProfileFacts {
        PartnerProfileFacts(
            identifier: identifier ?? partnerID,
            team: team ?? partnerTeam,
            expiration: expiration ?? now.addingTimeInterval(90 * 86400),
            devices: devices ?? [deviceUDID],
            provisionsAllDevices: provisionsAllDevices)
    }

    private func receipt(team: String? = nil,
                         expiry: Date? = nil) -> PartnerInstalledReceipt {
        PartnerInstalledReceipt(
            team: team ?? partnerTeam,
            expiry: expiry ?? now.addingTimeInterval(30 * 86400))
    }

    private func fullComponents(_ main: String? = nil) -> Set<String> {
        let main = main ?? partnerID
        return [main, main + ".ShareExtension", main + ".PacketTunnel"]
    }

    private func freeComponents(_ main: String? = nil) -> Set<String> {
        let main = main ?? partnerID
        return [main, main + ".ShareExtension"]
    }

    /// 以全绿基线参数跑一遍验核第 1–6 项，单项偏离由
    /// 调用方改参数表达。
    private func judge(packageID: String? = nil, installedID: String? = nil,
                       components: Set<String>? = nil,
                       profile: PartnerProfileFacts?? = nil,
                       installed: PartnerInstalledReceipt?? = nil,
                       deviceUDID: String?? = nil,
                       packageVersion: String = "6.3.0", packageBuild: String = "60000036",
                       installedVersion: String = "6.2.1",
                       installedBuild: String = "60000035") -> PartnerSelfImportError? {
        PartnerSelfImport.rejection(
            packageID: packageID ?? partnerID,
            installedID: installedID ?? partnerID,
            componentIDs: components ?? fullComponents(),
            profile: profile ?? facts(),
            installed: installed ?? receipt(),
            deviceUDID: deviceUDID ?? self.deviceUDID,
            packageVersion: packageVersion, packageBuild: packageBuild,
            installedVersion: installedVersion, installedBuild: installedBuild,
            now: now)
    }

    // MARK: 1–2. 合作形态准入（纯判定全绿）

    func testPartnerFullShapeAccepted() {
        XCTAssertNil(judge())
    }

    func testPartnerFreeShapeAccepted() {
        XCTAssertNil(judge(components: freeComponents()))
    }

    func testPartnerAllDevicesProfileAcceptedWithoutKnownUDID() {
        // 全设备描述文件不依赖本机 UDID 是否已识别。
        XCTAssertNil(judge(profile: facts(devices: [], provisionsAllDevices: true),
                           deviceUDID: .some(nil)))
    }

    func testPartnerDeviceMatchIgnoresUDIDFormatting() {
        // UDID 比较走归一化口径：无连字符小写写法同样命中。
        XCTAssertNil(judge(deviceUDID: "00008150000c0c5a14d2401c"))
    }

    // MARK: 3. 主 ID ≠ 已装 ID → 不进本例外

    func testPartnerDifferentInstalledIDDoesNotApply() {
        XCTAssertFalse(PartnerSelfImport.applies(
            packageID: partnerID, installedID: "app.lime5765.wolf7394"))
        XCTAssertFalse(PartnerSelfImport.applies(
            packageID: partnerID, installedID: nil))
        // 验核第一项再断言：即便误入也被 identityMismatch 拒。
        XCTAssertEqual(judge(installedID: "app.lime5765.wolf7394"), .identityMismatch)
    }

    // MARK: 4. 官方 ID 永远不进本例外（维持 useRenewal）

    func testOfficialIDsNeverApply() {
        let aurora = SigningPolicy.aurora
        XCTAssertFalse(PartnerSelfImport.applies(packageID: aurora, installedID: aurora))
        for component in SigningPolicy.requiredIDs {
            XCTAssertFalse(PartnerSelfImport.applies(
                packageID: component, installedID: component),
                "官方组件 \(component) 不得进合作例外")
        }
        // 合作 ID 与已装合作 ID 相同才是本例外的唯一入口。
        XCTAssertTrue(PartnerSelfImport.applies(
            packageID: partnerID, installedID: partnerID))
    }

    // MARK: 5. 解剖失败关闭

    func testPartnerAnatomyRejectsUnknownComponents() {
        // 带小组件扩展：现行合作流水线不出此形态。
        XCTAssertEqual(judge(components: fullComponents().union([partnerID + ".Widgets"])),
                       .anatomyMismatch)
        // 未知额外组件。
        XCTAssertEqual(judge(components: fullComponents().union([partnerID + ".Unknown"])),
                       .anatomyMismatch)
        // 缺分享扩展。
        XCTAssertEqual(judge(components: [partnerID, partnerID + ".PacketTunnel"]),
                       .anatomyMismatch)
        // 扩展标识不带主 ID 前缀（异源 appex 混入）。
        XCTAssertEqual(judge(components: [partnerID, partnerID + ".ShareExtension",
                                          "com.example.other.PacketTunnel"]),
                       .anatomyMismatch)
        // 只有主程序。
        XCTAssertEqual(judge(components: [partnerID]), .anatomyMismatch)
    }

    // MARK: 6. profile 验真与标识全等

    func testPartnerProfileUntrusted() {
        // profile 为 nil ＝ 内嵌描述文件缺失或未过 CMS 验签解析。
        XCTAssertEqual(judge(profile: Optional<PartnerProfileFacts>.none),
                       .profileUntrusted)
    }

    func testPartnerProfileIdentifierMustEqualPackageID() {
        XCTAssertEqual(judge(profile: facts(identifier: "*")),
                       .profileIdentifierMismatch)
        XCTAssertEqual(judge(profile: facts(identifier: "app.pepper9258.*")),
                       .profileIdentifierMismatch)
        XCTAssertEqual(judge(profile: facts(identifier: "app.lime5765.wolf7394")),
                       .profileIdentifierMismatch)
    }

    // MARK: 7. 团队 / 设备 / 过期逐项拒绝

    func testPartnerTeamMismatchRejected() {
        XCTAssertEqual(judge(profile: facts(team: "FQF8W4AD3L")), .teamMismatch)
    }

    func testPartnerInstalledProfileUnavailable() {
        XCTAssertEqual(judge(installed: Optional<PartnerInstalledReceipt>.none),
                       .installedProfileUnavailable)
    }

    func testPartnerDeviceNotRegistered() {
        XCTAssertEqual(judge(profile: facts(devices: ["00008150-0000000000000000"])),
                       .deviceNotRegistered)
        XCTAssertEqual(judge(deviceUDID: .some(nil)), .deviceUnknown)
    }

    func testPartnerProfileExpired() {
        XCTAssertEqual(judge(profile: facts(expiration: now.addingTimeInterval(-1))),
                       .profileExpired)
        XCTAssertEqual(judge(profile: facts(expiration: now)), .profileExpired)
    }

    func testPartnerTeamMismatchMessageGuidesToWebsite() {
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey) }
        XCTAssertTrue(PartnerSelfImportError.teamMismatch.userMessage.contains("官网直装"),
                      "异团队拒绝文案须指路官网直装，实际为：\(PartnerSelfImportError.teamMismatch.userMessage)")
        XCTAssertTrue(PartnerSelfImportError.downgrade.userMessage.contains("官网直装"),
                      "降级拒绝文案须指路官网直装，实际为：\(PartnerSelfImportError.downgrade.userMessage)")
    }

    // MARK: 8. 防降级

    func testPartnerDowngradeRejected() {
        XCTAssertEqual(judge(packageBuild: "60000034"), .downgrade)
        // 同构建但版本更低同样算降级。
        XCTAssertEqual(judge(packageVersion: "6.2.0", packageBuild: "60000035",
                             installedVersion: "6.2.1", installedBuild: "60000035"),
                       .downgrade)
    }

    func testPartnerSameBuildRepairReinstallAccepted() {
        XCTAssertNil(judge(packageVersion: "6.2.1", packageBuild: "60000035",
                           installedVersion: "6.2.1", installedBuild: "60000035"))
        // 构建更高时版本字段不拖后腿。
        XCTAssertNil(judge(packageVersion: "6.3.0", packageBuild: "60000037"))
    }

    // MARK: 9. 条款判定经收据-lite 复用 OTAHandoffTerms

    private func terms(identifier: String, team: String,
                       expiration: Date, cert: Bool = true) -> OTAHandoffProfileTerms {
        OTAHandoffProfileTerms(identifier: identifier, team: team,
                               expiration: expiration, containsIdentityCertificate: cert)
    }

    func testPartnerTermsFromInstalledReceipt() {
        let installedReceipt = receipt()
        let identityValidUntil = now.addingTimeInterval(90 * 86400)
        let extending = now.addingTimeInterval(60 * 86400)
        // 无材料 / 异团队材料 / 同队但未绑当前证书 → teamMismatch。
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [], identityValidUntil: identityValidUntil,
            receiptTeam: installedReceipt.team, receiptExpiry: installedReceipt.expiry,
            requiredComponents: fullComponents()), .teamMismatch)
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [terms(identifier: partnerID, team: "FQF8W4AD3L",
                             expiration: extending)],
            identityValidUntil: identityValidUntil,
            receiptTeam: installedReceipt.team, receiptExpiry: installedReceipt.expiry,
            requiredComponents: fullComponents()), .teamMismatch)
        // 同队材料但延不到收据到期之后 → validityNotExtended。
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [terms(identifier: partnerID, team: partnerTeam,
                             expiration: now.addingTimeInterval(10 * 86400))],
            identityValidUntil: identityValidUntil,
            receiptTeam: installedReceipt.team, receiptExpiry: installedReceipt.expiry,
            requiredComponents: fullComponents()), .validityNotExtended)
        // 能延寿但没覆盖隧道组件 → componentsUncovered。
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [terms(identifier: partnerID, team: partnerTeam, expiration: extending),
                       terms(identifier: partnerID + ".ShareExtension",
                             team: partnerTeam, expiration: extending)],
            identityValidUntil: identityValidUntil,
            receiptTeam: installedReceipt.team, receiptExpiry: installedReceipt.expiry,
            requiredComponents: fullComponents()), .componentsUncovered)
        // 同队、能延寿、覆盖全部组件（合作材料按主 profile
        // 整套写入的口径下，覆盖由已存材料自己的描述文件
        // 决定）→ 通过。注：合作包重签时材料标识须覆盖包
        // 组件集，此处以同 ID 的材料描述文件表达。
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [terms(identifier: partnerID, team: partnerTeam, expiration: extending),
                       terms(identifier: partnerID + ".ShareExtension",
                             team: partnerTeam, expiration: extending),
                       terms(identifier: partnerID + ".PacketTunnel",
                             team: partnerTeam, expiration: extending)],
            identityValidUntil: identityValidUntil,
            receiptTeam: installedReceipt.team, receiptExpiry: installedReceipt.expiry,
            requiredComponents: fullComponents()), nil)
    }

    // MARK: 10. worker 守卫：拒绝后待导入区保持原样

    /// 以宿主自身 ID 造一份「合作形态」包（主＋分享＋
    /// 隧道、无小组件）：宿主是官方 ID 时它走官方口径
    /// 被 useRenewal 拒——钉的是设计第 4 项在 worker 级
    /// 的回归（官方形态永不进合作例外）与第 10 项（拒
    /// 绝后待导入区不变）。夹具构造与 OTAUpdateHandoff
    /// Tests 的 makeSelfIPA 同法（每 bundle 带具名可执
    /// 行文件与未加密 Mach-O，否则解压阶段先被拒、到
    /// 不了守卫）。
    private func makeHostShapeIPA() throws -> URL {
        let main = try XCTUnwrap(Bundle.main.bundleIdentifier)
        var machO = Data()
        func appendLE(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { machO.append(contentsOf: $0) }
        }
        appendLE(0xfeed_facf); appendLE(0x0100_000c); appendLE(0); appendLE(2)
        appendLE(1); appendLE(24); appendLE(0); appendLE(0)
        appendLE(0x2c); appendLE(24); appendLE(0); appendLE(16)
        appendLE(0); appendLE(0)
        func plist(_ info: [String: Any]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        }
        let entries: [(String, Data)] = [
            ("Payload/Host.app/Info.plist", try plist([
                "CFBundleIdentifier": main,
                "CFBundleExecutable": "Host",
                "CFBundleShortVersionString": "6.3.0",
                "CFBundleVersion": "60000036",
            ])),
            ("Payload/Host.app/Host", machO),
            ("Payload/Host.app/PlugIns/Share.appex/Info.plist", try plist([
                "CFBundleIdentifier": main + ".ShareExtension",
                "CFBundleExecutable": "Share",
            ])),
            ("Payload/Host.app/PlugIns/Share.appex/Share", machO),
            ("Payload/Host.app/PlugIns/Tunnel.appex/Info.plist", try plist([
                "CFBundleIdentifier": main + ".PacketTunnel",
                "CFBundleExecutable": "Tunnel",
            ])),
            ("Payload/Host.app/PlugIns/Tunnel.appex/Tunnel", machO),
        ]
        let url = tempDirectory.appendingPathComponent("host-\(UUID().uuidString).ipa")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    func testPartnerGuardRejectionKeepsPendingUntouched() async throws {
        let url = try makeHostShapeIPA()
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        var importError: Error?
        do {
            try await worker.importIPA(url)
        } catch {
            importError = error
        }
        guard let importError else {
            return XCTFail("无凭据导入与已装同 ID 的包必须被守卫拒绝，实际未抛错")
        }
        // 宿主为官方 ID 时必须是 useRenewal（官方形态不进
        // 合作例外）；若宿主口径变化落入合作例外，也必须
        // 是具名拒绝而不是放行。
        if let local = importError as? SigningLocalError {
            guard case .useRenewal = local else {
                return XCTFail("官方形态必须被 useRenewal 拒绝，实际为 \(importError)")
            }
        } else {
            XCTAssertNotNil(importError as? PartnerSelfImportError,
                            "拒绝必须是具名原因，实际为 \(importError)")
        }
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }
}
