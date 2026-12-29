// SPDX-License-Identifier: GPL-3.0-only
// OTAUpdateCenter tests.
//
// Coverage: semantic version parsing/comparison, update evaluation
// (up-to-date / revoked / ignored), rollout bucketing stability,
// release-manifest validation (host allowlist, HTTPS, SHA256,
// rollout range), strict decoding, sequence replay protection in
// OTAStore, SHA256 known vectors, Ed25519 manifest signing and
// tamper detection, resource atomic replace and rollback,
// announcement visibility/read state, and feature-flag evaluation.
// Network is never touched: OTAClient is only constructed.
import CryptoKit
import Foundation
import XCTest
import ZIPFoundation
@testable import GestaltX

final class OTAUpdateCenterTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "OTAUpdateCenterTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OTAUpdateCenterTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: defaultsSuiteName)
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        defaults = nil
        tempDirectory = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeStore() -> OTAStore {
        OTAStore(defaults: defaults, baseDirectory: tempDirectory)
    }

    private func validSHA256() -> String {
        OTASHA256.hexDigest(Data("abc".utf8))
    }

    @MainActor
    func testReleaseMetadataIsSharedAcrossViewsRequestsAndPreferenceExports() throws {
        let center = OTAUpdateCenter(store: makeStore())
        let data = try LilaPreferenceBackup.data(for: LilaPreferenceSnapshot())
        let metadata = try LilaPreferenceBackup.decode(data).payload
        XCTAssertNotNil(OTASemanticVersion(GestaltBrand.version))
        XCTAssertGreaterThan(center.currentBuild, 0)
        XCTAssertEqual(center.currentVersionString, GestaltBrand.version)
        XCTAssertEqual(String(center.currentBuild), GestaltBrand.build)
        XCTAssertEqual(metadata.appVersion, center.currentVersionString)
        XCTAssertEqual(metadata.build, GestaltBrand.build)
        XCTAssertEqual(NetworkHubRequests.defaultUserAgent, "LilaShift-NetworkHub/" + GestaltBrand.version)
    }

    func testAuroraHistoryAcceptsEarlySchemaAndFiltersBySelectedChannel() throws {
        let beta = OTAHistoryEntry(
            version: "5.5.0", buildNumber: 55000012, channel: .beta,
            releaseDate: "2026-12-05T12:52:07Z", downloadURL: "https://example.invalid/beta",
            fileSize: 1, sha256: validSHA256(), changelog: OTAChangelog(zh: [], en: [])
        )
        var stable = beta
        stable.channel = .stable
        let data = try JSONEncoder().encode(OTAReleaseHistory(schemaVersion: nil, releases: [beta, stable]))
        let history = try JSONDecoder().decode(OTAReleaseHistory.self, from: data)
        XCTAssertEqual(history.entries(for: .beta), [beta])
        XCTAssertEqual(history.entries(for: .stable), [stable])
        XCTAssertTrue(history.entries(for: .nightly).isEmpty)
        XCTAssertTrue(OTAReleaseHistory(schemaVersion: 99, releases: [beta]).entries(for: .beta).isEmpty)
        XCTAssertEqual(OTAConfig.channelURL(.beta).path, "/LilaShift-3.0/ota/aurora/channels/beta.json")
        XCTAssertEqual(OTAConfig.channelURL(.stable).path, "/LilaShift-3.0/ota/aurora/channels/stable.json")
        XCTAssertEqual(makeStore().channel, .stable)
    }

    @MainActor
    func testHistoryFailureRetryAndUnsupportedInputNeverMasqueradeAsEmpty() async throws {
        let center = OTAUpdateCenter(store: makeStore())
        let entry = OTAHistoryEntry(version: "5.5.2", buildNumber: 55020001, channel: .stable,
                                    releaseDate: "2026-12-10", downloadURL: "https://example.invalid/history",
                                    fileSize: 1, sha256: validSHA256(), changelog: OTAChangelog(zh: [], en: []))
        await center.loadHistory(force: false) { throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(center.historyState, .unavailable)
        await center.loadHistory(force: true) { OTAReleaseHistory(schemaVersion: nil, releases: [entry]) }
        XCTAssertEqual(center.historyState, .loaded)
        XCTAssertEqual(center.history, [entry])
        await center.loadHistory(force: true) { OTAReleaseHistory(schemaVersion: 99, releases: []) }
        XCTAssertEqual(center.historyState, .incompatible)
        XCTAssertEqual(center.history, [entry])
        await center.loadHistory(force: true) { throw URLError(.timedOut) }
        XCTAssertEqual(center.historyState, .unavailable)
        XCTAssertEqual(center.history, [entry])
        await center.loadHistory(force: true) { OTAReleaseHistory(schemaVersion: 1, releases: [entry, entry]) }
        XCTAssertEqual(center.historyState, .partial)
        XCTAssertEqual(center.history, [entry])
        center.channel = .beta
        XCTAssertEqual(center.historyState, .loaded)
        XCTAssertTrue(center.history.isEmpty)
        center.channel = .stable
        XCTAssertEqual(center.historyState, .partial)
        await center.loadHistory(force: true) { OTAReleaseHistory(schemaVersion: 1, releases: []) }
        XCTAssertEqual(center.historyState, .loaded)
        XCTAssertTrue(center.history.isEmpty)
    }

    private func makeManifest(
        version: String = "5.3.0",
        buildNumber: Int = 53000001,
        downloadURL: String = "https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.3.0",
        sha256: String? = nil,
        rolloutPercentage: Int = 100,
        revoked: Bool = false
    ) -> OTAReleaseManifest {
        OTAReleaseManifest(
            schemaVersion: 1,
            sequence: 1,
            version: version,
            buildNumber: buildNumber,
            channel: .stable,
            releaseDate: "2026-12-02T00:00:00Z",
            minimumIOS: "26.0",
            minimumSupportedVersion: "5.1.2",
            downloadURL: downloadURL,
            fileSize: 1024,
            sha256: sha256 ?? validSHA256(),
            signature: "",
            keyID: "ota-2026-01",
            changelog: OTAChangelog(zh: ["测试更新"], en: ["Test update"]),
            rolloutPercentage: rolloutPercentage,
            revoked: revoked,
            resourceManifestURL: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/index.json"
        )
    }

    private func makeAnnouncement(
        id: String, severity: OTAAnnouncementSeverity = .info,
        dismissible: Bool = true, enabled: Bool = true
    ) -> OTAAnnouncement {
        OTAAnnouncement(
            id: id, type: .release, severity: severity,
            title: OTALocalizedText(zh: "标题", en: "Title"), body: OTALocalizedText(zh: "正文", en: "Body"),
            publishedAt: "2025-12-01T00:00:00Z", expiresAt: nil,
            relatedVersion: "5.3.0", dismissible: dismissible, enabled: enabled
        )
    }

    // MARK: - Semantic version

    func testSemanticVersionGreaterThan() {
        let newer = OTASemanticVersion("5.3.0")
        let older = OTASemanticVersion("5.1.2")
        XCTAssertNotNil(newer); XCTAssertNotNil(older)
        XCTAssertGreaterThan(newer!, older!)
    }

    func testSemanticVersionEquality() {
        XCTAssertEqual(OTASemanticVersion("5.1.2"), OTASemanticVersion("5.1.2"))
    }

    func testSemanticVersionParsesTwoComponentVersion() {
        let version = OTASemanticVersion("26.0")
        XCTAssertNotNil(version)
        XCTAssertEqual(version, OTASemanticVersion("26.0.0"))
    }

    func testSemanticVersionRejectsInvalidStrings() {
        XCTAssertNil(OTASemanticVersion(""))
        XCTAssertNil(OTASemanticVersion("abc"))
        XCTAssertNil(OTASemanticVersion("5.x.0"))
        XCTAssertNil(OTASemanticVersion("5..1"))
    }

    // MARK: - Compatibility (minimum iOS)

    func testMinimumIOSSatisfiedByEqualDeviceVersion() {
        let manifest = makeManifest()
        let minimum = OTASemanticVersion(manifest.minimumIOS)
        let device = OTASemanticVersion("26.0")
        XCTAssertNotNil(minimum); XCTAssertNotNil(device)
        XCTAssertGreaterThanOrEqual(device!, minimum!)
    }

    func testMinimumIOSNotSatisfiedByOlderDeviceVersion() {
        let manifest = makeManifest()
        let minimum = OTASemanticVersion(manifest.minimumIOS)
        let device = OTASemanticVersion("25.0")
        XCTAssertNotNil(minimum); XCTAssertNotNil(device)
        XCTAssertLessThan(device!, minimum!)
    }

    // MARK: - Rollout

    func testRolloutBucketIsStableForSameInstallID() {
        let first = OTARollout.bucket(installID: "install-001")
        for _ in 0..<10 { XCTAssertEqual(OTARollout.bucket(installID: "install-001"), first) }
    }

    func testRolloutZeroPercentNeverIncludes() {
        for index in 0..<50 {
            XCTAssertFalse(OTARollout.isIncluded(installID: "install-\(index)", percentage: 0))
        }
    }

    func testRolloutHundredPercentAlwaysIncludes() {
        for index in 0..<50 {
            XCTAssertTrue(OTARollout.isIncluded(installID: "install-\(index)", percentage: 100))
        }
    }

    func testRolloutBucketsStayInRangeAndSpread() {
        var buckets = Set<Int>()
        for index in 0..<100 {
            let bucket = OTARollout.bucket(installID: "install-\(index)")
            XCTAssertTrue((0..<100).contains(bucket))
            buckets.insert(bucket)
        }
        XCTAssertGreaterThan(buckets.count, 50, "Different install IDs should spread across buckets")
    }

    // MARK: - Manifest validation

    func testValidManifestPassesValidation() throws {
        XCTAssertNoThrow(try makeManifest().validate())
    }

    func testManifestWithMaliciousHostThrows() {
        let manifest = makeManifest(downloadURL: "https://evil.example.com/x.ipa")
        XCTAssertThrowsError(try manifest.validate()) { XCTAssertTrue($0 is OTAError) }
    }

    func testManifestWithHTTPDownloadURLThrows() {
        let manifest = makeManifest(downloadURL: "http://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.3.0")
        XCTAssertThrowsError(try manifest.validate()) { XCTAssertTrue($0 is OTAError) }
    }

    func testManifestWithInvalidSHA256Throws() {
        let manifest = makeManifest(sha256: "not-a-sha256")
        XCTAssertThrowsError(try manifest.validate()) { XCTAssertTrue($0 is OTAError) }
    }

    func testManifestWithRolloutOutOfRangeThrows() {
        XCTAssertThrowsError(try makeManifest(rolloutPercentage: 101).validate())
        XCTAssertThrowsError(try makeManifest(rolloutPercentage: -1).validate())
    }

    func testManifestDecodingMissingFieldThrows() {
        let json = #"{"schemaVersion":1,"sequence":1,"version":"5.3.0"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(OTAReleaseManifest.self, from: Data(json.utf8)))
    }

    // MARK: - Replay and downgrade protection

    func testStoreRecordSequenceRejectsReplay() {
        let store = makeStore()
        XCTAssertTrue(store.recordSequence(5, for: .root))
        XCTAssertFalse(store.recordSequence(3, for: .root), "更旧的序号属于重放，必须拒绝")
        XCTAssertTrue(store.recordSequence(5, for: .root), "相同序号是同一清单的重复获取，幂等接受")
        XCTAssertEqual(store.highestSeenSequence(for: .root), 5)
    }

    func testBetaDoesNotRaiseStableOrRootReplayFloor() {
        defaults.set(2, forKey: "ota.highestSeenSequence")
        let store = makeStore()
        XCTAssertTrue(store.recordSequence(3, for: .channel(.beta)))
        XCTAssertTrue(store.recordSequence(2, for: .root))
        XCTAssertTrue(store.recordSequence(2, for: .channel(.stable)))
        XCTAssertTrue(store.recordSequence(2, for: .channel(.nightly)))
        XCTAssertFalse(store.recordSequence(1, for: .channel(.stable)))
        XCTAssertFalse(makeStore().recordSequence(2, for: .channel(.beta)), "测试通道防重放状态必须持久化")
        XCTAssertEqual(defaults.integer(forKey: "ota.highestSeenSequence"), 2)
    }

    func testEvaluateOlderManifestIsUpToDate() {
        let status = OTAUpdateEvaluator.evaluate(
            currentVersion: OTASemanticVersion("5.3.0")!, currentBuild: 53000001,
            manifest: makeManifest(version: "5.1.2", buildNumber: 51000003),
            installID: "install-001", ignoredVersions: [])
        XCTAssertEqual(status, .upToDate)
    }

    func testEvaluateRevokedManifestWarns() {
        let status = OTAUpdateEvaluator.evaluate(
            currentVersion: OTASemanticVersion("5.1.2")!, currentBuild: 51000003,
            manifest: makeManifest(revoked: true),
            installID: "install-001", ignoredVersions: [])
        XCTAssertEqual(status, .revokedWarning)
    }

    func testEvaluateIgnoredVersionIsIgnored() {
        let status = OTAUpdateEvaluator.evaluate(
            currentVersion: OTASemanticVersion("5.1.2")!, currentBuild: 51000003,
            manifest: makeManifest(),
            installID: "install-001", ignoredVersions: ["5.3.0"])
        XCTAssertEqual(status, .ignored)
    }

    func testEvaluateNewerManifestIsUpdateAvailable() {
        let status = OTAUpdateEvaluator.evaluate(
            currentVersion: OTASemanticVersion("5.1.2")!, currentBuild: 51000003,
            manifest: makeManifest(),
            installID: "install-001", ignoredVersions: [])
        XCTAssertEqual(status, .updateAvailable(forced: false))
    }

    func testOptOutAllowsOnlyManualChecksAndSeparatesSuccessfulChecks() {
        let store = makeStore()
        store.autoCheckEnabled = false
        XCTAssertFalse(makeStore().allowsCheck(manual: false))
        XCTAssertTrue(store.allowsCheck(manual: true))
        store.recordCheckNow()
        let stable = store.lastCheckDate
        XCTAssertNotNil(stable)
        store.channel = .beta
        XCTAssertNil(store.lastCheckDate)
        store.channel = .stable
        XCTAssertEqual(store.lastCheckDate, stable)
    }

    func testIgnoreTargetsOnlyOneBuildInOneChannelAndCanBeReversed() {
        let store = makeStore()
        let first = makeManifest()
        var next = first
        next.buildNumber += 1
        store.ignoreBuild(first)
        XCTAssertEqual(makeStore().ignoredVersions(matching: first), [first.version])
        XCTAssertTrue(store.ignoredVersions(matching: next).isEmpty)
        store.channel = .beta
        var beta = first
        beta.channel = .beta
        XCTAssertTrue(store.ignoredVersions(matching: beta).isEmpty)
        store.channel = .stable
        store.restoreBuild(OTAStore.buildLabel(first))
        XCTAssertTrue(store.ignoredBuilds.isEmpty)
    }

    func testChannelCheckpointRejectsBuildDigestAndRevocationChanges() {
        let release = makeManifest()
        let saved = OTAUpdateCenter.Checkpoint(manifest: release, phase: .paused, file: nil, paused: true)
        XCTAssertTrue(saved.matches(release))
        var other = release
        other.channel = .beta
        XCTAssertFalse(saved.matches(other))
        XCTAssertFalse(saved.matches(makeManifest(buildNumber: 53000002)))
        XCTAssertFalse(saved.matches(makeManifest(sha256: String(repeating: "a", count: 64))))
        XCTAssertFalse(saved.matches(makeManifest(revoked: true)))
        XCTAssertFalse(OTAUpdateCenter.Checkpoint(manifest: release, phase: .completed, file: nil,
                                                  paused: false).matches(release))
        XCTAssertTrue(OTATransferPhase.interrupted.canResume)
        XCTAssertFalse(OTATransferPhase.reconnecting.canResume)
    }

    func testStoreIgnoreVersionRoundTrip() {
        let store = makeStore()
        XCTAssertTrue(store.ignoredVersions.isEmpty)
        store.ignore(version: "5.3.0")
        XCTAssertTrue(store.ignoredVersions.contains("5.3.0"))
    }

    // MARK: - SHA256

    func testSHA256KnownVectorABC() {
        XCTAssertEqual(
            OTASHA256.hexDigest(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSHA256FileDigestMatchesDataDigest() throws {
        // Cross the stream's 1 MiB read boundary and keep the final byte distinct.
        var data = Data(repeating: 0x61, count: 1 << 20)
        data.append(0x00)
        let url = tempDirectory.appendingPathComponent("digest.bin")
        try data.write(to: url)
        XCTAssertEqual(try OTASHA256.fileDigest(url), OTASHA256.hexDigest(data))
        XCTAssertEqual(OTASHA256.hexDigest(data), BackupEngine.sha256Hex(of: data))
        XCTAssertEqual(Data(BackupEngine.sha256Digest(of: data)).count, 32)
        try Data().write(to: url)
        XCTAssertEqual(try OTASHA256.fileDigest(url), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertThrowsError(try OTASHA256.fileDigest(url.appendingPathExtension("missing")))
    }

    // MARK: - Ed25519 signing

    func testSignatureVerifyManifestSucceedsAndDetectsTampering() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKey = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        var manifest = makeManifest()
        manifest.signature = ""
        let canonical = OTAReleaseManifest.canonicalData(for: manifest)
        let signature = try privateKey.signature(for: canonical)
        manifest.signature = signature.base64EncodedString()
        XCTAssertTrue(OTASignatureVerifier.verifyManifest(manifest, keys: [publicKey]))

        var tampered = manifest
        tampered.version = "9.9.9"
        XCTAssertFalse(OTASignatureVerifier.verifyManifest(tampered, keys: [publicKey]))
    }

    func testAuroraManifestSignsTheIdentityAndUsesAnIndependentChannel() throws {
        let signingKey = Curve25519.Signing.PrivateKey()
        let key = OTAPublicKey(keyID: "ota-2026-01",
                               base64: signingKey.publicKey.rawRepresentation.base64EncodedString(),
                               revoked: false)
        var manifest = makeManifest()
        manifest.schemaVersion = 2
        XCTAssertThrowsError(try manifest.validate())
        manifest.bundleIdentifier = OTAConfig.releaseBundleIdentifier
        try manifest.validate()
        manifest.signature = try signingKey.signature(for: OTAReleaseManifest.canonicalData(for: manifest))
            .base64EncodedString()
        XCTAssertTrue(OTASignatureVerifier.verifyManifest(manifest, keys: [key]))
        manifest.bundleIdentifier = "com.huami.gestultx"
        XCTAssertThrowsError(try manifest.validate())
        XCTAssertFalse(OTASignatureVerifier.verifyManifest(manifest, keys: [key]))
        XCTAssertTrue(OTAConfig.channelURL(.stable).path.hasSuffix("/ota/aurora/channels/stable.json"))
    }

    func testAuroraInstallerPackageMustMatchSignedIdentityVersionAndBytes() throws {
        let url = tempDirectory.appendingPathComponent("fixture.ipa")
        let archive = try Archive(url: url, accessMode: .create)
        var manifest = makeManifest(version: "5.5.0", buildNumber: 55000003)
        manifest.schemaVersion = 2
        manifest.bundleIdentifier = OTAConfig.releaseBundleIdentifier
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": OTAConfig.releaseBundleIdentifier,
            "CFBundleShortVersionString": manifest.version,
            "CFBundleVersion": String(manifest.buildNumber),
        ], format: .binary, options: 0)
        try archive.addEntry(with: "Payload/Aurora.app/Info.plist", type: .file,
                             uncompressedSize: Int64(plist.count)) { position, size in
            plist.subdata(in: Int(position)..<(Int(position) + size))
        }
        // 历史 Aurora 正式包为 Full 形态：分享+小组件+隧道
        // 扩展齐全，包型组件校验才放行（组件集口径与签名侧
        // SigningPolicy 同步，线 K 5090a872）。
        for (appex, identifier) in [
            ("GestaltXShare", OTAConfig.releaseBundleIdentifier + ".ShareExtension"),
            ("LilaShiftWidgets", OTAConfig.releaseBundleIdentifier + ".Widgets"),
            ("LilaShiftPacketTunnel", OTAConfig.releaseBundleIdentifier + ".PacketTunnel"),
        ] {
            let appexPlist = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": identifier,
            ], format: .binary, options: 0)
            try archive.addEntry(
                with: "Payload/Aurora.app/PlugIns/\(appex).appex/Info.plist",
                type: .file, uncompressedSize: Int64(appexPlist.count)) { position, size in
                appexPlist.subdata(in: Int(position)..<(Int(position) + size))
            }
        }
        let bytes = try Data(contentsOf: url)
        manifest.fileSize = Int64(bytes.count)
        manifest.sha256 = OTASHA256.hexDigest(bytes)
        try OTADownloader.validatePackage(url, against: manifest)

        var changed = manifest
        changed.buildNumber += 1
        XCTAssertThrowsError(try OTADownloader.validatePackage(url, against: changed))
        changed = manifest
        changed.version = "5.5.1"
        XCTAssertThrowsError(try OTADownloader.validatePackage(url, against: changed))
        changed = manifest
        changed.bundleIdentifier = "com.huami.gestultx"
        XCTAssertThrowsError(try OTADownloader.validatePackage(url, against: changed))
        changed = manifest
        changed.sha256 = validSHA256()
        XCTAssertThrowsError(try OTADownloader.validatePackage(url, against: changed))
    }

    func testSignatureVerifyRawData() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKey = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        let data = Data("payload".utf8)
        let signature = try privateKey.signature(for: data)
        XCTAssertTrue(OTASignatureVerifier.verify(
            signatureBase64: signature.base64EncodedString(), data: data, key: publicKey))
        XCTAssertFalse(OTASignatureVerifier.verify(
            signatureBase64: signature.base64EncodedString(), data: Data("other".utf8), key: publicKey))
    }

    /// 跨语言签名夹具：签名由仓库外签名工具（OpenSSL + Python）按
    /// OTAReleaseManifest.canonicalData 的规则离线生成——字段集与结构体
    /// 一致（多余键不参与）、signature 置空、键排序、紧凑分隔符、
    /// 正斜杠转义为 \/、非 ASCII 输出原始 UTF-8。若发布流水线的
    /// 签名实现与客户端规范化规则不一致，本测试必然失败，
    /// 因此它同时是 ota-release 工作流签名步骤的兼容性门禁。
    func testSignatureVerifyExternalFixture() {
        var manifest = makeManifest()
        manifest.keyID = "ota-test-fixture"
        manifest.signature = "QMkQGwKW6PqzJCU5k/0zJiUb2PUr8oWMEZyhnckjGftP0ZBOnH3OKOMyFIgSKRhTspulBRVgYfctbjFqp7EmDg=="
        let fixtureKey = OTAPublicKey(
            keyID: "ota-test-fixture",
            base64: "u/kiKNM/WzO/SI8SR1ec2eXlBHgHnEXqqnNA4kO5GbI=",
            revoked: false)
        XCTAssertTrue(OTASignatureVerifier.verifyManifest(manifest, keys: [fixtureKey]))

        var tampered = manifest
        tampered.fileSize = 2048
        XCTAssertFalse(OTASignatureVerifier.verifyManifest(tampered, keys: [fixtureKey]))
    }

    // MARK: - Resource engine: atomic replace and rollback

    func testResourceApplyReplaceAndRollback() async throws {
        let store = makeStore()
        let client = OTAClient(store: store)
        let engine = OTAResourceEngine(store: store, client: client)

        let dataA = Data("resource-v1".utf8)
        let entryV1 = OTAResourceEntry(
            id: "network-rules", category: .networkRules, version: 1,
            updatedAt: "2026-12-02T00:00:00Z", fileSize: Int64(dataA.count),
            sha256: OTASHA256.hexDigest(dataA),
            url: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/network-rules.json",
            minimumClientVersion: "5.1.2")
        try await engine.apply(entry: entryV1, data: dataA)
        // XCTUnwrap 的参数是 autoclosure，不支持在其中 await，先把值取出来。
        let localV1 = await engine.localFileURL(for: "network-rules")
        let urlV1 = try XCTUnwrap(localV1)
        XCTAssertEqual(try Data(contentsOf: urlV1), dataA)

        let dataB = Data("resource-v2".utf8)
        let entryV2 = OTAResourceEntry(
            id: "network-rules", category: .networkRules, version: 2,
            updatedAt: "2026-12-02T00:00:00Z", fileSize: Int64(dataB.count),
            sha256: OTASHA256.hexDigest(dataB),
            url: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/network-rules.json",
            minimumClientVersion: "5.1.2")
        try await engine.apply(entry: entryV2, data: dataB)
        let localV2 = await engine.localFileURL(for: "network-rules")
        let urlV2 = try XCTUnwrap(localV2)
        XCTAssertEqual(try Data(contentsOf: urlV2), dataB)
        let record = await engine.record(for: "network-rules")
        XCTAssertEqual(record?.version, 2)

        try await engine.rollback(id: "network-rules")
        let localRolledBack = await engine.localFileURL(for: "network-rules")
        let urlRolledBack = try XCTUnwrap(localRolledBack)
        XCTAssertEqual(try Data(contentsOf: urlRolledBack), dataA)
    }

    func testResourceApplyRejectsHashMismatch() async throws {
        let store = makeStore()
        let engine = OTAResourceEngine(store: store, client: OTAClient(store: store))
        let data = Data("resource-v1".utf8)
        let entry = OTAResourceEntry(
            id: "network-rules", category: .networkRules, version: 1,
            updatedAt: "2026-12-02T00:00:00Z", fileSize: Int64(data.count),
            sha256: OTASHA256.hexDigest(Data("different".utf8)),
            url: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/network-rules.json",
            minimumClientVersion: "5.1.2")
        do {
            try await engine.apply(entry: entry, data: data)
            XCTFail("apply must reject a SHA256 mismatch")
        } catch {
            XCTAssertTrue(error is OTAError)
        }
    }

    func testResourceNeedsUpdate() async {
        let store = makeStore()
        let engine = OTAResourceEngine(store: store, client: OTAClient(store: store))
        let entry = OTAResourceEntry(
            id: "network-rules", category: .networkRules, version: 1,
            updatedAt: "2026-12-02T00:00:00Z", fileSize: 1,
            sha256: validSHA256(),
            url: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/network-rules.json",
            minimumClientVersion: "5.1.2")
        let needs = await engine.needsUpdate(entry, clientVersion: OTASemanticVersion("5.3.0")!)
        XCTAssertTrue(needs, "No local record means an update is needed")
    }

    func testClientConstructionDoesNotTouchNetwork() async {
        let store = makeStore()
        _ = OTAClient(store: store)
        XCTAssertEqual(store.highestSeenSequence(for: .root), 0)
        for channel in OTAChannel.allCases {
            XCTAssertEqual(store.highestSeenSequence(for: .channel(channel)), 0)
        }
    }

    // MARK: - Announcements

    func testAnnouncementFilterHidesDisabled() {
        let store = makeStore()
        let visible = OTAAnnouncementFilter.visible(
            [makeAnnouncement(id: "a1"), makeAnnouncement(id: "a2", enabled: false)],
            store: store, now: Date(timeIntervalSince1970: 1764547200))
        XCTAssertEqual(visible.map(\.id), ["a1"])
    }

    func testAnnouncementFilterHidesDismissedNormalButKeepsCritical() {
        let store = makeStore()
        store.markAnnouncementDismissed(id: "normal")
        store.markAnnouncementDismissed(id: "critical")
        let visible = OTAAnnouncementFilter.visible(
            [makeAnnouncement(id: "normal"), makeAnnouncement(id: "critical", severity: .critical)],
            store: store, now: Date(timeIntervalSince1970: 1764547200))
        XCTAssertEqual(visible.map(\.id), ["critical"])
    }

    func testAnnouncementReadState() {
        let store = makeStore()
        let announcement = makeAnnouncement(id: "a1")
        XCTAssertTrue(OTAAnnouncementFilter.isUnread(announcement, store: store))
        store.markAnnouncementRead(id: "a1")
        XCTAssertTrue(store.readAnnouncementIDs.contains("a1"))
        XCTAssertFalse(OTAAnnouncementFilter.isUnread(announcement, store: store))
    }

    func testAnnouncementSilenceIsRecorded() {
        let store = makeStore()
        store.markAnnouncementSilenced(id: "a1")
        XCTAssertTrue(store.silencedAnnouncementIDs.contains("a1"))
    }

    // MARK: - Announcement popup (show once per id)

    func testAnnouncementPopupFirstTimePresents() {
        let store = makeStore()
        let candidate = OTAAnnouncementFilter.popupCandidate(
            [makeAnnouncement(id: "release-5.8.0-58000054")], store: store,
            now: Date(timeIntervalSince1970: 1764547200))
        XCTAssertEqual(candidate?.id, "release-5.8.0-58000054")
    }

    func testAnnouncementPopupClosedDoesNotPresentAgain() {
        let store = makeStore()
        let list = [makeAnnouncement(id: "a1")]
        let now = Date(timeIntervalSince1970: 1764547200)
        XCTAssertEqual(
            OTAAnnouncementFilter.popupCandidate(list, store: store, now: now)?.id, "a1")
        store.markAnnouncementPopupClosed(id: "a1")
        XCTAssertTrue(store.popupShownAnnouncementIDs.contains("a1"))
        XCTAssertTrue(store.readAnnouncementIDs.contains("a1"))
        XCTAssertNil(OTAAnnouncementFilter.popupCandidate(list, store: store, now: now))
        // 已读记录持久化在同一 defaults 里，升级重开不重置。
        let reopened = makeStore()
        XCTAssertNil(OTAAnnouncementFilter.popupCandidate(list, store: reopened, now: now))
    }

    func testAnnouncementPopupNewIDPresentsAgain() {
        let store = makeStore()
        let now = Date(timeIntervalSince1970: 1764547200)
        store.markAnnouncementPopupClosed(id: "a1")
        let candidate = OTAAnnouncementFilter.popupCandidate(
            [makeAnnouncement(id: "a1"), makeAnnouncement(id: "a2")],
            store: store, now: now)
        XCTAssertEqual(candidate?.id, "a2")
    }

    func testAnnouncementPopupFetchFailurePresentsNothing() {
        let store = makeStore()
        // 拉取失败时上层保留空集合：不弹窗。
        XCTAssertNil(OTAAnnouncementFilter.popupCandidate(
            [], store: store, now: Date(timeIntervalSince1970: 1764547200)))
        // 已读（消息中心读过）或已关闭的公告也不弹。
        store.markAnnouncementRead(id: "read")
        store.markAnnouncementDismissed(id: "dismissed")
        XCTAssertNil(OTAAnnouncementFilter.popupCandidate(
            [makeAnnouncement(id: "read"), makeAnnouncement(id: "dismissed")],
            store: store, now: Date(timeIntervalSince1970: 1764547200)))
    }

    // MARK: - Feature flags

    func testFeatureFlagDisabledIsOff() {
        let flag = OTAFeatureFlag(key: "network-hub", enabled: false, minimumIOS: nil, minimumClientVersion: nil, rolloutPercentage: 0)
        XCTAssertFalse(OTAFeatureFlagEvaluator.isEnabled(flag, deviceIOS: OTASemanticVersion("26.0")!, clientVersion: OTASemanticVersion("5.3.0")!, installID: "install-001"))
    }

    func testFeatureFlagMinimumIOSAboveDeviceIsOff() {
        let flag = OTAFeatureFlag(key: "x", enabled: true, minimumIOS: "27.0", minimumClientVersion: nil, rolloutPercentage: 100)
        XCTAssertFalse(OTAFeatureFlagEvaluator.isEnabled(flag, deviceIOS: OTASemanticVersion("26.0")!, clientVersion: OTASemanticVersion("5.3.0")!, installID: "install-001"))
    }

    func testFeatureFlagRolloutZeroIsOff() {
        let flag = OTAFeatureFlag(key: "x", enabled: true, minimumIOS: nil, minimumClientVersion: nil, rolloutPercentage: 0)
        XCTAssertFalse(OTAFeatureFlagEvaluator.isEnabled(flag, deviceIOS: OTASemanticVersion("26.0")!, clientVersion: OTASemanticVersion("5.3.0")!, installID: "install-001"))
    }

    // MARK: - Root signature & keyring (5.4.0 hardening)

    func testRootSignatureVerifyRawBytes() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKey = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        let rootData = Data("{\"schemaVersion\":1}".utf8)
        let signature = try privateKey.signature(for: rootData)
        XCTAssertTrue(OTASignatureVerifier.verifyRaw(
            signatureBase64: signature.base64EncodedString(), data: rootData, keys: [publicKey]))
        XCTAssertFalse(OTASignatureVerifier.verifyRaw(
            signatureBase64: signature.base64EncodedString(),
            data: Data("{\"schemaVersion\":2}".utf8), keys: [publicKey]))
    }

    func testKeyringAnnouncedKeyEnablesRotation() throws {
        // 轮换：根清单（经旧密钥验签）公告新密钥后，
        // 用新密钥签名的通道清单必须能通过有效密钥环验签。
        let oldPrivate = Curve25519.Signing.PrivateKey()
        let newPrivate = Curve25519.Signing.PrivateKey()
        let builtIn = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: oldPrivate.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        let announced = OTARootSigning(
            algorithm: "Ed25519", keyID: "ota-2026-02",
            publicKey: newPrivate.publicKey.rawRepresentation.base64EncodedString())
        let ring = OTASigningKeyring.effectiveKeys(builtIn: [builtIn], announced: announced, revokedKeyIDs: [])
        XCTAssertEqual(Set(ring.map(\.keyID)), ["ota-2026-01", "ota-2026-02"])

        var manifest = makeManifest()
        manifest.keyID = "ota-2026-02"
        let canonical = OTAReleaseManifest.canonicalData(for: manifest)
        manifest.signature = try newPrivate.signature(for: canonical).base64EncodedString()
        XCTAssertTrue(OTASignatureVerifier.verifyManifest(manifest, keys: ring))
    }

    func testKeyringRevokedKeyIDIsRejected() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let builtIn = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        let ring = OTASigningKeyring.effectiveKeys(
            builtIn: [builtIn], announced: nil, revokedKeyIDs: ["ota-2026-01"])
        XCTAssertTrue(ring.isEmpty)

        var manifest = makeManifest()
        let canonical = OTAReleaseManifest.canonicalData(for: manifest)
        manifest.signature = try privateKey.signature(for: canonical).base64EncodedString()
        XCTAssertFalse(OTASignatureVerifier.verifyManifest(manifest, keys: ring))
    }

    func testKeyringIgnoresMalformedAnnouncedKey() {
        let builtIn = OTAPublicKey(keyID: "ota-2026-01", base64: "AAAA", revoked: false)
        let announced = OTARootSigning(algorithm: "Ed25519", keyID: "ota-2026-02", publicKey: "!!!not-base64!!!")
        let ring = OTASigningKeyring.effectiveKeys(builtIn: [builtIn], announced: announced, revokedKeyIDs: [])
        XCTAssertEqual(ring.map(\.keyID), ["ota-2026-01"])
    }

    func testRevokedListDecodesKeyIDsAndLegacyDocuments() throws {
        let withKeys = Data(#"{"schemaVersion":1,"updatedAt":"2026-12-02T00:00:00Z","revoked":[],"revokedKeyIDs":["ota-2025-01"]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(OTARevokedList.self, from: withKeys).revokedKeyIDs, ["ota-2025-01"])
        let legacy = Data(#"{"schemaVersion":1,"updatedAt":"2026-12-02T00:00:00Z","revoked":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(OTARevokedList.self, from: legacy).revokedKeyIDs)
    }

    func testRootManifestDecodesSigningBlock() throws {
        let json = Data(#"{"schemaVersion":1,"sequence":3,"generatedAt":"2026-12-02T00:00:00Z","channels":[],"resourceIndexURL":"https://fafa888uk.github.io/x","announcementsURL":"https://fafa888uk.github.io/x","featureFlagsURL":"https://fafa888uk.github.io/x","revokedVersionsURL":"https://fafa888uk.github.io/x","signing":{"algorithm":"Ed25519","keyID":"ota-2026-02","publicKey":"AAAA"}}"#.utf8)
        let root = try JSONDecoder().decode(OTARootManifest.self, from: json)
        XCTAssertEqual(root.signing?.keyID, "ota-2026-02")
    }

    func testFeatureFlagAllConditionsMetIsOn() {
        let flag = OTAFeatureFlag(key: "ota.update-center", enabled: true, minimumIOS: "26.0", minimumClientVersion: "5.1.2", rolloutPercentage: 100)
        XCTAssertTrue(OTAFeatureFlagEvaluator.isEnabled(flag, deviceIOS: OTASemanticVersion("26.0")!, clientVersion: OTASemanticVersion("5.3.0")!, installID: "install-001"))
    }

    // The gate the three feature surfaces actually read:
    // only an explicitly evaluated false closes a feature;
    // a missing key (offline, document not fetched, key not
    // published) leaves it enabled.
    func testRemoteFeatureGateSemantics() {
        XCTAssertTrue(OTAFeatureGate.isEnabled([:], key: OTAFeatureFlagKey.networkHub))
        XCTAssertTrue(OTAFeatureGate.isEnabled([OTAFeatureFlagKey.networkHub: true],
                                               key: OTAFeatureFlagKey.networkHub))
        XCTAssertFalse(OTAFeatureGate.isEnabled([OTAFeatureFlagKey.networkHub: false],
                                                key: OTAFeatureFlagKey.networkHub))
        XCTAssertTrue(OTAFeatureGate.isEnabled([OTAFeatureFlagKey.networkHub: false],
                                               key: OTAFeatureFlagKey.updateCenter))
    }

    // The client-side keys must match the published flags
    // document verbatim, or the gates would never fire.
    func testRemoteFeatureGateKeysMatchPublishedDocument() {
        XCTAssertEqual(OTAFeatureFlagKey.updateCenter, "ota.update-center")
        XCTAssertEqual(OTAFeatureFlagKey.resourceCenter, "ota.resource-center")
        XCTAssertEqual(OTAFeatureFlagKey.networkHub, "network-hub")
    }
}


// MARK: - Diagnostic discipline (stage + mapping + raw-code rules)

final class DiagnosticDisciplineTests: XCTestCase {
    func testRawCodeValidationAcceptsPlainIntegers() {
        XCTAssertEqual(LilaRawCode.validated("404"), 404)
        XCTAssertEqual(LilaRawCode.validated("-128"), -128)
        XCTAssertEqual(LilaRawCode.validated(" 500 "), 500)
        XCTAssertEqual(LilaRawCode.validated("0"), 0)
    }

    func testRawCodeValidationRejectsNonNumericText() {
        XCTAssertNil(LilaRawCode.validated(""))
        XCTAssertNil(LilaRawCode.validated("abc"))
        XCTAssertNil(LilaRawCode.validated("404 Not Found"))
        XCTAssertNil(LilaRawCode.validated("-"))
        XCTAssertNil(LilaRawCode.validated("+12"))
        XCTAssertNil(LilaRawCode.validated("12.5"))
        XCTAssertNil(LilaRawCode.validated("https://example.com/?token=1"))
    }

    func testRawCodeValidationRejectsOverlongTokens() {
        XCTAssertNil(LilaRawCode.validated("1234567890123"))
        XCTAssertNil(LilaRawCode.validated("-123456789012"))
    }

    func testOTAHTTPStatusCarriesValidatedRawCode() {
        let diagnostic = OTAError.httpStatus(503).diagnostic
        XCTAssertEqual(diagnostic.rawCode, 503)
        XCTAssertEqual(diagnostic.stage, OTAStage.manifestFetch.rawValue)
        XCTAssertEqual(diagnostic.category, "httpStatus")
        XCTAssertTrue(diagnostic.isMapped)
        XCTAssertEqual(diagnostic.outcome, .failed)
        XCTAssertEqual(diagnostic.recoveryAction, "retry")
    }

    func testOTAFreeTextPayloadsNeverReachDiagnostic() {
        let secret = "https://example.com/manifest.json?token=SECRET"
        for error in [OTAError.network(secret), OTAError.io(secret),
                      OTAError.invalidManifest(secret), OTAError.resourceCorrupted(secret)] {
            let diagnostic = error.diagnostic
            XCTAssertNil(diagnostic.rawCode)
            XCTAssertFalse(diagnostic.logLine.contains("SECRET"))
            XCTAssertNil(diagnostic.messageKey)
        }
    }

    func testOTACancelledMapsToCancelledOutcome() {
        let diagnostic = OTAError.cancelled.diagnostic
        XCTAssertEqual(diagnostic.outcome, .cancelled)
        XCTAssertEqual(diagnostic.stage, OTAStage.download.rawValue)
    }

    func testOTARecoveryActions() {
        XCTAssertEqual(OTAError.network("x").diagnostic.recoveryAction, "checkNetwork")
        XCTAssertEqual(OTAError.notOnWiFi.diagnostic.recoveryAction, "connectWiFi")
        XCTAssertEqual(OTAError.insufficientStorage.diagnostic.recoveryAction, "freeStorage")
        XCTAssertEqual(OTAError.insufficientStorage.diagnostic.stage,
                       OTAStage.installPrepare.rawValue)
        XCTAssertEqual(OTAError.signatureInvalid.diagnostic.recoveryAction, "none")
    }

    func testEveryOTAErrorCaseProducesCompleteDiagnostic() {
        let errors: [OTAError] = [
            .invalidManifest("x"), .staleManifest, .downgradeBlocked,
            .unsignedManifest, .signatureInvalid, .checksumMismatch,
            .packageIdentityMismatch, .httpStatus(404), .network("x"),
            .insufficientStorage, .fileTooLarge, .cancelled, .notOnWiFi,
            .resourceCorrupted("x"), .io("x")
        ]
        for error in errors {
            let diagnostic = error.diagnostic
            XCTAssertFalse(diagnostic.stage.isEmpty, "\(error)")
            XCTAssertFalse(diagnostic.category.isEmpty, "\(error)")
            XCTAssertTrue(diagnostic.isMapped, "\(error)")
        }
    }

    func testGestaltFailureDiagnosticIsUnmappedAndKeepsOnlyKey() {
        let diagnostic = GestaltFailure("Some failure").diagnostic(stage: .liveRead)
        XCTAssertFalse(diagnostic.isMapped)
        XCTAssertEqual(diagnostic.category, "gestaltFailure")
        XCTAssertEqual(diagnostic.messageKey, "Some failure")
        XCTAssertEqual(diagnostic.stage, GestaltStage.liveRead.rawValue)
        XCTAssertNil(diagnostic.rawCode)
    }

    func testDiagnosticLogLineContainsTokensOnly() {
        let line = OTAError.httpStatus(404).diagnostic.logLine
        XCTAssertTrue(line.contains("stage=manifestFetch"))
        XCTAssertTrue(line.contains("code=404"))
        XCTAssertFalse(line.contains("http://"))
    }
}

// MARK: - resumeData 会话标识兼容校验（任务 20261210-1541）

final class OTAResumeDataCompatibilityTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "OTAResumeDataCompatibilityTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OTAResumeDataCompatibilityTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: defaultsSuiteName)
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        defaults = nil
        tempDirectory = nil
        super.tearDown()
    }

    /// 构造测试用 resumeData：只放判定需要的键，不依赖真实网络与会话。
    private func makeResumeData(identifier: String?) throws -> Data {
        var dictionary: [String: Any] = [
            "NSURLSessionResumeInfoTempFileName": "CFNetworkDownload_test.tmp",
        ]
        if let identifier {
            dictionary[OTADownloader.resumeInfoBackgroundIdentifierKey] = identifier
        }
        return try PropertyListSerialization.data(
            fromPropertyList: dictionary, format: .binary, options: 0)
    }

    func testBackgroundPolicyAndResumeDataStayTogether() throws {
        let restricted = OTADownloader.configuration(wifiOnly: true)
        let standard = OTADownloader.configuration(wifiOnly: false)
        XCTAssertFalse(restricted.allowsCellularAccess)
        XCTAssertTrue(standard.allowsCellularAccess)
        XCTAssertNotEqual(restricted.identifier, standard.identifier)
        let data = try makeResumeData(identifier: standard.identifier)
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(data, wifiOnly: true), .incompatibleDiscarded)
        let wifi = try makeResumeData(identifier: restricted.identifier)
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(wifi, wifiOnly: true), .compatible)
        XCTAssertFalse(OTATransferPhase.completed.canResume)
        XCTAssertFalse(OTATransferPhase.completed.allowsStart)
        XCTAssertTrue(OTATransferPhase.paused.canResume)
        XCTAssertTrue(OTATransferPhase.failed.allowsStart)
    }

    func testEveryChannelOwnsItsResumeDataAndPolicy() throws {
        let channels = OTAChannel.allCases
        XCTAssertEqual(Set(channels.map { OTADownloader.resumeName(for: $0) }).count, channels.count)
        for lane in channels {
            for restricted in [false, true] {
                let id = OTADownloader.configuration(wifiOnly: restricted, channel: lane).identifier
                let data = try makeResumeData(identifier: id)
                for target in channels {
                    let verdict = OTADownloader.resumeDataCompatibility(data, wifiOnly: restricted, channel: target)
                    XCTAssertEqual(verdict, lane == target ? .compatible : .incompatibleDiscarded)
                }
                XCTAssertEqual(OTADownloader.resumeDataCompatibility(data, wifiOnly: !restricted, channel: lane),
                               .incompatibleDiscarded)
            }
        }
    }

    func testCompatibleWhenIdentifierMatches() throws {
        let data = try makeResumeData(identifier: OTADownloader.backgroundSessionIdentifier)
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(data), .compatible)
    }

    func testIncompatibleWhenIdentifierDiffers() throws {
        let data = try makeResumeData(identifier: "com.example.other.session")
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(data), .incompatibleDiscarded)
    }

    func testIncompatibleWhenKeyMissing() throws {
        let data = try makeResumeData(identifier: nil)
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(data), .incompatibleDiscarded)
    }

    func testIncompatibleWhenDataCorrupt() {
        XCTAssertEqual(
            OTADownloader.resumeDataCompatibility(Data([0x00, 0xFF, 0x10, 0x42])),
            .incompatibleDiscarded)
        XCTAssertEqual(
            OTADownloader.resumeDataCompatibility(Data()),
            .incompatibleDiscarded)
    }

    func testResumeDiscardsIncompatibleOnDiskData() async throws {
        let store = OTAStore(defaults: defaults, baseDirectory: tempDirectory)
        let resumeFile = store.downloadsDirectory.appendingPathComponent("resume.dat")
        try makeResumeData(identifier: "com.example.other.session").write(to: resumeFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: resumeFile.path))

        let downloader = OTADownloader(store: store)
        do {
            _ = try await downloader.resume()
            XCTFail("不兼容的续传数据不得被使用")
        } catch is OTAError {
            // 进程内没有整包重下地址时，丢弃后以 OTAError 结束。
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: resumeFile.path))
    }

    func testResumeThrowsWhenNoResumeData() async {
        let store = OTAStore(defaults: defaults, baseDirectory: tempDirectory)
        let downloader = OTADownloader(store: store)
        do {
            _ = try await downloader.resume()
            XCTFail("没有续传数据时必须抛错")
        } catch is OTAError {
            // 预期路径。
        } catch {
            XCTFail("应抛出 OTAError，实际为 \(error)")
        }
    }

    /// The update prompt's changelog follows the app language
    /// and only falls back when the preferred list is empty.
    func testPromptChangelogFollowsLanguage() {
        let changelog = OTAChangelog(zh: ["修复摇杆", "修复签名"], en: ["Joystick fix"])
        XCTAssertEqual(OTAUpdatePrompt.changelogLines(
            changelog, chinese: true, traditional: false),
            ["修复摇杆", "修复签名"])
        XCTAssertEqual(OTAUpdatePrompt.changelogLines(
            changelog, chinese: false, traditional: false),
            ["Joystick fix"])
        let chineseOnly = OTAChangelog(zh: ["仅中文"], en: [])
        XCTAssertEqual(OTAUpdatePrompt.changelogLines(
            chineseOnly, chinese: false, traditional: false), ["仅中文"])
        let englishOnly = OTAChangelog(zh: [], en: ["English only"])
        XCTAssertEqual(OTAUpdatePrompt.changelogLines(
            englishOnly, chinese: true, traditional: false), ["English only"])
        XCTAssertEqual(OTAUpdatePrompt.changelogLines(
            OTAChangelog(zh: [], en: []), chinese: true, traditional: false), [])
    }

    @MainActor
    func testPromptSnoozeHonorsChannelBuildAndExpiry() throws {
        let suite = "LilaShift.prompt.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiry = now.addingTimeInterval(24 * 3600)
        let key = OTAUpdatePrompt.snoozeKey(build: 99, channel: .stable)
        XCTAssertEqual(key, OTAUpdatePrompt.snoozeKey(build: 99))
        defaults.set(expiry, forKey: key)
        XCTAssertTrue(OTAUpdatePrompt.isSnoozed(build: 99, channel: .stable, defaults: defaults, now: now))
        XCTAssertFalse(OTAUpdatePrompt.isSnoozed(build: 99, channel: .beta, defaults: defaults, now: now))
        XCTAssertFalse(OTAUpdatePrompt.isSnoozed(build: 100, channel: .stable, defaults: defaults, now: now))
        XCTAssertFalse(OTAUpdatePrompt.isSnoozed(build: 99, channel: .stable, defaults: defaults, now: expiry))
    }

    func testPromptSnoozeKeyIsPerBuild() {
        XCTAssertEqual(OTAUpdatePrompt.snoozeKey(build: 57000002),
                       "LilaShift.ota.promptSnooze.57000002")
        XCTAssertNotEqual(OTAUpdatePrompt.snoozeKey(build: 57000002),
                          OTAUpdatePrompt.snoozeKey(build: 57000003))
    }
}

