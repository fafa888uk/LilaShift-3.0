// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Network
import NetworkHubCore
import SwiftUI
import XCTest
@testable import GestaltX

final class NetworkHubPlatformTests: XCTestCase {
    func testVaultEncryptsAndAuthenticatesBackup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = "LilaShift.NetworkHub.tests." + UUID().uuidString
        let vault = NetworkHubVault(root: root, service: service)
        let fixture = "trojan://fixture-password@node.example.test:443#Fixture"
        let parsed = try HubSubscriptionParser.parse(Data(fixture.utf8))
        let subscription = HubSubscription(name: "Fixture", source: nil, nodes: parsed.nodes)
        do {
            _ = try await vault.update { $0.subscriptions = [subscription] }
            let disk = try Data(contentsOf: root.appendingPathComponent("library.v1"))
            XCTAssertNil(disk.range(of: Data("fixture-password".utf8)))
            let independentReader = NetworkHubVault(root: root, service: service)
            let reopened = try await independentReader.snapshot()
            XCTAssertEqual(reopened.subscriptions.first?.nodes.first?.configuration, fixture)

            let backup = try await vault.backup()
            let preview = try await vault.prepareRestore(backup.data, recoveryKey: backup.recoveryKey)
            let metadata = try XCTUnwrap(preview.metadata)
            XCTAssertEqual(metadata.formatVersion, 2)
            XCTAssertEqual(metadata.dataSchemaVersion, HubLibrary.currentVersion)
            XCTAssertEqual(metadata.appVersion, GestaltBrand.version)
            XCTAssertEqual(metadata.buildNumber, GestaltBrand.build)
            XCTAssertEqual(metadata.sha256.count, 64)
            XCTAssertEqual(metadata.subscriptions, 1)
            XCTAssertEqual(metadata.nodes, 1)
            XCTAssertNil(backup.data.range(of: Data("fixture-password".utf8)))
            var future = backup.data
            future[8] = 3 // First byte after the eight-byte envelope marker.
            do {
                _ = try await vault.prepareRestore(future, recoveryKey: backup.recoveryKey)
                XCTFail("A future envelope version was accepted")
            } catch { XCTAssertEqual(error as? HubError, .unsupportedVersion) }
            var corrupted = backup.data
            corrupted[corrupted.index(before: corrupted.endIndex)] ^= 1
            do {
                _ = try await vault.restore(corrupted, recoveryKey: backup.recoveryKey)
                XCTFail("A modified backup authenticated successfully")
            } catch { XCTAssertEqual(error as? HubError, .invalidBackup) }
            let restored = try await vault.restore(backup.data, recoveryKey: backup.recoveryKey)
            XCTAssertEqual(restored.subscriptions.first?.nodes.first?.host, "node.example.test")
            let cleared = try await vault.clear(discardSharedInbox: false)
            XCTAssertTrue(cleared.subscriptions.isEmpty)
        } catch {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        try? FileManager.default.removeItem(at: root)
    }

