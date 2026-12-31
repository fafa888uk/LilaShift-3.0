// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Network
import NetworkHubCore
import SwiftUI
import XCTest
@testable import GestaltX

final class NetworkHubPlatformTests: XCTestCase {
    @MainActor
    func testTunnelRollbackAndCommitRespectTheLatestGeneration() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let pointer = directory.appendingPathComponent(HubTunnelConfigurationManifest.pointerFileName)
        let first = try SharedTunnelConfiguration.publish(Data("one".utf8), in: [directory])
        let second = try SharedTunnelConfiguration.publish(Data("two".utf8), in: [directory])
        let oldRestored = SharedTunnelConfiguration.rollback(first)
        XCTAssertFalse(oldRestored)
        SharedTunnelConfiguration.commit(first)
        XCTAssertEqual(try Data(contentsOf: pointer), second.pointer)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(second.manifest.fileName)),
                       Data("two".utf8))

        let restored = SharedTunnelConfiguration.rollback(second)
        XCTAssertTrue(restored)
        XCTAssertEqual(try Data(contentsOf: pointer), first.pointer)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(first.manifest.fileName)),
                       Data("one".utf8))
        XCTAssertFalse(fm.fileExists(atPath: directory.appendingPathComponent(second.manifest.fileName).path))
        let outside = directory.appendingPathComponent(
            HubTunnelConfigurationManifest.fileName(generation: UUID().uuidString))
        try Data("untouched".utf8).write(to: outside)
        let last = try SharedTunnelConfiguration.publish(Data("end".utf8), in: [directory])
        SharedTunnelConfiguration.commit(last)
        XCTAssertEqual(try Data(contentsOf: pointer), last.pointer)
        XCTAssertEqual(try Data(contentsOf: outside), Data("untouched".utf8))
        XCTAssertFalse(fm.fileExists(atPath: directory.appendingPathComponent(first.manifest.fileName).path))
        let lateRollback = SharedTunnelConfiguration.rollback(last)
        XCTAssertFalse(lateRollback)
        XCTAssertEqual(try Data(contentsOf: pointer), last.pointer)
    }

    @MainActor
    func testTunnelPublicationSkipsUnreadablePointerAndRejectsReplacedOwner() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let blocked = root.appendingPathComponent("blocked", isDirectory: true)
        let other = root.appendingPathComponent("eligible", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let pointerName = HubTunnelConfigurationManifest.pointerFileName
        let blockedPointer = blocked.appendingPathComponent(pointerName, isDirectory: true)
        try fm.createDirectory(at: blockedPointer, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let marker = blockedPointer.appendingPathComponent("keep")
        try Data("safe".utf8).write(to: marker)
        let active = try SharedTunnelConfiguration.publish(Data("cfg".utf8), in: [blocked, other])
        XCTAssertEqual(active.container, other)
        XCTAssertEqual(try Data(contentsOf: marker), Data("safe".utf8))
        let pointer = other.appendingPathComponent(pointerName)
        let replacement = try XCTUnwrap(HubTunnelConfigurationManifest(
            generation: UUID().uuidString, byteCount: 3).encoded())
        try replacement.write(to: pointer, options: .atomic)
        let reverted = SharedTunnelConfiguration.rollback(active)
        XCTAssertFalse(reverted)
        SharedTunnelConfiguration.commit(active)
        XCTAssertEqual(try Data(contentsOf: pointer), replacement)
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent(active.manifest.fileName)),
                       Data("cfg".utf8))
        try active.pointer.write(to: pointer, options: .atomic)
        let rolledBack = SharedTunnelConfiguration.rollback(active)
        XCTAssertTrue(rolledBack)
        XCTAssertFalse(fm.fileExists(atPath: pointer.path))
    }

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

    @MainActor
    func testRestoreRejectsAStalePreviewAndReloadsTheIndependentEdit() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let service = "LilaShift.NetworkHub.tests." + UUID().uuidString
        let vault = NetworkHubVault(root: root, service: service)
        addTeardownBlock {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
        }
        let local = HubSubscription(name: "Local", source: nil, nodes: [])
        let edit = HubSubscription(name: "Keep this edit", source: nil, nodes: [])
        try await vault.update { $0.subscriptions = [local] }
        let archive = try makeLegacyFixture(JSONEncoder().encode(HubLibrary()))
        let picked = root.appending(path: "incoming.lilanetbackup")
        try archive.data.write(to: picked)
        let model = NetworkHubModel(vault: vault, syncReminders: { _ in })
        try await model.loadLocalLibrary()
        model.previewBackup(picked, recoveryKey: archive.key)
        await model.waitForCurrentOperation()
        let plan = try XCTUnwrap(model.pendingRestore)
        XCTAssertEqual(plan.before.subscriptions, 1)
        XCTAssertEqual(plan.subscriptionCount, 0)
        let other = NetworkHubVault(root: root, service: service)
        try await other.update { $0.subscriptions.append(edit) }
        let file = root.appending(path: "library.v1")
        let expected = try Data(contentsOf: file)
        model.restorePreparedBackup()
        await model.waitForCurrentOperation()
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.pendingRestore)
        XCTAssertEqual(model.library.subscriptions.map(\.id), [local.id, edit.id])
        XCTAssertEqual(try Data(contentsOf: file), expected)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path)
            .contains(where: { $0.hasPrefix("pre-restore-") }))
        let second = try await vault.prepareRestore(archive.data, recoveryKey: archive.key)
        try FileManager.default.removeItem(at: file)
        do { _ = try await vault.restore(second); XCTFail("Recreated a deletion after preview") }
        catch { XCTAssertEqual(error as? NetworkHubVault.RestoreFailure, .stalePreview) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testFailedNetworkRestoreKeepsAChangedOrDeletedLibraryAndVerifiedSafetyCopy() async throws {
        for deleteInstead in [false, true] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let service = "LilaShift.NetworkHub.tests." + UUID().uuidString
            let vault = NetworkHubVault(root: root, service: service)
            addTeardownBlock {
                _ = try? await vault.clear(discardSharedInbox: false)
                try? FileManager.default.removeItem(at: root)
            }
            let local = HubSubscription(name: "Before", source: nil, nodes: [])
            let edited = HubSubscription(name: "Other edit", source: nil, nodes: [])
            let file = root.appending(path: "library.v1")
            try await vault.update { $0.subscriptions = [edited] }
            let newer = try Data(contentsOf: file)
            try await vault.update { $0.subscriptions = [local] }
            let previous = try Data(contentsOf: file)
            let competing = NetworkHubVault(root: root, service: service, beforeRestoreReadback: {
                if deleteInstead { try FileManager.default.removeItem(at: file) }
                else { try newer.write(to: file, options: .atomic) }
            })
            let archive = try makeLegacyFixture(JSONEncoder().encode(HubLibrary()))
            do { _ = try await competing.restore(archive.data, recoveryKey: archive.key); XCTFail("Unexpected success") }
            catch { XCTAssertEqual(error as? NetworkHubVault.RestoreFailure, .externalResultPreserved) }
            let actual = try await competing.snapshot()
            XCTAssertEqual(actual.subscriptions.map(\.id), deleteInstead ? [] : [edited.id])
            if deleteInstead { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path)) }
            else { XCTAssertEqual(try Data(contentsOf: file), newer) }
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            let safety = try XCTUnwrap(names.first(where: { $0.hasPrefix("pre-restore-") }))
            XCTAssertEqual(try Data(contentsOf: root.appending(path: safety)), previous)
        }
    }

    func testRestoreFailureDoesNotTurnMissingLibraryIntoAnEmptyFile() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString,
                                    beforeRestoreReadback: { throw CocoaError(.fileReadUnknown) })
        addTeardownBlock {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
        }
        var incoming = HubLibrary()
        incoming.subscriptions = [HubSubscription(name: "Example", source: nil, nodes: [])]
        let archive = try makeLegacyFixture(JSONEncoder().encode(incoming))
        do { _ = try await vault.restore(archive.data, recoveryKey: archive.key); XCTFail("Unexpected success") }
        catch { XCTAssertEqual(error as? NetworkHubVault.RestoreFailure, .previousLibraryVerified) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "library.v1").path))
        let actual = try await vault.snapshot()
        XCTAssertTrue(actual.subscriptions.isEmpty)
    }

    @MainActor
    func testOnDeviceSafetyCopiesCanBeReviewedRestoredAndRemovedWithoutAffectingExports() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        addTeardownBlock {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
        }
        let initial = try await vault.safetyCopies()
        XCTAssertTrue(initial.isEmpty)
        let item = HubSubscription(name: "Keep", source: nil, nodes: [])
        try await vault.update { $0.subscriptions = [item] }
        let export = root.appending(path: "my-export.lilanetbackup")
        let untouched = root.appending(path: "pre-restore-not-a-uuid.v1")
        let encrypted = try await vault.backup()
        try encrypted.data.write(to: export)
        try Data("other".utf8).write(to: untouched)
        let empty = try makeLegacyFixture(JSONEncoder().encode(HubLibrary()))
        _ = try await vault.restore(empty.data, recoveryKey: empty.key)
        let model = NetworkHubModel(vault: vault, syncReminders: { _ in })
        try await model.loadLocalLibrary()
        XCTAssertTrue(model.library.subscriptions.isEmpty)
        let copies = try await model.safetyCopies()
        XCTAssertEqual(copies.count, 1)
        let selected = try XCTUnwrap(copies.first)
        model.previewSafetyCopy(selected)
        await model.waitForCurrentOperation()
        let plan = try XCTUnwrap(model.pendingRestore)
        XCTAssertEqual(plan.safetyCopy, selected)
        XCTAssertNil(plan.metadata)
        XCTAssertEqual(plan.before.subscriptions, 0)
        XCTAssertEqual(plan.subscriptionCount, 1)
        model.restorePreparedBackup()
        await model.waitForCurrentOperation()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.library.subscriptions.map(\.id), [item.id])
        let after = try await vault.safetyCopies()
        XCTAssertEqual(after.count, 2)
        let previous = try XCTUnwrap(after.first { $0.id != selected.id })
        let invalidated = try await vault.prepareRestore(previous)
        model.removeSafetyCopy(previous)
        await model.waitForCurrentOperation()
        XCTAssertNil(model.error)
        do { _ = try await vault.restore(invalidated); XCTFail("Applied a deleted local copy") }
        catch { XCTAssertEqual(error as? NetworkHubVault.RestoreFailure, .stalePreview) }
        let current = try await vault.snapshot()
        XCTAssertEqual(current.subscriptions.map(\.id), [item.id])
        _ = try await vault.clear(discardSharedInbox: false)
        let none = try await vault.safetyCopies()
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(try Data(contentsOf: export), encrypted.data)
        XCTAssertEqual(try Data(contentsOf: untouched), Data("other".utf8))
    }

    func testNetworkSafetyListRejectsLinkedDirectoriesAndDoesNotEraseTheirContents() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let original = folder.appending(path: "local")
        let link = folder.appending(path: "linked")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let unrelated = original.appending(path: "pre-restore-\(UUID().uuidString).v1")
        try Data("keep".utf8).write(to: unrelated)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        let vault = NetworkHubVault(root: link, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        do { _ = try await vault.safetyCopies(); XCTFail("A linked folder must not be listed") }
        catch { XCTAssertEqual(error as? HubError, .storageFailure) }
        do { _ = try await vault.clear(discardSharedInbox: false); XCTFail("Linked content was removed") }
        catch { XCTAssertEqual(error as? HubError, .storageFailure) }
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep".utf8))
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

    // Only local fixtures and the app's isolated test vault are used here.
    // No DNS lookup, endpoint request or notification permission is needed.
    private actor SubscriptionScript {
        private var counts: [String: Int] = [:]

        func fetch(_ url: URL, validators: HubHTTPValidators?) throws -> HubSubscriptionResponse {
            counts[url.path, default: 0] += 1
            if url.path == "/2" && counts[url.path] == 1 {
                throw URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: url])
            }
            let parsed = url.path == "/1" ? try NetworkHubPlatformTests.sampleNodes() : nil
            return HubSubscriptionResponse(parsed: parsed, quota: nil, validators: validators)
        }

        func calls() -> [String: Int] { counts }
    }

    private static func sampleNodes() throws -> HubParsedSubscription {
        try HubSubscriptionParser.parse(Data("trojan://fixture-password@node.example.test:443#Fixture".utf8))
    }

    private func sampleSource(_ index: Int) throws -> HubSubscription {
        let url = try XCTUnwrap(URL(string: "https://subscriptions.example.test/\(index)?token=private-fixture"))
        var item = HubSubscription(name: "Fixture \(index)", source: url, userAgent: "Fixture/1",
                                   nodes: try Self.sampleNodes().nodes)
        item.autoRefreshHours = 6
        item.updated = Date(timeIntervalSince1970: 1_700_000_000)
        item.lastAttempt = item.updated
        item.validators = HubHTTPValidators(etag: "\"fixture-\(index)\"", lastModified: nil)
        item.quota = HubQuota(header: "upload=2; download=3; total=100")
        item.nodes[0].customName = "Personal name"
        item.nodes[0].group = "Work"
        item.nodes[0].favorite = true
        item.nodes[0].samples = [HubProbeSample(milliseconds: 31, failure: nil)]
        return item
    }

    @MainActor
    private func makeRefreshModel(
        _ subscriptions: [HubSubscription], loader: @escaping NetworkHubModel.SubscriptionLoader
    ) async throws -> NetworkHubModel {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        addTeardownBlock {
            _ = try? await vault.clear(discardSharedInbox: false)
            try? FileManager.default.removeItem(at: root)
        }
        try await vault.update { $0.subscriptions = subscriptions }
        let model = NetworkHubModel(vault: vault, subscriptionLoader: loader, syncReminders: { _ in })
        try await model.loadLocalLibrary()
        return model
    }

    @MainActor
    func testRefreshJoinsSingleFlightAndRetriesOnlyFailedEnabledSources() async throws {
        let script = SubscriptionScript()
        let first = try sampleSource(1)
        let second = try sampleSource(2)
        let third = try sampleSource(3)
        var disabled = try sampleSource(4)
        disabled.enabled = false
        let local = HubSubscription(name: "Local", source: nil, nodes: [])
        let model = try await makeRefreshModel([first, second, third, disabled, local]) { url, _, validators in
            try await script.fetch(url, validators: validators)
        }

        model.updateAll()
        model.updateAll()
        model.updateSubscription(first.id)
        XCTAssertTrue(model.isRefreshingSubscriptions)
        await model.refreshAndWait()

        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.isRefreshingSubscriptions)
        XCTAssertNil(model.error)
        XCTAssertNotNil(model.notice)
        XCTAssertEqual(model.changeToken, 1)
        let summary = try XCTUnwrap(model.refreshSummary)
        XCTAssertEqual(summary.outcome, .partial)
        XCTAssertEqual(summary.total, 3)
        XCTAssertEqual(summary.updated, 1)
        XCTAssertEqual(summary.unchanged, 1)
        XCTAssertEqual(summary.failed, 1)
        XCTAssertEqual(summary.remaining, 0)
        XCTAssertEqual(model.failedSubscriptionIDs, [second.id])
        let calls = await script.calls()
        XCTAssertEqual(calls, ["/1": 1, "/2": 1, "/3": 1])

        let items = model.library.subscriptions
        XCTAssertEqual(items.map(\.id), [first.id, second.id, third.id, disabled.id, local.id])
        for (source, old) in zip(items, [first, second, third]) {
            XCTAssertEqual(source.nodes.first?.id, old.nodes.first?.id)
            XCTAssertEqual(source.nodes.first?.customName, "Personal name")
            XCTAssertEqual(source.nodes.first?.group, "Work")
            XCTAssertEqual(source.nodes.first?.favorite, true)
            XCTAssertEqual(source.nodes.first?.samples.first?.milliseconds, 31)
            XCTAssertEqual(source.autoRefreshHours, 6)
            XCTAssertEqual(source.userAgent, old.userAgent)
            XCTAssertEqual(source.validators, old.validators)
        }
        XCTAssertEqual(items[1].updated, second.updated)
        XCTAssertEqual(items[1].quota.remaining, second.quota.remaining)
        XCTAssertNotEqual(items[1].lastAttempt, second.lastAttempt)
        XCTAssertEqual(items[2].quota.remaining, third.quota.remaining)
        XCTAssertEqual(items[3].lastAttempt, disabled.lastAttempt)
        let reason = try XCTUnwrap(model.failureMessage(for: items[1]))
        for value in [reason, model.notice ?? "", summary.details] {
            XCTAssertFalse(value.contains("private-fixture"))
            XCTAssertFalse(value.contains("example.test"))
        }

        model.retryFailedSubscriptions()
        await model.refreshAndWait()
        let retried = await script.calls()
        XCTAssertEqual(retried, ["/1": 1, "/2": 2, "/3": 1])
        XCTAssertEqual(model.refreshSummary?.outcome, .success)
        XCTAssertEqual(model.refreshSummary?.unchanged, 1)
        XCTAssertTrue(model.failedSubscriptionIDs.isEmpty)
        XCTAssertNil(model.failureMessage(for: model.library.subscriptions[1]))
        model.retryFailedSubscriptions()
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testAllFailedHasNoSuccessNoticeAndKeepsPreviousConfiguration() async throws {
        let source = try sampleSource(1)
        let model = try await makeRefreshModel([source]) { url, _, _ in
            throw NSError(domain: "Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: url.absoluteString])
        }
        await model.refreshAndWait()
        XCTAssertEqual(model.refreshSummary?.outcome, .failed)
        XCTAssertEqual(model.refreshSummary?.failed, 1)
        XCTAssertEqual(model.changeToken, 0)
        XCTAssertNil(model.notice)
        XCTAssertNotNil(model.error)
        let after = try XCTUnwrap(model.library.subscriptions.first)
        XCTAssertEqual(after.updated, source.updated)
        XCTAssertEqual(after.source, source.source)
        XCTAssertEqual(after.validators, source.validators)
        XCTAssertEqual(after.nodes.first?.id, source.nodes.first?.id)
        XCTAssertEqual(after.nodes.first?.configuration, source.nodes.first?.configuration)
        XCTAssertEqual(model.library.events.map(\.kind), [.refreshFailed])
        let reason = try XCTUnwrap(model.failureMessage(for: after))
        for message in [reason, model.error ?? ""] {
            XCTAssertFalse(message.contains("token"))
            XCTAssertFalse(message.contains("example.test"))
        }
    }

    @MainActor
    func testImmediateCancellationDoesNotFetchOrRecordFailure() async throws {
        let source = try sampleSource(1)
        let script = SubscriptionScript()
        let model = try await makeRefreshModel([source]) { url, _, validators in
            try await script.fetch(url, validators: validators)
        }
        model.updateAll()
        model.cancel()
        await model.refreshAndWait()
        let calls = await script.calls()
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(model.refreshSummary?.outcome, .cancelled)
        XCTAssertEqual(model.refreshSummary?.remaining, 1)
        XCTAssertTrue(model.failedSubscriptionIDs.isEmpty)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.busy)
        XCTAssertTrue(model.library.events.isEmpty)
        XCTAssertEqual(model.library.subscriptions.first?.lastAttempt, source.lastAttempt)
    }

    @MainActor
    func testCancellationAfterCommittedBatchRetainsOnlyItsCounts() async throws {
        let sources = try (1...4).map { try sampleSource($0) }
        let model = try await makeRefreshModel(sources) { url, _, validators in
            if url.path == "/4" { throw URLError(.cancelled) }
            return HubSubscriptionResponse(parsed: nil, quota: nil, validators: validators)
        }
        await model.refreshAndWait()
        let result = try XCTUnwrap(model.refreshSummary)
        XCTAssertEqual(result.outcome, .cancelled)
        XCTAssertEqual(result.unchanged, 3)
        XCTAssertEqual(result.remaining, 1)
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(model.library.events.map(\.kind), [.refreshed, .refreshed, .refreshed])
        XCTAssertEqual(model.library.subscriptions.last?.lastAttempt, sources.last?.lastAttempt)
        XCTAssertNil(model.error)
        XCTAssertTrue(model.failedSubscriptionIDs.isEmpty)
    }

    @MainActor
    func testRejectedEditsDoNotReplaceTheLibraryOrCompleteAnUnrelatedForm() async throws {
        let original = try sampleSource(1)
        let model = try await makeRefreshModel([original]) { _, _, validators in
            // A new source has no validators and cannot be accepted as unchanged.
            HubSubscriptionResponse(parsed: nil, quota: nil, validators: validators)
        }
        let submitted = model.saveSubscription(
            id: original.id, name: "Attempted change", source: "https://different.example.test/new",
            userAgent: "Other/1", enabled: false, interval: 12
        )
        XCTAssertNotNil(submitted)
        XCTAssertNil(model.importText("unsupported", remote: false, name: "Duplicate tap"))
        await model.refreshAndWait()
        await model.waitForCurrentOperation()
        XCTAssertNil(model.refreshSummary, "Pulling while saving must not start a second operation")
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.lastSuccessfulOperationID)
        let kept = try XCTUnwrap(model.library.subscriptions.first)
        XCTAssertEqual(kept.id, original.id)
        XCTAssertEqual(kept.name, original.name)
        XCTAssertEqual(kept.source, original.source)
        XCTAssertEqual(kept.updated, original.updated)
        XCTAssertEqual(kept.enabled, original.enabled)
        XCTAssertEqual(kept.validators, original.validators)
        XCTAssertEqual(kept.userAgent, original.userAgent)
        XCTAssertEqual(kept.autoRefreshHours, original.autoRefreshHours)
        XCTAssertEqual(kept.nodes.first?.configuration, original.nodes.first?.configuration)

        let invalid = model.importText("unsupported://unrecognized", remote: false, name: "Invalid")
        await model.waitForCurrentOperation()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.library.subscriptions.map(\.id), [original.id])
        XCTAssertTrue(model.library.events.isEmpty)
        await model.refreshAndWait()
        XCTAssertEqual(model.refreshSummary?.outcome, .success)
        XCTAssertNotNil(model.lastSuccessfulOperationID)
        XCTAssertNotEqual(model.lastSuccessfulOperationID, submitted)
        XCTAssertNotEqual(model.lastSuccessfulOperationID, invalid)
    }

    @MainActor
    func testRemovingRemoteSourceRequiresConfirmationAndRetainsLocalNodes() async throws {
        let original = try sampleSource(1)
        let model = try await makeRefreshModel([original]) { _, _, _ in throw HubError.unavailable }
        model.saveSubscription(id: original.id, name: original.name, source: "", userAgent: "",
                               enabled: true, interval: nil)
        await model.waitForCurrentOperation()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.library.subscriptions.first?.source, original.source)
        let operation = model.saveSubscription(
            id: original.id, name: original.name, source: "", userAgent: "",
            enabled: true, interval: nil, confirmsSourceRemoval: true
        )
        await model.waitForCurrentOperation()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.lastSuccessfulOperationID, operation)
        let local = try XCTUnwrap(model.library.subscriptions.first)
        XCTAssertNil(local.source)
        XCTAssertNil(local.autoRefreshHours)
        XCTAssertNil(local.updated)
        XCTAssertNil(local.lastAttempt)
        XCTAssertNil(local.validators)
        XCTAssertNil(local.quota.total)
        XCTAssertEqual(local.nodes.first?.id, original.nodes.first?.id)
        XCTAssertEqual(local.nodes.first?.customName, "Personal name")
        XCTAssertTrue(model.failedSubscriptionIDs.isEmpty)
    }

    @MainActor
    func testMetadataEditDoesNotEraseSamplesReceivedAfterOpeningEditor() async throws {
        let original = try sampleSource(1)
        let model = try await makeRefreshModel([original]) { _, _, _ in throw HubError.unavailable }
        var draft = try XCTUnwrap(original.nodes.first)
        draft.samples.removeAll()
        let operation = model.saveNode(id: draft.id, name: "Edited", group: "Personal", favorite: false,
                                       configuration: nil, original: draft)
        await model.waitForCurrentOperation()
        XCTAssertEqual(model.lastSuccessfulOperationID, operation)
        let node = try XCTUnwrap(model.nodes.first)
        XCTAssertEqual(node.customName, "Edited")
        XCTAssertEqual(node.group, "Personal")
        XCTAssertFalse(node.favorite)
        XCTAssertEqual(node.samples.first?.milliseconds, 31)
        XCTAssertEqual(node.configuration, draft.configuration)
    }

    @MainActor
    func testOverviewDistinguishesUnloadedFromEmptyAndCountsEnabledNodesOnly() async throws {
        XCTAssertNil(NetworkHubModel().overview)
        let empty = try await makeRefreshModel([]) { _, _, _ in throw HubError.unavailable }
        XCTAssertEqual(empty.overview?.subscriptions, 0)
        XCTAssertEqual(empty.overview?.enabledNodes, 0)
        await empty.refreshAndWait()
        XCTAssertEqual(empty.refreshSummary?.outcome, .empty)
        XCTAssertTrue(empty.library.events.isEmpty)

        let remote = try sampleSource(1)
        var disabled = try sampleSource(2)
        disabled.enabled = false
        var local = try sampleSource(3)
        local.source = nil
        local.updated = Date.distantFuture
        let overview = HubLibraryOverview([remote, disabled, local])
        XCTAssertEqual(overview.subscriptions, 3)
        XCTAssertEqual(overview.enabledSources, 1)
        XCTAssertEqual(overview.enabledNodes, 2)
        XCTAssertEqual(overview.lastSuccessfulRefresh, remote.updated)
    }

    @MainActor
    func testSkippedUnsupportedEntriesAppearInPartialSummary() async throws {
        let original = try sampleSource(1)
        let model = try await makeRefreshModel([original]) { _, _, _ in
            let content = "trojan://fixture-password@node.example.test:443#Fixture\nunsupported://bad"
            let parsed = try HubSubscriptionParser.parse(Data(content.utf8))
            return HubSubscriptionResponse(parsed: parsed, quota: nil, validators: nil)
        }
        await model.refreshAndWait()
        XCTAssertEqual(model.refreshSummary?.outcome, .partial)
        XCTAssertEqual(model.refreshSummary?.updated, 1)
        XCTAssertEqual(model.refreshSummary?.skippedEntries, 1)
        XCTAssertEqual(model.refreshSummary?.failed, 0)
        XCTAssertEqual(model.library.subscriptions.first?.nodes.first?.id, original.nodes.first?.id)
        XCTAssertEqual(model.library.events.map(\.kind), [.refreshed, .importsRejected])
        XCTAssertTrue(model.failedSubscriptionIDs.isEmpty)
    }

    @MainActor
    func testLastFailedAttemptFromExistingLibraryCanBeRetried() async throws {
        var original = try sampleSource(1)
        original.lastAttempt = Date()
        let model = try await makeRefreshModel([original]) { _, _, validators in
            HubSubscriptionResponse(parsed: nil, quota: nil, validators: validators)
        }
        XCTAssertNil(model.refreshSummary)
        XCTAssertEqual(model.failedSubscriptionIDs, [original.id])
        model.runDueRefresh()
        XCTAssertFalse(model.busy, "Automatic retries must respect the existing cooldown")
        model.retryFailedSubscriptions()
        await model.refreshAndWait()
        XCTAssertEqual(model.refreshSummary?.outcome, .success)
        XCTAssertTrue(model.failedSubscriptionIDs.isEmpty)
    }

    @MainActor
    func testNetworkFactsStackAtLargeAccessibilitySizesOnNarrowScreens() {
        let label = HubFact("Last successful subscription refresh", "December 12, 2026 at 10:45 PM")
            .environment(\.dynamicTypeSize, .accessibility3)
        let host = UIHostingController(rootView: label)
        let size = host.sizeThatFits(in: CGSize(width: 270, height: 3000))
        XCTAssertLessThanOrEqual(size.width, 271)
        XCTAssertGreaterThan(size.height, 72)
    }

    @MainActor
    func testPrivateNodeConfigurationIsExcludedFromSharingAndDiagnostics() async throws {
        let source = try sampleSource(1)
        let node = try XCTUnwrap(source.nodes.first)
        let model = try await makeRefreshModel([source]) { url, _, _ in
            throw NSError(domain: "Fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: url.absoluteString])
        }
        defer { model.cleanExport() }
        await model.refreshAndWait()
        model.exportDiagnostics()
        let log = try XCTUnwrap(model.protectedExport?.shareableURL)
        let activity = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(activity.contains("refreshFailed"))
        let summary = HubNodePresentation.redactedSummary(node)
        XCTAssertTrue(summary.contains("TCP"))
        for text in [activity, summary] {
            for sensitive in ["fixture-password", "private-fixture", "example.test", "token", "Personal name",
                              "Work", "Fixture/1", source.id.uuidString, node.id.uuidString, node.configuration] {
                XCTAssertFalse(text.contains(sensitive))
            }
        }
        model.cleanExport()
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path))
        model.exportNode(node)
        let file = try XCTUnwrap(model.protectedExport)
        XCTAssertNil(file.shareableURL, "A full configuration belongs only in the explicitly requested Files picker")
        XCTAssertEqual(try String(contentsOf: file.fileURL, encoding: .utf8), node.export)
        model.cleanExport()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.fileURL.path))
    }

    @MainActor
    func testTCPBadgesUseLatestSampleAndDeletionIsLimitedToVisibleSelection() throws {
        var first = try XCTUnwrap(sampleSource(1).nodes.first)
        let second = try XCTUnwrap(sampleSource(2).nodes.first)
        let measurement = try XCTUnwrap(HubNodePresentation.tcpSample(first))
        XCTAssertTrue(measurement.contains("TCP"))
        XCTAssertTrue(measurement.contains("ms"))
        first.samples.append(HubProbeSample(milliseconds: nil, failure: .timeout))
        let failure = try XCTUnwrap(HubNodePresentation.tcpSample(first))
        XCTAssertTrue(failure.contains("TCP"))
        XCTAssertFalse(failure.contains("31"))
        first.samples.removeAll()
        XCTAssertNil(HubNodePresentation.tcpSample(first))
        let selected: Set<UUID> = [first.id, second.id]
        XCTAssertEqual(HubNodePresentation.visibleSelection(selected, in: [first]), [first.id])
        XCTAssertTrue(HubNodePresentation.visibleSelection(selected, in: []).isEmpty)
        XCTAssertEqual(HubNodePresentation.visibleSelection(selected, in: [second, first]), selected)
    }

    @MainActor
    func testIPOverviewUsesOnlyMeasuredAddressFamiliesAndOmitsAddresses() {
        let model = NetworkHubModel()
        let v4 = HubPublicIP(address: "192.0.2.17", region: nil, asn: nil, network: nil)
        let v6 = HubPublicIP(address: "2001:db8::17", region: nil, asn: nil, network: nil)
        model.publicIPv4 = v4
        XCTAssertNil(model.measuredFamilies)
        XCTAssertNotEqual(model.addressText(for: model.publicIPv4), v4.address)
        model.ipCheckedAt = Date()
        XCTAssertEqual(model.measuredFamilies, "IPv4")
        XCTAssertEqual(model.addressText(for: model.publicIPv4), v4.address)
        XCTAssertNotEqual(model.addressText(for: model.publicIPv6), v4.address)
        model.publicIPv6 = v6
        XCTAssertEqual(model.measuredFamilies, "IPv4 · IPv6")
        model.publicIPv4 = nil
        XCTAssertEqual(model.measuredFamilies, "IPv6")
        model.publicIPv6 = nil
        XCTAssertFalse(model.measuredFamilies?.contains("IPv") ?? true)
    }

    @MainActor
    func testInvalidTimingsAreNotDisplayedAsNetworkLatency() {
        let unavailable = hubText("无可用计时", "No timing available")
        XCTAssertEqual(hubMilliseconds(.nan), unavailable)
        XCTAssertEqual(hubMilliseconds(.infinity), unavailable)
        XCTAssertEqual(hubMilliseconds(-1), unavailable)
        XCTAssertTrue(hubMilliseconds(0).contains("ms"))
        XCTAssertTrue(hubMilliseconds(15).contains("ms"))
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