// MARK: - Free / Full / Aurora 包型闭环

/// 模拟清单服务器：按路径返回预置响应，记录请求路径，
/// 验证客户端按安装包型选清单文件、404 迁移回退与拦截。
final class OTAVariantMockProtocol: URLProtocol, @unchecked Sendable {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var responses: [String: (Int, Data)] = [:]
        private var paths: [String] = []

        func reset(responses: [String: (Int, Data)]) {
            lock.lock(); defer { lock.unlock() }
            self.responses = responses
            paths = []
        }

        func record(_ path: String) -> (Int, Data) {
            lock.lock(); defer { lock.unlock() }
            paths.append(path)
            return responses[path] ?? (404, Data())
        }

        var requestedPaths: [String] {
            lock.lock(); defer { lock.unlock() }
            return paths
        }
    }

    static let box = Box()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let (status, data) = Self.box.record(path)
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class OTAVariantTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!
    private let aurora = OTAConfig.releaseBundleIdentifier

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "OTAVariantTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OTAVariantTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        OTAVariantMockProtocol.box.reset(responses: [:])
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: defaultsSuiteName)
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        defaults = nil
        tempDirectory = nil
        super.tearDown()
    }

    private func makeStore() -> OTAStore {
        OTAStore(defaults: defaults, baseDirectory: tempDirectory)
    }

    private func makeManifest(variant: OTAPackageVariant?,
                              named: String,
                              version: String = "5.7.0",
                              build: Int = 57000010,
                              sequence: Int64 = 10) -> OTAReleaseManifest {
        OTAReleaseManifest(
            schemaVersion: 2, sequence: sequence, version: version,
            buildNumber: build, channel: .stable,
            releaseDate: "2026-12-17T00:00:00Z", minimumIOS: "26.0",
            minimumSupportedVersion: "5.4.0",
            downloadURL: "https://github.com/fafa888uk/LilaShift-3.0/releases/download/v\(version)/LilaShift_\(named)_\(version)_\(build)_unsigned.ipa",
            fileSize: 1024, sha256: OTASHA256.hexDigest(Data("abc".utf8)),
            signature: "", keyID: "ota-2026-01",
            changelog: OTAChangelog(zh: ["测试"], en: ["Test"]),
            rolloutPercentage: 100, revoked: false,
            resourceManifestURL: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/index.json",
            bundleIdentifier: aurora,
            variant: variant)
    }

    func testInstalledVariantFromComponentIDs() {
        XCTAssertEqual(OTAPackageVariant.installed(
            componentIDs: [aurora, aurora + ".ShareExtension",
                           aurora + ".Widgets"]), .free)
        XCTAssertEqual(OTAPackageVariant.installed(
            componentIDs: [aurora, aurora + ".ShareExtension",
                           aurora + ".Widgets",
                           aurora + ".PacketTunnel"]), .full)
        XCTAssertNil(OTAPackageVariant.installed(componentIDs: [aurora]))
        XCTAssertNil(OTAPackageVariant.installed(
            componentIDs: [aurora, aurora + ".PacketTunnel"]))
        XCTAssertNil(OTAPackageVariant.installed(
            componentIDs: [aurora, aurora + ".ShareExtension", "com.example.extra"]))
        XCTAssertNil(OTAPackageVariant.installed(componentIDs: []))
    }

    func testDetectInstalledVariantFromBundleFixture() throws {
        func fixture(appexes: [(String, String)]) throws -> URL {
            let app = tempDirectory.appendingPathComponent(
                "Fixture-\(UUID().uuidString).app", isDirectory: true)
            let plugins = app.appendingPathComponent("PlugIns", isDirectory: true)
            try FileManager.default.createDirectory(at: plugins, withIntermediateDirectories: true)
            let mainPlist = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": aurora,
                "CFBundleShortVersionString": "5.7.0",
                "CFBundleVersion": "57000010",
            ], format: .xml, options: 0)
            try mainPlist.write(to: app.appendingPathComponent("Info.plist"))
            for (name, identifier) in appexes {
                let appex = plugins.appendingPathComponent("\(name).appex", isDirectory: true)
                try FileManager.default.createDirectory(at: appex, withIntermediateDirectories: true)
                let plist = try PropertyListSerialization.data(fromPropertyList: [
                    "CFBundleIdentifier": identifier,
                ], format: .xml, options: 0)
                try plist.write(to: appex.appendingPathComponent("Info.plist"))
            }
            return app
        }
        let share = ("GestaltXShare", aurora + ".ShareExtension")
        let tunnel = ("LilaShiftPacketTunnel", aurora + ".PacketTunnel")
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(
            bundleURL: try fixture(appexes: [share])), .free)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(
            bundleURL: try fixture(appexes: [share, tunnel])), .full)
        // 改包名签名后标识全变：只看 PacketTunnel 扩展
        // 是否存在，仍须正确判定，不再暂停检查。
        let renamedShare = ("GestaltXShare", "com.xhetA.iIajgfD.ShareExtension")
        let renamedTunnel = ("LilaShiftPacketTunnel", "com.xhetA.iIajgfD.PacketTunnel")
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(
            bundleURL: try fixture(appexes: [renamedShare])), .free)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(
            bundleURL: try fixture(appexes: [renamedShare, renamedTunnel])), .full)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(
            bundleURL: try fixture(appexes: [])), .free)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(
            bundleURL: try fixture(appexes: [tunnel])), .full)
    }

    func testManifestVariantValidationAndEffectiveVariant() throws {
        try makeManifest(variant: .free, named: "Free").validate()
        try makeManifest(variant: .full, named: "Full").validate()
        // 历史 Aurora 文件名可承载显式双包字段。
        try makeManifest(variant: .free, named: "Aurora").validate()
        // 显式字段与 Free/Full 文件名矛盾一律拒绝。
        XCTAssertThrowsError(try makeManifest(variant: .free, named: "Full").validate())
        XCTAssertThrowsError(try makeManifest(variant: .full, named: "Free").validate())
        XCTAssertThrowsError(try makeManifest(variant: .aurora, named: "Free").validate())
        // 文件名版本/构建与清单不一致拒绝。
        var mismatched = makeManifest(variant: .free, named: "Free")
        mismatched.buildNumber += 1
        XCTAssertThrowsError(try mismatched.validate())
        // schema 1 不得带 variant。
        var legacySchema = makeManifest(variant: .free, named: "Free")
        legacySchema.schemaVersion = 1
        legacySchema.bundleIdentifier = nil
        XCTAssertThrowsError(try legacySchema.validate())
        // 有效包型：显式 > 文件名 > Aurora。
        XCTAssertEqual(makeManifest(variant: nil, named: "Free").effectiveVariant, .free)
        XCTAssertEqual(makeManifest(variant: nil, named: "Full").effectiveVariant, .full)
        XCTAssertEqual(makeManifest(variant: nil, named: "Aurora").effectiveVariant, .aurora)
        XCTAssertEqual(makeManifest(variant: .full, named: "Aurora").effectiveVariant, .full)
    }

    func testCanonicalDataExcludesVariantButBindsDownloadURL() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let key = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        var free = makeManifest(variant: .free, named: "Aurora")
        var full = makeManifest(variant: .full, named: "Aurora")
        XCTAssertEqual(OTAReleaseManifest.canonicalData(for: free),
                       OTAReleaseManifest.canonicalData(for: full))
        let signature = try privateKey.signature(
            for: OTAReleaseManifest.canonicalData(for: free)).base64EncodedString()
        free.signature = signature
        full.signature = signature
        // 同一份签名可被新旧客户端共同验签；篡改下载地址必失败。
        XCTAssertTrue(OTASignatureVerifier.verifyManifest(free, keys: [key]))
        XCTAssertTrue(OTASignatureVerifier.verifyManifest(full, keys: [key]))
        var tampered = free
        tampered.downloadURL = tampered.downloadURL.replacingOccurrences(
            of: "Aurora", with: "Full")
        XCTAssertFalse(OTASignatureVerifier.verifyManifest(tampered, keys: [key]))
        XCTAssertThrowsError(try tampered.validate())
    }

    func testResolvedForInstalledMatrix() {
        let free = makeManifest(variant: .free, named: "Free")
        let full = makeManifest(variant: .full, named: "Full")
        let legacy = makeManifest(variant: nil, named: "Aurora")
        XCTAssertEqual(free.resolvedForInstalled(.free)?.variant, .free)
        XCTAssertNil(free.resolvedForInstalled(.full))
        XCTAssertEqual(full.resolvedForInstalled(.full)?.variant, .full)
        XCTAssertNil(full.resolvedForInstalled(.free))
        // 旧 Aurora 只迁移到 Full，解析后绑定 Full。
        XCTAssertEqual(legacy.resolvedForInstalled(.full)?.variant, .full)
        XCTAssertNil(legacy.resolvedForInstalled(.free))
    }

    func testEvaluatorSameBuildWrongVariantIsNotUpdate() {
        let current = OTASemanticVersion("5.7.0")!
        func evaluate(_ manifest: OTAReleaseManifest,
                      installed: OTAPackageVariant) -> OTAUpdateStatus {
            OTAUpdateEvaluator.evaluate(
                currentVersion: current, currentBuild: 57000010,
                manifest: manifest, installID: "test",
                ignoredVersions: [], installedVariant: installed)
        }
        // 同构建号另一包型：拦截，绝不算更新。
        XCTAssertEqual(evaluate(makeManifest(variant: .full, named: "Full", build: 57000011),
                                installed: .free), .variantMismatch)
        XCTAssertEqual(evaluate(makeManifest(variant: .free, named: "Free", build: 57000011),
                                installed: .full), .variantMismatch)
        // 同构建号同包型：已最新；更高构建号同包型：有更新。
        XCTAssertEqual(evaluate(makeManifest(variant: .free, named: "Free"),
                                installed: .free), .upToDate)
        XCTAssertEqual(evaluate(makeManifest(variant: .free, named: "Free", build: 57000011),
                                installed: .free), .updateAvailable(forced: false))
        XCTAssertEqual(evaluate(makeManifest(variant: .full, named: "Full", build: 57000011),
                                installed: .full), .updateAvailable(forced: false))
    }

    func testChannelURLsPerVariant() {
        XCTAssertEqual(OTAConfig.channelURL(.stable, variant: .free).path,
                       "/LilaShift-3.0/ota/aurora/channels/stable-free.json")
        XCTAssertEqual(OTAConfig.channelURL(.stable, variant: .full).path,
                       "/LilaShift-3.0/ota/aurora/channels/stable-full.json")
        XCTAssertEqual(OTAConfig.channelURL(.beta, variant: .free).path,
                       "/LilaShift-3.0/ota/aurora/channels/beta-free.json")
        XCTAssertEqual(OTAConfig.channelURL(.stable, variant: .aurora),
                       OTAConfig.channelURL(.stable))
    }

    /// 模拟清单服务器：Free/Full 各取正确包，同构建号不串包。
    func testClientFetchesVariantManifestForInstalledPackage() async throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let key = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        func signed(_ manifest: OTAReleaseManifest) throws -> Data {
            var copy = manifest
            copy.signature = try privateKey.signature(
                for: OTAReleaseManifest.canonicalData(for: copy)).base64EncodedString()
            return try JSONEncoder().encode(copy)
        }
        OTAVariantMockProtocol.box.reset(responses: [
            "/LilaShift-3.0/ota/aurora/channels/stable-free.json":
                (200, try signed(makeManifest(variant: .free, named: "Free"))),
            "/LilaShift-3.0/ota/aurora/channels/stable-full.json":
                (200, try signed(makeManifest(variant: .full, named: "Full"))),
        ])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OTAVariantMockProtocol.self]
        let client = OTAClient(store: makeStore(),
                               session: URLSession(configuration: configuration),
                               keys: [key])
        let free = try await client.fetchChannelManifest(.stable, installedVariant: .free)
        XCTAssertEqual(free.effectiveVariant, .free)
        XCTAssertTrue(free.downloadURL.contains("LilaShift_Free_"))
        let full = try await client.fetchChannelManifest(.stable, installedVariant: .full)
        XCTAssertEqual(full.effectiveVariant, .full)
        XCTAssertTrue(full.downloadURL.contains("LilaShift_Full_"))
        XCTAssertEqual(free.buildNumber, full.buildNumber)
    }

    /// 包型清单未发布时回退历史 Aurora：Full 迁移成功，
    /// Free 被拦截且不把 Aurora 包当更新。
    func testClientLegacyFallbackMigratesFullAndBlocksFree() async throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let key = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        var legacy = makeManifest(variant: nil, named: "Aurora")
        legacy.signature = try privateKey.signature(
            for: OTAReleaseManifest.canonicalData(for: legacy)).base64EncodedString()
        OTAVariantMockProtocol.box.reset(responses: [
            "/LilaShift-3.0/ota/aurora/channels/stable.json":
                (200, try JSONEncoder().encode(legacy)),
        ])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OTAVariantMockProtocol.self]
        let client = OTAClient(store: makeStore(),
                               session: URLSession(configuration: configuration),
                               keys: [key])
        let migrated = try await client.fetchChannelManifest(.stable, installedVariant: .full)
        XCTAssertEqual(migrated.variant, .full)
        do {
            _ = try await client.fetchChannelManifest(.stable, installedVariant: .free)
            XCTFail("Free 不得接受历史 Aurora 单包清单")
        } catch OTAError.variantMismatch {
            // 预期拦截。
        }
        XCTAssertTrue(OTAVariantMockProtocol.box.requestedPaths.contains(
            "/LilaShift-3.0/ota/aurora/channels/stable-free.json"))
    }

    /// 包型清单里放错包型（服务器配错）直接拦截，不回退。
    func testClientBlocksWrongVariantInVariantFile() async throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let key = OTAPublicKey(
            keyID: "ota-2026-01",
            base64: privateKey.publicKey.rawRepresentation.base64EncodedString(),
            revoked: false)
        var wrong = makeManifest(variant: .full, named: "Full")
        wrong.signature = try privateKey.signature(
            for: OTAReleaseManifest.canonicalData(for: wrong)).base64EncodedString()
        OTAVariantMockProtocol.box.reset(responses: [
            "/LilaShift-3.0/ota/aurora/channels/stable-free.json":
                (200, try JSONEncoder().encode(wrong)),
        ])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OTAVariantMockProtocol.self]
        let client = OTAClient(store: makeStore(),
                               session: URLSession(configuration: configuration),
                               keys: [key])
        do {
            _ = try await client.fetchChannelManifest(.stable, installedVariant: .free)
            XCTFail("错误变体清单必须拦截")
        } catch OTAError.variantMismatch {
            // 预期拦截，且不回退历史清单掩盖配错。
        }
        XCTAssertFalse(OTAVariantMockProtocol.box.requestedPaths.contains(
            "/LilaShift-3.0/ota/aurora/channels/stable.json"))
    }

    func testHistoryIsolationSameBuildBothVariants() {
        func entry(_ variant: OTAPackageVariant?, _ named: String) -> OTAHistoryEntry {
            OTAHistoryEntry(
                version: "5.7.0", buildNumber: 57000010, channel: .stable,
                releaseDate: "2026-12-17T00:00:00Z",
                downloadURL: "https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.7.0/LilaShift_\(named)_5.7.0_57000010_unsigned.ipa",
                fileSize: 1024, sha256: OTASHA256.hexDigest(Data("abc".utf8)),
                changelog: OTAChangelog(zh: [], en: []), variant: variant)
        }
        let history = OTAReleaseHistory(schemaVersion: 1, releases: [
            entry(.free, "Free"), entry(.full, "Full"), entry(nil, "Aurora"),
        ])
        XCTAssertEqual(history.entries(for: .stable, variant: .free).map(\.effectiveVariant),
                       [.free])
        XCTAssertEqual(history.entries(for: .stable, variant: .full).map(\.effectiveVariant),
                       [.full, .aurora])
        XCTAssertEqual(Set(history.releases.map(\.id)).count, 3)
    }

    func testRevokedAppliesPerVariant() {
        func revoked(_ variant: OTAPackageVariant?) -> OTARevokedEntry {
            OTARevokedEntry(version: "5.7.0", buildNumber: 57000010,
                            reason: OTALocalizedText(zh: "撤销", en: "Revoked"),
                            revokedAt: "2026-12-17T00:00:00Z", variant: variant)
        }
        let free = makeManifest(variant: .free, named: "Free")
        let full = makeManifest(variant: .full, named: "Full")
        XCTAssertTrue(revoked(.free).applies(to: free))
        XCTAssertFalse(revoked(.free).applies(to: full))
        XCTAssertTrue(revoked(.full).applies(to: full))
        XCTAssertFalse(revoked(.full).applies(to: free))
        XCTAssertTrue(revoked(.aurora).applies(to: full))
        XCTAssertFalse(revoked(.aurora).applies(to: free))
        XCTAssertTrue(revoked(nil).applies(to: free))
        XCTAssertTrue(revoked(nil).applies(to: full))
    }

    func testSequenceStreamsIsolatedPerVariant() {
        let store = makeStore()
        XCTAssertTrue(store.recordSequence(10, for: .channelVariant(.stable, .free)))
        XCTAssertTrue(store.recordSequence(3, for: .channelVariant(.stable, .full)))
        XCTAssertFalse(store.recordSequence(9, for: .channelVariant(.stable, .free)))
        XCTAssertFalse(store.recordSequence(2, for: .channelVariant(.stable, .full)))
        // 历史 Aurora 通道序号只抬高 Full 下限，不挡 Free。
        let legacyStore = OTAStore(defaults: defaults, baseDirectory: tempDirectory)
        XCTAssertTrue(legacyStore.recordSequence(7, for: .channel(.beta)))
        XCTAssertEqual(legacyStore.highestSeenSequence(for: .channelVariant(.beta, .full)), 7)
        XCTAssertEqual(legacyStore.highestSeenSequence(for: .channelVariant(.beta, .free)), 0)
    }

    func testIgnoredBuildsIsolatedPerVariantWithMigration() {
        // 旧 v2 分通道忽略先存在。
        defaults.set(["5.7.0 (57000010)"], forKey: "ota.ignoredBuilds.v2.stable")
        let store = makeStore()
        store.packageVariant = .free
        let free = makeManifest(variant: .free, named: "Free")
        let full = makeManifest(variant: .full, named: "Full")
        // 首次读取迁移到当前包型（Free）桶。
        XCTAssertEqual(store.ignoredVersions(matching: free), ["5.7.0"])
        // 同构建号 Full 不继承 Free 的忽略。
        XCTAssertTrue(store.ignoredVersions(matching: full).isEmpty)
        store.packageVariant = .full
        XCTAssertTrue(store.ignoredBuilds.isEmpty)
        store.ignoreBuild(full)
        XCTAssertEqual(store.ignoredVersions(matching: full), ["5.7.0"])
        store.packageVariant = .free
        XCTAssertEqual(store.ignoredBuilds, ["5.7.0 (57000010)"])
        store.restoreBuild("5.7.0 (57000010)")
        XCTAssertTrue(store.ignoredVersions(matching: free).isEmpty)
        store.packageVariant = .full
        XCTAssertEqual(store.ignoredVersions(matching: full), ["5.7.0"])
    }

    func testSnoozeIsolatedPerVariant() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let freeKey = OTAUpdatePrompt.snoozeKey(build: 57000010, channel: .stable, variant: .free)
        let fullKey = OTAUpdatePrompt.snoozeKey(build: 57000010, channel: .stable, variant: .full)
        XCTAssertNotEqual(freeKey, fullKey)
        // Full 沿用历史 Aurora 键。
        XCTAssertEqual(fullKey, OTAUpdatePrompt.snoozeKey(build: 57000010, channel: .stable))
        defaults.set(now.addingTimeInterval(3600), forKey: freeKey)
        XCTAssertTrue(OTAUpdatePrompt.isSnoozed(
            build: 57000010, channel: .stable, variant: .free, defaults: defaults, now: now))
        XCTAssertFalse(OTAUpdatePrompt.isSnoozed(
            build: 57000010, channel: .stable, variant: .full, defaults: defaults, now: now))
    }

    func testDownloaderLanesIsolatedPerVariant() throws {
        XCTAssertEqual(OTADownloader.sessionID(channel: .stable, wifiOnly: false, variant: .full),
                       OTADownloader.backgroundSessionIdentifier)
        XCTAssertNotEqual(OTADownloader.sessionID(channel: .stable, wifiOnly: false, variant: .free),
                          OTADownloader.backgroundSessionIdentifier)
        XCTAssertEqual(OTADownloader.resumeName(for: .stable, variant: .full), "resume.dat")
        XCTAssertEqual(OTADownloader.resumeName(for: .stable, variant: .free), "resume-free.dat")
        XCTAssertEqual(OTADownloader.resumeName(for: .beta, variant: .free), "resume-beta-free.dat")
        let freeData = try PropertyListSerialization.data(fromPropertyList: [
            OTADownloader.resumeInfoBackgroundIdentifierKey:
                OTADownloader.sessionID(channel: .stable, wifiOnly: false, variant: .free),
        ], format: .binary, options: 0)
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(
            freeData, wifiOnly: false, channel: .stable, variant: .free), .compatible)
        XCTAssertEqual(OTADownloader.resumeDataCompatibility(
            freeData, wifiOnly: false, channel: .stable, variant: .full),
            .incompatibleDiscarded)
    }

    /// 包内组件最终确认：清单与真实形态不符一律拦截。
    func testValidatePackageBlocksWrongVariantBytes() throws {
        func package(appexes: [String]) throws -> URL {
            let url = tempDirectory.appendingPathComponent("fixture-\(UUID().uuidString).ipa")
            let archive = try Archive(url: url, accessMode: .create)
            let mainPlist = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": aurora,
                "CFBundleShortVersionString": "5.7.0",
                "CFBundleVersion": "57000010",
            ], format: .binary, options: 0)
            try archive.addEntry(with: "Payload/Aurora.app/Info.plist", type: .file,
                                 uncompressedSize: Int64(mainPlist.count)) { position, size in
                mainPlist.subdata(in: Int(position)..<(Int(position) + size))
            }
            for identifier in appexes {
                let plist = try PropertyListSerialization.data(fromPropertyList: [
                    "CFBundleIdentifier": identifier,
                ], format: .binary, options: 0)
                let name = identifier.split(separator: ".").last.map(String.init) ?? "Appex"
                try archive.addEntry(
                    with: "Payload/Aurora.app/PlugIns/\(name).appex/Info.plist",
                    type: .file, uncompressedSize: Int64(plist.count)) { position, size in
                    plist.subdata(in: Int(position)..<(Int(position) + size))
                }
            }
            return url
        }
        func manifest(_ variant: OTAPackageVariant?, _ named: String,
                      for url: URL) throws -> OTAReleaseManifest {
            var manifest = makeManifest(variant: variant, named: named)
            manifest.bundleIdentifier = aurora
            let bytes = try Data(contentsOf: url)
            manifest.fileSize = Int64(bytes.count)
            manifest.sha256 = OTASHA256.hexDigest(bytes)
            return manifest
        }
        let share = aurora + ".ShareExtension"
        let widgets = aurora + ".Widgets"
        let tunnel = aurora + ".PacketTunnel"
        let freePackage = try package(appexes: [share, widgets])
        let fullPackage = try package(appexes: [share, widgets, tunnel])
        try OTADownloader.validatePackage(
            freePackage, against: try manifest(.free, "Free", for: freePackage))
        try OTADownloader.validatePackage(
            fullPackage, against: try manifest(.full, "Full", for: fullPackage))
        // 历史 Aurora 清单只接受 Full 形态。
        try OTADownloader.validatePackage(
            fullPackage, against: try manifest(nil, "Aurora", for: fullPackage))
        XCTAssertThrowsError(try OTADownloader.validatePackage(
            freePackage, against: try manifest(.full, "Full", for: freePackage)))
        XCTAssertThrowsError(try OTADownloader.validatePackage(
            fullPackage, against: try manifest(.free, "Free", for: fullPackage)))
        XCTAssertThrowsError(try OTADownloader.validatePackage(
            freePackage, against: try manifest(nil, "Aurora", for: freePackage)))
    }

    /// 旧形态包（无小组件扩展）在下载器验包层先被拦下：
    /// 真实流程里用户撞上的就是这一层，拒绝照旧失败
    /// 关闭，但原因须指路官网直装，不得误报与清单不
    /// 一致；非旧形态的未知组合维持原原因。
    func testValidatePackageBlocksLegacyShapesWithWebsiteGuidance() throws {
        func package(appexes: [String]) throws -> URL {
            let url = tempDirectory.appendingPathComponent("fixture-\(UUID().uuidString).ipa")
            let archive = try Archive(url: url, accessMode: .create)
            let mainPlist = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": aurora,
                "CFBundleShortVersionString": "5.7.0",
                "CFBundleVersion": "57000010",
            ], format: .binary, options: 0)
            try archive.addEntry(with: "Payload/Aurora.app/Info.plist", type: .file,
                                 uncompressedSize: Int64(mainPlist.count)) { position, size in
                mainPlist.subdata(in: Int(position)..<(Int(position) + size))
            }
            for identifier in appexes {
                let plist = try PropertyListSerialization.data(fromPropertyList: [
                    "CFBundleIdentifier": identifier,
                ], format: .binary, options: 0)
                let name = identifier.split(separator: ".").last.map(String.init) ?? "Appex"
                try archive.addEntry(
                    with: "Payload/Aurora.app/PlugIns/\(name).appex/Info.plist",
                    type: .file, uncompressedSize: Int64(plist.count)) { position, size in
                    plist.subdata(in: Int(position)..<(Int(position) + size))
                }
            }
            return url
        }
        func manifest(_ variant: OTAPackageVariant?, _ named: String,
                      for url: URL) throws -> OTAReleaseManifest {
            var manifest = makeManifest(variant: variant, named: named)
            manifest.bundleIdentifier = aurora
            let bytes = try Data(contentsOf: url)
            manifest.fileSize = Int64(bytes.count)
            manifest.sha256 = OTASHA256.hexDigest(bytes)
            return manifest
        }
        func variantMismatchReason(_ url: URL,
                                   _ manifest: OTAReleaseManifest) throws -> String {
            var thrown: Error?
            do {
                try OTADownloader.validatePackage(url, against: manifest)
            } catch {
                thrown = error
            }
            guard let thrown, let otaError = thrown as? OTAError,
                  case .variantMismatch(let reason) = otaError else {
                XCTFail("必须被 variantMismatch 拒绝，实际为 \(String(describing: thrown))")
                return ""
            }
            return reason
        }
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey) }
        let share = aurora + ".ShareExtension"
        let tunnel = aurora + ".PacketTunnel"
        // 旧形态 Free（主＋分享）与旧形态 Full（主＋分享
        // ＋隧道）：清单与包本身对得上，仍被拦，但原因
        // 指路官网直装。
        let legacyFree = try package(appexes: [share])
        let legacyFreeReason = try variantMismatchReason(
            legacyFree, try manifest(.free, "Free", for: legacyFree))
        XCTAssertTrue(legacyFreeReason.contains("官网直装"),
                      "旧形态 Free 拒绝原因须指路官网直装，实际为：\(legacyFreeReason)")
        let legacyFull = try package(appexes: [share, tunnel])
        let legacyFullReason = try variantMismatchReason(
            legacyFull, try manifest(.full, "Full", for: legacyFull))
        XCTAssertTrue(legacyFullReason.contains("官网直装"),
                      "旧形态 Full 拒绝原因须指路官网直装，实际为：\(legacyFullReason)")
        // 非旧形态的未知组合（只有隧道、无分享）维持原
        // 原因，不带官网直装指路。
        let unknown = try package(appexes: [tunnel])
        let unknownReason = try variantMismatchReason(
            unknown, try manifest(.full, "Full", for: unknown))
        XCTAssertTrue(unknownReason.contains("与更新清单不一致"),
                      "未知组合须维持原原因，实际为：\(unknownReason)")
        XCTAssertFalse(unknownReason.contains("官网直装"))
    }
}