    func testLegacyLibraryFixturePreviewRestoreAndRepeatAreNonDestructive() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        do {
            let baseline = HubSubscription(name: "Current", source: nil, nodes: [])
            _ = try await vault.update { $0.subscriptions = [baseline] }
            let file = root.appending(path: "library.v1")
            let original = try Data(contentsOf: file)
            var legacy = HubLibrary()
            legacy.subscriptions = [HubSubscription(name: "5.4 fixture", source: nil, nodes: [])]
            let sealed = try makeLegacyFixture(JSONEncoder().encode(legacy))
            let preview = try await vault.prepareRestore(sealed.data, recoveryKey: sealed.key)
            XCTAssertEqual(preview.subscriptionCount, 1)
            XCTAssertNil(preview.metadata, "Do not invent metadata absent in the old export")
            XCTAssertEqual(try Data(contentsOf: file), original, "Preview must not write")
            let restored = try await vault.restore(preview)
            XCTAssertEqual(restored.subscriptions.map(\.name), ["5.4 fixture"])
            XCTAssertEqual(restored.events.map(\.kind), [.storageRestored])
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            let safetyCopy = try XCTUnwrap(names.first { $0.hasPrefix("pre-restore-") })
            XCTAssertEqual(try Data(contentsOf: root.appending(path: safetyCopy)), original)
            let appliedBytes = try Data(contentsOf: file)
            let repeatRestore = try await vault.restore(sealed.data, recoveryKey: sealed.key)
            XCTAssertEqual(repeatRestore.events.map(\.id), restored.events.map(\.id))
            XCTAssertEqual(try Data(contentsOf: file), appliedBytes, "Identical import is a no-op")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), names.sorted())
        } catch {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        _ = try await vault.clear(discardSharedInbox: false)
        try FileManager.default.removeItem(at: root)
    }

    func testLegacyCorruptionMissingUnknownAndFutureFieldsLeaveStorageUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        do {
            _ = try await vault.update { $0.record(.imported) }
            let file = root.appending(path: "library.v1")
            let original = try Data(contentsOf: file)
            let cases: [(String, HubError)] = [
                (#"{"version":2,"subscriptions":[],"events":[]}"#, .unsupportedVersion),
                (#"{"version":1,"subscriptions":[]}"#, .invalidBackup),
                (#"{"version":1,"subscriptions":[],"events":[],"futureSetting":true}"#, .invalidBackup)
            ]
            for (json, expected) in cases {
                let sealed = try makeLegacyFixture(Data(json.utf8))
                do {
                    _ = try await vault.restore(sealed.data, recoveryKey: sealed.key)
                    XCTFail("An incompatible backup reached restore")
                } catch { XCTAssertEqual(error as? HubError, expected) }
                XCTAssertEqual(try Data(contentsOf: file), original)
            }
            let valid = try makeLegacyFixture(JSONEncoder().encode(HubLibrary()))
            do {
                _ = try await vault.restore(Data(valid.data.prefix(16)), recoveryKey: valid.key)
                XCTFail("A truncated backup reached restore")
            } catch { XCTAssertEqual(error as? NetworkHubVault.RecoveryError, .truncatedBackup) }
            XCTAssertEqual(try Data(contentsOf: file), original)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["library.v1"])
        } catch {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        _ = try await vault.clear(discardSharedInbox: false)
        try FileManager.default.removeItem(at: root)
    }

    // The 5.4 export format used AES-GCM combined bytes with v1 AAD,
    // not a separate manifest. This is a synthetic fixture, not a user's backup.
    private func makeLegacyFixture(_ json: Data) throws -> (data: Data, key: String) {
        let key = SymmetricKey(size: .bits256)
        let box = try AES.GCM.seal(json, using: key, authenticating: Data("LilaShift Network Hub v1".utf8))
        return (try XCTUnwrap(box.combined), key.withUnsafeBytes { Data($0).base64EncodedString() })
    }

    func testRestoreReadbackFailureRollsBackExactEncryptedLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let service = "LilaShift.NetworkHub.tests." + UUID().uuidString
        let vault = NetworkHubVault(root: root, service: service)
        do {
            let old = HubSubscription(name: "Before", source: nil, nodes: [])
            _ = try await vault.update { $0.subscriptions = [old] }
            let url = root.appending(path: "library.v1")
            let before = try Data(contentsOf: url)
            var imported = HubLibrary()
            imported.subscriptions = [HubSubscription(name: "Imported", source: nil, nodes: [])]
            let backup = try makeLegacyFixture(JSONEncoder().encode(imported))
            let failing = NetworkHubVault(root: root, service: service, beforeRestoreReadback: {
                throw CocoaError(.fileReadUnknown)
            })
            do {
                _ = try await failing.restore(backup.data, recoveryKey: backup.key)
                XCTFail("A failed post-write read cannot succeed")
            } catch NetworkHubVault.RestoreFailure.previousLibraryVerified {
                XCTAssertEqual(try Data(contentsOf: url), before)
                let actual = try await failing.snapshot()
                XCTAssertEqual(actual.subscriptions.map(\.id), [old.id])
            }
        } catch {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        _ = try await vault.clear(discardSharedInbox: false)
        try FileManager.default.removeItem(at: root)
    }

    func testCancelledRestoreDoesNotChangeTheVault() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        let backup = try makeLegacyFixture(JSONEncoder().encode(HubLibrary()))
        let operation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await vault.restore(backup.data, recoveryKey: backup.key)
        }
        do {
            _ = try await operation.value
            XCTFail("A restore cancelled before commit must not write")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testSharedNetworkConfigurationIsEncryptedAndAuthenticated() throws {
        let recipient = Curve25519.KeyAgreement.PrivateKey()
        let plaintext = Data("trojan://fixture-password@node.example.test:443".utf8)
        var ciphertext = try SharedNetworkInbox.seal(plaintext, to: recipient.publicKey)
        XCTAssertNil(ciphertext.range(of: plaintext))
        XCTAssertEqual(try SharedNetworkInbox.open(ciphertext, with: recipient), plaintext)
        XCTAssertThrowsError(try SharedNetworkInbox.open(ciphertext, with: Curve25519.KeyAgreement.PrivateKey()))
        ciphertext[ciphertext.index(before: ciphertext.endIndex)] ^= 1
        XCTAssertThrowsError(try SharedNetworkInbox.open(ciphertext, with: recipient))
    }

    func testTorListUsesExactAddressesAndRejectsAnInvalidDataset() throws {
        let match = try XCTUnwrap(IPv4Address("192.0.2.10"))
        let other = try XCTUnwrap(IPv4Address("192.0.2.1"))
        let list = Data("# fixture\n192.0.2.10\n2001:db8::1\n".utf8)
        XCTAssertTrue(try NetworkHubRequests.torExitStatus(match, list: list))
        XCTAssertFalse(try NetworkHubRequests.torExitStatus(other, list: list))
        XCTAssertThrowsError(try NetworkHubRequests.torExitStatus(match, list: Data("<html>".utf8)))
    }

    func testServerTCPProbeRunsAgainstRealLoopbackListener() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let started = expectation(description: "Listener is ready")
        listener.newConnectionHandler = { connection in connection.cancel() }
        listener.stateUpdateHandler = { state in
            if case .ready = state { started.fulfill() }
        }
        listener.start(queue: DispatchQueue(label: "LilaShift.NetworkHub.tests.loopback"))
        defer { listener.cancel() }
        await fulfillment(of: [started], timeout: 3)
        let port = try XCTUnwrap(listener.port?.rawValue)
        let result = try await HubTCPProbe.run(host: "127.0.0.1", port: port)
        XCTAssertNotNil(result.milliseconds)
        XCTAssertNil(result.failure)
    }

    @MainActor
    func testPullToRefreshJoinsTheRunningSubscriptionCommit() async {
        let model = NetworkHubModel()
        let before = model.changeToken
        model.updateAll()
        XCTAssertTrue(model.busy)
        await model.refreshAndWait()
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.changeToken, before + 1)
    }

    @MainActor
    func testNetworkHubRendersBasicModeHome() throws {
        let host = UIHostingController(rootView: NavigationStack { NetworkHubView(model: NetworkHubModel()) })
        host.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(bounds: host.view.bounds)
        let image = renderer.image { context in host.view.layer.render(in: context.cgContext) }
        XCTAssertEqual(image.size.width, 402)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Network Hub basic mode (iOS Simulator)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
