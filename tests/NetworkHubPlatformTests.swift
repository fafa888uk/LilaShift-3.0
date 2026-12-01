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
            var corrupted = backup.data
            corrupted[corrupted.startIndex] ^= 1
            do {
                _ = try await vault.restore(corrupted, recoveryKey: backup.recoveryKey)
                XCTFail("A modified backup authenticated successfully")
            } catch { XCTAssertEqual(error as? HubError, .invalidBackup) }
            let restored = try await vault.restore(backup.data, recoveryKey: backup.recoveryKey)
            XCTAssertEqual(restored.subscriptions.first?.nodes.first?.host, "node.example.test")
            let cleared = try await vault.clear()
            XCTAssertTrue(cleared.subscriptions.isEmpty)
        } catch {
            _ = try? await vault.clear()
            try? FileManager.default.removeItem(at: root)
            throw error
        }
        try? FileManager.default.removeItem(at: root)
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
    func testNetworkHubRendersBasicModeHome() throws {
        let host = UIHostingController(rootView: NavigationStack { NetworkHubView() })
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