private actor LiveFixtureServer: LiveFetching {
    private var files: [String: Data] = [:]
    func offer(_ path: String, _ data: Data?) { files[path] = data }
    func get(_ url: URL, limit: Int, cached: LiveTransport.Response?, wifiOnly: Bool,
             progress: nonisolated(nonsending) @Sendable (Int) async -> Void) async throws -> LiveTransport.Response {
        guard let bytes = files[url.lastPathComponent] else { throw LiveFailure.transport }
        guard bytes.count <= limit else { throw LiveFailure.invalid }
        await progress(bytes.count)
        return LiveTransport.Response(data: bytes, etag: nil)
    }
}

final class LiveRepositoryTests: XCTestCase {
    private let target = LiveTarget(channel: .beta, version: .init(major: 6, minor: 2, patch: 0),
        system: .init(major: 26, minor: 1, patch: 0), device: "phone", variant: "full",
        installID: "test-install", wifiOnly: true)
    private let signingKey = Curve25519.Signing.PrivateKey()

    private func release(_ sequence: Int, _ data: Data, action: LiveManifest.Action = .publish) throws -> Data {
        let manifest = LiveManifest(schema: 1, sequence: sequence, bytes: data.count, rollout: 100,
            product: "LilaShift.live", keyID: OTAConfig.currentKeyID, sha256: OTASHA256.hexDigest(data),
            notes: "Test", publishedAt: "2026-12-28T00:00:00Z", channel: .beta, action: action,
            minApp: "6.2.0", maxApp: "6.2.10", minOS: "26.0.0", maxOS: "27.4.0",
            device: .phone, variant: .full)
        let bytes = try JSONEncoder().encode(manifest)
        let signature = try signingKey.signature(for: bytes)
        return try JSONEncoder().encode(LiveEnvelope(manifest: bytes, signature: signature.base64EncodedString()))
    }

    func testStrictSchemaAndPaths() {
        for body in [
            #"{"schema":1,"ui":{"route":".."},"copy":[],"items":[]}"#,
            #"{"schema":1,"ui":{"spacing":55},"copy":[],"items":[]}"#,
            #"{"schema":1,"ui":{},"copy":[],"items":[{"id":"../x","title":"x","detail":"x","kind":"dns"}]}"#,
            #"{"schema":1,"ui":{},"copy":[],"items":[],"command":"x"}"#
        ] {
            XCTAssertThrowsError(try LiveDocument.checked(Data(body.utf8)))
        }
    }

    func testInterruptionReplayOfflineCorruptionAndRecovery() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = LiveFixtureServer()
        let publicKey = OTAPublicKey(keyID: OTAConfig.currentKeyID,
            base64: signingKey.publicKey.rawRepresentation.base64EncodedString(), revoked: false)
        let engine = LiveRepository(root: folder, keys: [publicKey], transport: server)
        func run(_ op: LiveRepository.Operation) async throws -> LiveSnapshot {
            try await engine.run(op, target: target, revoked: []) { _,_ in }
        }
        let a = Data(#"{"schema":1,"ui":{"radius":24},"copy":[],"items":[]}"#.utf8)
        let b = Data(#"{"schema":1,"ui":{"radius":28},"copy":[],"items":[]}"#.utf8)
        let initial = try release(7, a)
        let keyA = OTASHA256.hexDigest(a)+".json", keyB = OTASHA256.hexDigest(b)+".json"
        await server.offer("beta.json", initial)
        await server.offer(keyA, a)
        var result = try await run(.check)
        XCTAssertTrue(result.staged)
        XCTAssertNil(result.active)
        result = try await run(.apply)
        XCTAssertEqual(result.document?.ui.radius, 24)
        await server.offer("beta.json", try release(8, b))
        await server.offer(keyB, Data(b.dropLast()))
        do { _ = try await run(.check); XCTFail("Truncated payload accepted") } catch {}
        await server.offer("beta.json", nil)
        do { _ = try await run(.check); XCTFail("Offline fetch succeeded") } catch {}
        result = try await run(.load)
        XCTAssertEqual(result.active?.sequence, 7)
        await server.offer("beta.json", initial)
        do { _ = try await run(.check); XCTFail("Replay accepted") } catch LiveFailure.stale {}
        await server.offer("beta.json", try release(9, b))
        await server.offer(keyB, b)
        _ = try await run(.check)
        result = try await run(.apply)
        XCTAssertEqual(result.active?.sequence, 9)
        try Data("bad".utf8).write(to: folder.appending(path: "beta/"+keyB), options: .atomic)
        result = try await run(.load)
        XCTAssertEqual(result.active?.sequence, 7)
        XCTAssertEqual(result.latest?.sequence, 9)
        result = try await run(.reset)
        XCTAssertNil(result.active)
        // Reset discards instead of consuming: the same head
        // sequence (9) stages and applies again instead of
        // staying blacklisted until the next sequence.
        result = try await run(.check)
        XCTAssertTrue(result.staged)
        result = try await run(.apply)
        XCTAssertEqual(result.active?.sequence, 9)
        await server.offer("beta.json", try release(10, a, action: .rollback))
        _ = try await run(.check)
        result = try await run(.apply)
        XCTAssertEqual(result.active?.sequence, 10)
    }

    func testRollbackReleasesNewerSequenceForRestaging() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = LiveFixtureServer()
        let publicKey = OTAPublicKey(keyID: OTAConfig.currentKeyID,
            base64: signingKey.publicKey.rawRepresentation.base64EncodedString(), revoked: false)
        let engine = LiveRepository(root: folder, keys: [publicKey], transport: server)
        func run(_ op: LiveRepository.Operation) async throws -> LiveSnapshot {
            try await engine.run(op, target: target, revoked: []) { _,_ in }
        }
        let a = Data(#"{"schema":1,"ui":{"radius":24},"copy":[],"items":[]}"#.utf8)
        let b = Data(#"{"schema":1,"ui":{"radius":28},"copy":[],"items":[]}"#.utf8)
        await server.offer("beta.json", try release(7, a))
        await server.offer(OTASHA256.hexDigest(a)+".json", a)
        _ = try await run(.check)
        var result = try await run(.apply)
        XCTAssertEqual(result.active?.sequence, 7)
        await server.offer("beta.json", try release(9, b))
        await server.offer(OTASHA256.hexDigest(b)+".json", b)
        _ = try await run(.check)
        result = try await run(.apply)
        XCTAssertEqual(result.active?.sequence, 9)
        result = try await run(.rollback)
        XCTAssertEqual(result.active?.sequence, 7)
        // The rolled-back-from sequence is released, not
        // consumed: the still-current head (9) stages again.
        result = try await run(.check)
        XCTAssertTrue(result.staged)
        result = try await run(.apply)
        XCTAssertEqual(result.active?.sequence, 9)
    }

    func testCorruptJournalSelfHeals() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = LiveFixtureServer()
        let publicKey = OTAPublicKey(keyID: OTAConfig.currentKeyID,
            base64: signingKey.publicKey.rawRepresentation.base64EncodedString(), revoked: false)
        let engine = LiveRepository(root: folder, keys: [publicKey], transport: server)
        let dir = folder.appending(path: "beta")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not a journal".utf8).write(to: dir.appending(path: "journal.json"))
        // Load used to die on the corrupt journal; it now
        // quarantines the file, reports the recovery and
        // falls back to built-in resources.
        let healed = try await engine.run(.load, target: target, revoked: []) { _,_ in }
        XCTAssertTrue(healed.recoveredFromCorruption)
        XCTAssertNil(healed.active)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dir.appending(path: "journal-corrupt.json").path))
        // Reset also survives a corrupt journal.
        try Data("still not a journal".utf8).write(to: dir.appending(path: "journal.json"))
        let reset = try await engine.run(.reset, target: target, revoked: []) { _,_ in }
        XCTAssertTrue(reset.recoveredFromCorruption)
        // And the channel keeps working afterwards.
        let a = Data(#"{"schema":1,"ui":{"radius":24},"copy":[],"items":[]}"#.utf8)
        await server.offer("beta.json", try release(7, a))
        await server.offer(OTASHA256.hexDigest(a)+".json", a)
        let checked = try await engine.run(.check, target: target, revoked: []) { _,_ in }
        XCTAssertTrue(checked.staged)
        XCTAssertFalse(checked.recoveredFromCorruption)
    }

    func testUnverifiableStoredHeadSelfHeals() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = LiveFixtureServer()
        let publicKey = OTAPublicKey(keyID: OTAConfig.currentKeyID,
            base64: signingKey.publicKey.rawRepresentation.base64EncodedString(), revoked: false)
        let engine = LiveRepository(root: folder, keys: [publicKey], transport: server)
        // A stored head signed by a foreign key: verification
        // used to throw before the reset branch, permanently
        // killing Live. It is now dropped and reported.
        let a = Data(#"{"schema":1,"ui":{"radius":24},"copy":[],"items":[]}"#.utf8)
        let manifest = LiveManifest(schema: 1, sequence: 7, bytes: a.count, rollout: 100,
            product: "LilaShift.live", keyID: OTAConfig.currentKeyID, sha256: OTASHA256.hexDigest(a),
            notes: "Test", publishedAt: "2026-12-28T00:00:00Z", channel: .beta, action: .publish,
            minApp: "6.2.0", maxApp: "6.2.10", minOS: "26.0.0", maxOS: "27.4.0",
            device: .phone, variant: .full)
        let manifestBytes = try JSONEncoder().encode(manifest)
        let foreign = Curve25519.Signing.PrivateKey()
        let badHead = LiveEnvelope(manifest: manifestBytes,
            signature: try foreign.signature(for: manifestBytes).base64EncodedString())
        var journal = LiveJournal()
        journal.head = badHead
        let dir = folder.appending(path: "beta")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(journal).write(to: dir.appending(path: "journal.json"))
        let healed = try await engine.run(.load, target: target, revoked: []) { _,_ in }
        XCTAssertTrue(healed.recoveredFromCorruption)
        XCTAssertNil(healed.latest)
        XCTAssertNil(healed.active)
        // A fresh signed head is accepted afterwards.
        await server.offer("beta.json", try release(7, a))
        await server.offer(OTASHA256.hexDigest(a)+".json", a)
        let checked = try await engine.run(.check, target: target, revoked: []) { _,_ in }
        XCTAssertTrue(checked.staged)
    }
}


// MARK: - 传输检查点：落盘往返与跨进程恢复

final class OTATransferCheckpointTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "OTATransferCheckpointTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OTATransferCheckpointTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: defaultsSuiteName)
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        defaults = nil
        tempDirectory = nil
        super.tearDown()
    }

    private func makeStore() -> OTAStore {
        OTAStore(defaults: defaults, baseDirectory: tempDirectory)
    }

    private func makeManifest() -> OTAReleaseManifest {
        OTAReleaseManifest(
            schemaVersion: 1, sequence: 1, version: "5.3.0", buildNumber: 53000001,
            channel: .stable, releaseDate: "2026-12-02T00:00:00Z",
            minimumIOS: "26.0", minimumSupportedVersion: "5.1.2",
            downloadURL: "https://github.com/fafa888uk/LilaShift-3.0/releases/tag/v5.3.0",
            fileSize: 1024,
            sha256: OTASHA256.hexDigest(Data("abc".utf8)),
            signature: "", keyID: "ota-2026-01",
            changelog: OTAChangelog(zh: ["测试更新"], en: ["Test update"]),
            rolloutPercentage: 100, revoked: false,
            resourceManifestURL: "https://fafa888uk.github.io/LilaShift-3.0/ota/resources/index.json")
    }

    private func makeCheckpoint(phase: String, filePath: String? = nil,
                                paused: Bool = false) -> OTATransferCheckpoint {
        // savedAt 用整秒固定值：JSON 往返不丢精度，相等断言才稳。
        OTATransferCheckpoint(channel: .stable, variant: .aurora,
                              manifest: makeManifest(), phase: phase,
                              filePath: filePath, paused: paused,
                              savedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    @MainActor
    private func makeCenter(store: OTAStore) -> OTAUpdateCenter {
        OTAUpdateCenter(store: store, installedVariantProvider: { .aurora })
    }

    // 检查点存取往返：写入后跨实例读回逐字段一致，
    // 通道+包型分桶互不串扰，清除只清目标桶。
    func testTransferCheckpointStoreRoundTripAndIsolation() {
        let store = makeStore()
        let checkpoint = makeCheckpoint(phase: "paused", paused: true)
        store.saveTransferCheckpoint(checkpoint)
        XCTAssertEqual(makeStore().transferCheckpoint(channel: .stable, variant: .aurora), checkpoint)
        XCTAssertNil(store.transferCheckpoint(channel: .beta, variant: .aurora))
        XCTAssertNil(store.transferCheckpoint(channel: .stable, variant: .free))

        var other = checkpoint
        other.channel = .beta
        store.saveTransferCheckpoint(other)
        store.clearTransferCheckpoint(channel: .stable, variant: .aurora)
        XCTAssertNil(store.transferCheckpoint(channel: .stable, variant: .aurora))
        XCTAssertEqual(store.transferCheckpoint(channel: .beta, variant: .aurora), other)

        store.clearTransferCheckpoints(channel: .beta)
        XCTAssertNil(store.transferCheckpoint(channel: .beta, variant: .aurora))
    }

    // 阶段名映射往返：每个阶段存得进、读得回，坏名称拒绝。
    func testTransferPhasePersistedNameRoundTrip() {
        let phases: [OTATransferPhase] = [.idle, .checkingNetwork, .waitingForWiFi,
                                          .downloading, .pausing, .paused, .verifying,
                                          .completed, .failed, .cancelled, .interrupted,
                                          .reconnecting]
        for phase in phases {
            XCTAssertEqual(OTATransferPhase(persistedName: phase.persistedName), phase)
        }
        XCTAssertNil(OTATransferPhase(persistedName: "bogus"))
    }

    // 已完成检查点：文件还在才恢复为已完成且文件地址对得上。
    @MainActor
    func testRestoreCompletedCheckpointWhenFileExists() throws {
        let store = makeStore()
        let file = tempDirectory.appendingPathComponent("done.ipa")
        try Data("package".utf8).write(to: file)
        store.saveTransferCheckpoint(makeCheckpoint(phase: "completed", filePath: file.path))
        let center = makeCenter(store: store)
        XCTAssertEqual(center.transferPhase, .completed)
        XCTAssertEqual(center.downloadedFileURL, file)
    }

    // 已完成检查点：文件已被清掉时不复活，记录一并清除。
    @MainActor
    func testRestoreCompletedCheckpointDiscardsMissingFile() {
        let store = makeStore()
        let missing = tempDirectory.appendingPathComponent("gone.ipa")
        store.saveTransferCheckpoint(makeCheckpoint(phase: "completed", filePath: missing.path))
        let center = makeCenter(store: store)
        XCTAssertEqual(center.transferPhase, .idle)
        XCTAssertNil(center.downloadedFileURL)
        XCTAssertNil(store.transferCheckpoint(channel: .stable, variant: .aurora))
    }

    // 传输中途的活动态：进程被打断后一律落为可继续的中断态。
    @MainActor
    func testRestoreInFlightCheckpointBecomesInterrupted() {
        for phase in ["downloading", "checkingNetwork", "reconnecting", "pausing", "verifying"] {
            let store = makeStore()
            store.saveTransferCheckpoint(makeCheckpoint(phase: phase))
            let center = makeCenter(store: store)
            XCTAssertEqual(center.transferPhase, .interrupted, "phase \(phase)")
            XCTAssertTrue(center.transferPhase.canResume)
        }
    }

    // 暂停态原样恢复，继续按钮的语义（canResume）不丢。
    @MainActor
    func testRestorePausedCheckpointKeepsResumablePhase() {
        let store = makeStore()
        store.saveTransferCheckpoint(makeCheckpoint(phase: "paused", paused: true))
        let center = makeCenter(store: store)
        XCTAssertEqual(center.transferPhase, .paused)
        XCTAssertTrue(center.transferPhase.canResume)
    }

    // 终态不跨进程复活：failed / cancelled 恢复时被丢弃并清记录。
    @MainActor
    func testRestoreTerminalCheckpointsAreDiscarded() {
        for phase in ["failed", "cancelled", "idle"] {
            let store = makeStore()
            store.saveTransferCheckpoint(makeCheckpoint(phase: phase))
            let center = makeCenter(store: store)
            XCTAssertEqual(center.transferPhase, .idle, "phase \(phase)")
            XCTAssertNil(center.downloadedFileURL)
            XCTAssertNil(store.transferCheckpoint(channel: .stable, variant: .aurora),
                         "phase \(phase) 的记录必须被清除")
        }
    }

    // 被撤销的清单不恢复：记录清除，状态回空白。
    @MainActor
    func testRestoreRevokedManifestCheckpointIsDiscarded() {
        let store = makeStore()
        var checkpoint = makeCheckpoint(phase: "paused", paused: true)
        checkpoint.manifest.revoked = true
        store.saveTransferCheckpoint(checkpoint)
        let center = makeCenter(store: store)
        XCTAssertEqual(center.transferPhase, .idle)
        XCTAssertNil(store.transferCheckpoint(channel: .stable, variant: .aurora))
    }

    /// 可切换的包型来源：先可识别（让 init 恢复检查点），
    /// 检查时改为不可识别，驱动 performCheck 的失败分支。
    private final class VariantSwitch {
        var value: OTAPackageVariant?
        init(_ value: OTAPackageVariant?) { self.value = value }
    }

    // O1：检查失败（包型不可识别）不得清掉已恢复的已完成
    // 传输——阶段、文件与落盘检查点都保留，只记错误。
    @MainActor
    func testFailedCheckKeepsRestoredCompletedTransfer() async throws {
        let store = makeStore()
        let file = tempDirectory.appendingPathComponent("done.ipa")
        try Data("package".utf8).write(to: file)
        store.saveTransferCheckpoint(makeCheckpoint(phase: "completed", filePath: file.path))
        let variant = VariantSwitch(.aurora)
        let center = OTAUpdateCenter(store: store,
                                     installedVariantProvider: { variant.value })
        XCTAssertEqual(center.transferPhase, .completed)
        XCTAssertEqual(center.downloadedFileURL, file)

        variant.value = nil
        await center.checkForUpdates(force: true)

        XCTAssertEqual(center.transferPhase, .completed)
        XCTAssertEqual(center.downloadedFileURL, file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNotNil(center.lastError)
        XCTAssertNotNil(store.transferCheckpoint(channel: .stable, variant: .aurora))
    }

    // O1：检查失败同样不得清掉已恢复的暂停态——继续入口
    // 与落盘检查点保留，等下一次检查成功再对齐清单。
    @MainActor
    func testFailedCheckKeepsRestoredPausedTransfer() async {
        let store = makeStore()
        store.saveTransferCheckpoint(makeCheckpoint(phase: "paused", paused: true))
        let variant = VariantSwitch(.aurora)
        let center = OTAUpdateCenter(store: store,
                                     installedVariantProvider: { variant.value })
        XCTAssertEqual(center.transferPhase, .paused)

        variant.value = nil
        await center.checkForUpdates(force: true)

        XCTAssertEqual(center.transferPhase, .paused)
        XCTAssertTrue(center.transferPhase.canResume)
        XCTAssertNotNil(center.lastError)
        XCTAssertNotNil(store.transferCheckpoint(channel: .stable, variant: .aurora))
    }
}

// MARK: - 包型识别失败关闭（O2）

/// detectInstalledVariant 的目录语义：PlugIns 目录本身读
/// 不到时返回 nil（包型无从判定，检查失败关闭），只有目录
/// 可读且确无隧道扩展时才判 Free。
final class OTAInstalledVariantDetectionTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OTAInstalledVariantDetectionTests-\(UUID().uuidString)",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        tempDirectory = nil
        super.tearDown()
    }

    private func makeBundle() throws -> URL {
        let bundle = tempDirectory.appendingPathComponent("Fixture.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        return bundle
    }

    // PlugIns 目录不存在：读不到 ≠ 没有扩展，必须返回 nil。
    func testMissingPluginsDirectoryReturnsNil() throws {
        let bundle = try makeBundle()
        XCTAssertNil(OTAUpdateCenter.detectInstalledVariant(bundleURL: bundle))
    }

    // PlugIns 是普通文件而非目录：同样读不到，返回 nil。
    func testPluginsPathBlockedByFileReturnsNil() throws {
        let bundle = try makeBundle()
        try Data("not a directory".utf8).write(
            to: bundle.appendingPathComponent("PlugIns"))
        XCTAssertNil(OTAUpdateCenter.detectInstalledVariant(bundleURL: bundle))
    }

    // PlugIns 可读且为空：确无隧道扩展，判 Free。
    func testReadableEmptyPluginsReturnsFree() throws {
        let bundle = try makeBundle()
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("PlugIns", isDirectory: true),
            withIntermediateDirectories: true)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(bundleURL: bundle), .free)
    }

    // PlugIns 可读、只有非隧道扩展：判 Free。
    func testReadablePluginsWithoutTunnelReturnsFree() throws {
        let bundle = try makeBundle()
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("PlugIns/SomeShare.appex", isDirectory: true),
            withIntermediateDirectories: true)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(bundleURL: bundle), .free)
    }

    // PlugIns 里有隧道扩展（按可执行名兜底识别）：判 Full。
    func testReadablePluginsWithTunnelReturnsFull() throws {
        let bundle = try makeBundle()
        try FileManager.default.createDirectory(
            at: bundle.appendingPathComponent("PlugIns/LilaShiftPacketTunnel.appex",
                                               isDirectory: true),
            withIntermediateDirectories: true)
        XCTAssertEqual(OTAUpdateCenter.detectInstalledVariant(bundleURL: bundle), .full)
    }
}

// MARK: - OTA → 签名中心验签移交凭据（窄例外）

/// 凭据注册表语义、R2/R3 条款判定、包型组件集判定，
/// 以及 worker 守卫在无凭据/凭据不符/包型不符/无材料
/// 四种情形下的拒绝行为。夹具 IPA 按 DVTPort 检查器
/// 认的极小 Mach-O 形态在内存构造，不依赖真实包。
final class OTAUpdateHandoffTests: XCTestCase {
    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!
    private var tempDirectory: URL!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "OTAUpdateHandoffTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OTAUpdateHandoffTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults?.removePersistentDomain(forName: defaultsSuiteName)
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
        defaults = nil
        tempDirectory = nil
        super.tearDown()
    }

    private func digest(_ text: String) -> String {
        OTASHA256.hexDigest(Data(text.utf8))
    }

    // MARK: 夹具

    /// 构造自家包 IPA：主程序 Info.plist（aurora 标识）＋
    /// 极小 Mach-O（cryptid 0）＋分享扩展与小组件扩展
    /// （现行 Free/Full 两形态都必含，口径同 SigningPolicy
    /// 与 OTAPackageVariant.installed）＋按 full 决定是否
    /// 带隧道扩展的 appex。widgets 传 false 时不放小组件
    /// 扩展，得到旧形态夹具（主＋分享，或主＋分享＋隧道），
    /// 供交接旧形态用例使用。每个 appex 与真实包一样带
    /// CFBundleExecutable 与同名可执行文件：导入管线的
    /// SigningArchive.verifyExecutables 对每个 bundle 的
    /// Info.plist 都要求具名可执行文件且能解析为未加密
    /// Mach-O，缺了会在解压阶段先以 invalidArchive 被拒，
    /// 根本到不了自家包守卫（此前夹具正因此全灭）。
    private func makeSelfIPA(full: Bool, widgets: Bool = true) throws -> URL {
        let main = OTAConfig.releaseBundleIdentifier
        var machO = Data()
        func appendLE(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { machO.append(contentsOf: $0) }
        }
        appendLE(0xfeed_facf)
        appendLE(0x0100_000c)
        appendLE(0)
        appendLE(2)
        appendLE(1)
        appendLE(24)
        appendLE(0)
        appendLE(0)
        appendLE(0x2c)
        appendLE(24)
        appendLE(0)
        appendLE(16)
        appendLE(0)
        appendLE(0)

        func plist(_ info: [String: Any]) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        }
        var entries: [(String, Data)] = [
            ("Payload/Aurora.app/Info.plist", try plist([
                "CFBundleIdentifier": main,
                "CFBundleExecutable": "Aurora",
                "CFBundleShortVersionString": "6.2.2",
                "CFBundleVersion": "60000036",
            ])),
            ("Payload/Aurora.app/Aurora", machO),
            ("Payload/Aurora.app/PlugIns/GestaltXShare.appex/Info.plist", try plist([
                "CFBundleIdentifier": main + ".ShareExtension",
                "CFBundleExecutable": "GestaltXShare",
            ])),
            ("Payload/Aurora.app/PlugIns/GestaltXShare.appex/GestaltXShare", machO),
        ]
        if widgets {
            entries.append(("Payload/Aurora.app/PlugIns/LilaShiftWidgets.appex/Info.plist",
                            try plist(["CFBundleIdentifier": main + ".Widgets",
                                       "CFBundleExecutable": "LilaShiftWidgets"])))
            entries.append(("Payload/Aurora.app/PlugIns/LilaShiftWidgets.appex/LilaShiftWidgets",
                            machO))
        }
        if full {
            entries.append(("Payload/Aurora.app/PlugIns/LilaShiftPacketTunnel.appex/Info.plist",
                            try plist(["CFBundleIdentifier": main + ".PacketTunnel",
                                       "CFBundleExecutable": "LilaShiftPacketTunnel"])))
            entries.append(("Payload/Aurora.app/PlugIns/LilaShiftPacketTunnel.appex/LilaShiftPacketTunnel",
                            machO))
        }
        let url = tempDirectory.appendingPathComponent("self-\(UUID().uuidString).ipa")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    // MARK: 注册表

    func testHandoffCredentialConsumeAcceptsMatchingPackage() {
        let registry = OTAUpdateHandoffRegistry()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let credential = registry.issue(sha256: digest("pkg"), sequence: 31,
                                        variant: .full, now: now)
        XCTAssertEqual(credential.sha256, digest("pkg"))
        XCTAssertEqual(credential.sequence, 31)
        XCTAssertEqual(credential.variant, .full)
        XCTAssertNil(registry.consume(credential, fileSHA256: digest("pkg"),
                                      now: now.addingTimeInterval(60)))
    }

    func testHandoffCredentialRejectsWrongPackageWithoutBurning() {
        let registry = OTAUpdateHandoffRegistry()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let credential = registry.issue(sha256: digest("pkg"), sequence: 31,
                                        variant: .full, now: now)
        XCTAssertEqual(registry.consume(credential, fileSHA256: digest("other"), now: now),
                       .packageMismatch)
        // 对不上只是拒绝，不消费：拿对的包来仍可放行。
        XCTAssertNil(registry.consume(credential, fileSHA256: digest("pkg"), now: now))
    }

    func testHandoffCredentialRejectsSecondUse() {
        let registry = OTAUpdateHandoffRegistry()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let credential = registry.issue(sha256: digest("pkg"), sequence: 31,
                                        variant: .full, now: now)
        XCTAssertNil(registry.consume(credential, fileSHA256: digest("pkg"), now: now))
        XCTAssertEqual(registry.consume(credential, fileSHA256: digest("pkg"), now: now),
                       .alreadyUsed)
    }

    func testHandoffCredentialRejectsExpired() {
        let registry = OTAUpdateHandoffRegistry()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let credential = registry.issue(sha256: digest("pkg"), sequence: 31,
                                        variant: .full, now: now)
        XCTAssertEqual(registry.consume(
            credential, fileSHA256: digest("pkg"),
            now: now.addingTimeInterval(OTAUpdateHandoffRegistry.validityInterval + 1)),
            .expired)
    }

    func testHandoffCredentialRejectsUnknownAndTampered() {
        let registry = OTAUpdateHandoffRegistry()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let forged = OTAUpdateHandoffCredential(
            sha256: digest("pkg"), sequence: 31, variant: .full,
            expiresAt: now.addingTimeInterval(300))
        XCTAssertEqual(registry.consume(forged, fileSHA256: digest("pkg"), now: now),
                       .unknown)
        let issued = registry.issue(sha256: digest("pkg"), sequence: 31,
                                    variant: .full, now: now)
        let tampered = OTAUpdateHandoffCredential(
            token: issued.token, sha256: issued.sha256, sequence: issued.sequence + 1,
            variant: issued.variant, expiresAt: issued.expiresAt)
        XCTAssertEqual(registry.consume(tampered, fileSHA256: digest("pkg"), now: now),
                       .packageMismatch)
    }

    // MARK: R2/R3 条款判定

    private func profileTerms(identifier: String, team: String,
                              expiration: Date, cert: Bool = true) -> OTAHandoffProfileTerms {
        OTAHandoffProfileTerms(identifier: identifier, team: team,
                               expiration: expiration, containsIdentityCertificate: cert)
    }

    func testHandoffTermsRejectTeamMismatch() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let main = OTAConfig.releaseBundleIdentifier
        let components: Set<String> = [main, main + ".ShareExtension", main + ".PacketTunnel"]
        // 没有任何描述文件：无同队材料可用。
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [], identityValidUntil: now.addingTimeInterval(90 * 86400),
            receiptTeam: "TEAMAAAA", receiptExpiry: now.addingTimeInterval(30 * 86400),
            requiredComponents: components), .teamMismatch)
        // 有描述文件但团队不同，或同队但未绑定当前证书。
        let foreign = profileTerms(identifier: main, team: "TEAMBBBB",
                                   expiration: now.addingTimeInterval(90 * 86400))
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [foreign], identityValidUntil: now.addingTimeInterval(90 * 86400),
            receiptTeam: "TEAMAAAA", receiptExpiry: now.addingTimeInterval(30 * 86400),
            requiredComponents: components), .teamMismatch)
        let unbound = profileTerms(identifier: main, team: "TEAMAAAA",
                                   expiration: now.addingTimeInterval(90 * 86400), cert: false)
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [unbound], identityValidUntil: now.addingTimeInterval(90 * 86400),
            receiptTeam: "TEAMAAAA", receiptExpiry: now.addingTimeInterval(30 * 86400),
            requiredComponents: components), .teamMismatch)
    }

    func testHandoffTermsRejectValidityNotExtended() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let main = OTAConfig.releaseBundleIdentifier
        let components: Set<String> = [main]
        let receiptExpiry = now.addingTimeInterval(30 * 86400)
        // 描述文件先于收据到期：签出来只会更短。
        let shortProfile = profileTerms(identifier: main, team: "TEAMAAAA",
                                        expiration: now.addingTimeInterval(10 * 86400))
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [shortProfile], identityValidUntil: now.addingTimeInterval(90 * 86400),
            receiptTeam: "TEAMAAAA", receiptExpiry: receiptExpiry,
            requiredComponents: components), .validityNotExtended)
        // 描述文件够长但证书先到期：取两者更早者比，仍不过。
        let longProfile = profileTerms(identifier: main, team: "TEAMAAAA",
                                       expiration: now.addingTimeInterval(90 * 86400))
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: [longProfile], identityValidUntil: now.addingTimeInterval(10 * 86400),
            receiptTeam: "TEAMAAAA", receiptExpiry: receiptExpiry,
            requiredComponents: components), .validityNotExtended)
    }

    func testHandoffTermsRejectUncoveredComponents() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let main = OTAConfig.releaseBundleIdentifier
        let expiry = now.addingTimeInterval(90 * 86400)
        let profiles = [
            profileTerms(identifier: main, team: "TEAMAAAA", expiration: expiry),
            profileTerms(identifier: main + ".ShareExtension", team: "TEAMAAAA", expiration: expiry),
        ]
        XCTAssertEqual(OTAHandoffTerms.rejection(
            profiles: profiles, identityValidUntil: expiry,
            receiptTeam: "TEAMAAAA", receiptExpiry: now.addingTimeInterval(30 * 86400),
            requiredComponents: [main, main + ".ShareExtension", main + ".PacketTunnel"]),
            .componentsUncovered)
    }

    func testHandoffTermsAcceptsExtendingCoveringProfiles() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let main = OTAConfig.releaseBundleIdentifier
        let expiry = now.addingTimeInterval(90 * 86400)
        let components: Set<String> = [main, main + ".ShareExtension", main + ".PacketTunnel"]
        let exact = components.map {
            profileTerms(identifier: $0, team: "TEAMAAAA", expiration: expiry)
        }
        XCTAssertNil(OTAHandoffTerms.rejection(
            profiles: exact, identityValidUntil: expiry,
            receiptTeam: "TEAMAAAA", receiptExpiry: now.addingTimeInterval(30 * 86400),
            requiredComponents: components))
        // 通配描述文件按模式覆盖全部组件，同样放行。注意
        // 通配口径与续签通道一致（SigningPolicy.matches）：
        // 模式按前缀匹配，「aurora.*」只覆盖 aurora 之下的
        // 子标识、不覆盖 aurora 本身；覆盖全家（含主程序）
        // 要用上一级前缀。
        let familyWildcard = main.split(separator: ".").dropLast().joined(separator: ".") + ".*"
        let wildcard = [profileTerms(identifier: familyWildcard, team: "TEAMAAAA", expiration: expiry)]
        XCTAssertNil(OTAHandoffTerms.rejection(
            profiles: wildcard, identityValidUntil: expiry,
            receiptTeam: "TEAMAAAA", receiptExpiry: now.addingTimeInterval(30 * 86400),
            requiredComponents: components))
    }

    // MARK: 包型组件集判定

    func testHandoffVariantFromComponentSets() {
        let main = OTAConfig.releaseBundleIdentifier
        // 现行包型口径（与 SigningPolicy 及 OTAVariantTests
        // 的安装器判定一致）：Free/Full 两形态都含小组件
        // 扩展，Full 再加隧道扩展。
        XCTAssertEqual(OTAPackageVariant.installed(
            componentIDs: [main, main + ".ShareExtension", main + ".Widgets"]), .free)
        XCTAssertEqual(OTAPackageVariant.installed(
            componentIDs: [main, main + ".ShareExtension", main + ".Widgets",
                           main + ".PacketTunnel"]), .full)
        XCTAssertNil(OTAPackageVariant.installed(componentIDs: [main]))
        XCTAssertNil(OTAPackageVariant.installed(
            componentIDs: [main, main + ".PacketTunnel"]))
        // 旧组合（无小组件扩展）在交接门继续失败关闭：交接
        // 验的是新下载的包、现行打包链必含小组件；旧组合
        // 只在 SigningPolicy.variant 的已装包续签/检查路被
        // 承认，不进交接门。
        XCTAssertNil(OTAPackageVariant.installed(
            componentIDs: [main, main + ".ShareExtension"]))
        XCTAssertNil(OTAPackageVariant.installed(
            componentIDs: [main, main + ".ShareExtension", main + ".PacketTunnel"]))
        // 凭据包型与实际包型的接受关系：历史 Aurora 只对
        // Full 形态成立，Free/Full 互不接受。
        XCTAssertTrue(OTAPackageVariant.aurora.accepts(installed: .full))
        XCTAssertTrue(OTAPackageVariant.full.accepts(installed: .full))
        XCTAssertTrue(OTAPackageVariant.free.accepts(installed: .free))
        XCTAssertFalse(OTAPackageVariant.full.accepts(installed: .free))
        XCTAssertFalse(OTAPackageVariant.free.accepts(installed: .full))
    }

    // MARK: 签发时机

    // 没有已下载并全链校验通过的包时，移交入口返回 nil：
    // 凭据只在 packageForInstaller 成功之后才签发。
    @MainActor
    func testHandoffNotIssuedWithoutVerifiedPackage() async {
        let store = OTAStore(defaults: defaults, baseDirectory: tempDirectory)
        let center = OTAUpdateCenter(store: store, installedVariantProvider: { .aurora })
        let handoff = await center.packageForInstallerWithHandoff()
        XCTAssertNil(handoff)
    }

    // MARK: worker 守卫

    func testManualImportOfSelfPackageStillHitsRenewalGuard() async throws {
        let url = try makeSelfIPA(full: true)
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        // XCTAssert 的 autoclosure 不支持 await：先把 actor 调用
        // 的结果/错误接到变量里，再用同步断言校验（语义与
        // XCTAssertThrowsError 等价：未抛错同样记失败）。
        var importError: Error?
        do {
            try await worker.importIPA(url)
        } catch {
            importError = error
        }
        if let importError {
            guard case SigningLocalError.useRenewal = importError else {
                return XCTFail("无凭据导入自家包必须被 useRenewal 拒绝，实际为 \(importError)")
            }
        } else {
            XCTFail("无凭据导入自家包必须被 useRenewal 拒绝，实际未抛错")
        }
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }

    func testHandoffImportRejectsMismatchedPackage() async throws {
        let url = try makeSelfIPA(full: true)
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        // 凭据绑的是另一个包的 SHA：与待导入文件对不上。
        let credential = OTAUpdateHandoffRegistry.shared.issue(
            sha256: digest("some-other-package"), sequence: 31, variant: .full)
        var importError: Error?
        do {
            try await worker.importOTAUpdateIPA(url, credential: credential)
        } catch {
            importError = error
        }
        if let importError {
            XCTAssertEqual(importError as? OTAUpdateHandoffError, .packageMismatch)
        } else {
            XCTFail("凭据与文件 SHA 对不上时必须被拒绝，实际未抛错")
        }
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }

    func testHandoffImportRejectsVariantMismatch() async throws {
        let url = try makeSelfIPA(full: true)
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        // 凭据与文件 SHA 对得上，但凭据包型是 Free、包是
        // Full 形态：R4 组件集核对拒绝。
        let credential = OTAUpdateHandoffRegistry.shared.issue(
            sha256: try OTASHA256.fileDigest(url), sequence: 31, variant: .free)
        var importError: Error?
        do {
            try await worker.importOTAUpdateIPA(url, credential: credential)
        } catch {
            importError = error
        }
        if let importError {
            XCTAssertEqual(importError as? OTAUpdateHandoffError, .variantMismatch)
        } else {
            XCTFail("凭据包型与包形态不一致时必须被拒绝，实际未抛错")
        }
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }

    func testHandoffImportRejectsLegacyFullShapeWithWebsiteGuidance() async throws {
        let url = try makeSelfIPA(full: true, widgets: false)
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        // 凭据与文件 SHA、包型都对得上，但包是旧形态
        // Full（主＋分享＋隧道、无小组件扩展）：交接以
        // 独立原因拒绝并指路官网直装，不落到
        // variantUnverifiable，更不放行。
        let credential = OTAUpdateHandoffRegistry.shared.issue(
            sha256: try OTASHA256.fileDigest(url), sequence: 31, variant: .full)
        var importError: Error?
        do {
            try await worker.importOTAUpdateIPA(url, credential: credential)
        } catch {
            importError = error
        }
        if let importError {
            XCTAssertEqual(importError as? OTAUpdateHandoffError, .legacyShape)
            XCTAssertNotEqual(importError as? OTAUpdateHandoffError, .variantUnverifiable)
        } else {
            XCTFail("旧形态 Full 包必须被拒绝，实际未抛错")
        }
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey) }
        XCTAssertTrue(OTAUpdateHandoffError.legacyShape.userMessage.contains("官网直装"),
                      "旧形态拒绝文案须指路官网直装，实际为：\(OTAUpdateHandoffError.legacyShape.userMessage)")
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }

    func testHandoffImportRejectsLegacyFreeShapeWithWebsiteGuidance() async throws {
        let url = try makeSelfIPA(full: false, widgets: false)
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        // 旧形态 Free（只有主＋分享、无小组件扩展）：与
        // 旧形态 Full 同口径，独立原因＋官网直装指路。
        let credential = OTAUpdateHandoffRegistry.shared.issue(
            sha256: try OTASHA256.fileDigest(url), sequence: 31, variant: .free)
        var importError: Error?
        do {
            try await worker.importOTAUpdateIPA(url, credential: credential)
        } catch {
            importError = error
        }
        if let importError {
            XCTAssertEqual(importError as? OTAUpdateHandoffError, .legacyShape)
            XCTAssertNotEqual(importError as? OTAUpdateHandoffError, .variantUnverifiable)
        } else {
            XCTFail("旧形态 Free 包必须被拒绝，实际未抛错")
        }
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey) }
        XCTAssertTrue(OTAUpdateHandoffError.legacyShape.userMessage.contains("官网直装"),
                      "旧形态拒绝文案须指路官网直装，实际为：\(OTAUpdateHandoffError.legacyShape.userMessage)")
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }

    func testHandoffImportRejectsWithoutSigningMaterial() async throws {
        // 前提：测试宿主没有已保存的签名材料（有则本例
        // 前提不成立，跳过）。
        try XCTSkipIf((try? SigningStorage.load()) != nil,
                      "测试宿主已有签名材料，跳过无材料用例")
        let url = try makeSelfIPA(full: true)
        let worker = SigningWorker()
        let before = await worker.pendingImport()
        let credential = OTAUpdateHandoffRegistry.shared.issue(
            sha256: try OTASHA256.fileDigest(url), sequence: 31, variant: .full)
        var importError: Error?
        do {
            try await worker.importOTAUpdateIPA(url, credential: credential)
        } catch {
            importError = error
        }
        if let importError {
            XCTAssertEqual(importError as? OTAUpdateHandoffError, .missingMaterial)
        } else {
            XCTFail("没有签名材料时必须被拒绝，实际未抛错")
        }
        let after = await worker.pendingImport()
        XCTAssertEqual(after, before)
    }
}
