// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import SigningEngine
import XCTest
@testable import GestaltX

final class SigningArchiveTests: XCTestCase {
    func testDeveloperAndNetworkFailureMessagesAreDistinctAndRedacted() {
        let marker = "private-response-must-not-appear"
        let denied = signingDescription(ProvisioningError.apple(403, marker))
        let unavailable = signingDescription(ProvisioningError.apple(503, marker))
        XCTAssertNotEqual(denied, unavailable)
        XCTAssertFalse(denied.contains(marker))
        XCTAssertFalse(unavailable.contains(marker))
        let disconnected = signingDescription(URLError(.notConnectedToInternet))
        XCTAssertNotEqual(disconnected, denied)
        XCTAssertNotEqual(disconnected, signingDescription(URLError(.cancelled)))
        XCTAssertNotEqual(signingDescription(AppleIDError.twoFactorRejected), disconnected)
        XCTAssertNotEqual(signingDescription(SigningFailure.untrustedProfile), signingDescription(SigningFailure.expired))
        XCTAssertNotEqual(signingDescription(SigningFailure.profileMismatch), signingDescription(SigningFailure.missingCapability))
    }

    func testAppleIDErrorClassificationKeepsCodeAndStage() {
        let password = signingDescription(AppleIDError.invalidCredentials(-20101))
        let locked = signingDescription(AppleIDError.invalidCredentials(-22406))
        let local = signingDescription(AppleIDError.localValidation("udid"))
        let anisette = signingDescription(AppleIDError.anisette("rejected -45061"))
        let developer = signingDescription(AppleIDError.developer(7460, "marker"))
        let network = signingDescription(AppleIDError.http(503))
        XCTAssertNotEqual(password, locked)
        XCTAssertTrue(password.contains("-20101"), password)
        XCTAssertTrue(locked.contains("-22406"), locked)
        XCTAssertTrue(anisette.contains("-45061"), anisette)
        XCTAssertTrue(developer.contains("7460"), developer)
        XCTAssertFalse(developer.contains("marker"), developer)
        XCTAssertTrue(network.contains("503"), network)
        for text in [password, locked, local, anisette, developer, network] {
            XCTAssertFalse(text.isEmpty)
        }
        XCTAssertNotEqual(local, password)
        XCTAssertNotEqual(anisette, password)
        // Identity rejections must not read as password failures.
        for code in [-23782, -22410, -80046] {
            let identity = signingDescription(AppleIDError.anisetteIdentity(code))
            XCTAssertTrue(identity.contains(String(code)), identity)
            XCTAssertNotEqual(identity, locked)
            XCTAssertNotEqual(identity, password)
        }
    }

    func testANonCertificateDERSequenceIsRejected() {
        XCTAssertThrowsError(try SigningIdentity(archive: Data([0x30, 0x03, 0x02, 0x01, 0x01]), password: ""))
    }

    func testRejectsEscapingOrAmbiguousPaths() throws {
        for value in ["../", "/Payload/app", "Payload//x", "Payload/../file", "Payload/./app",
                      "Payload/a\\b", "Payload/file\0x", String(repeating: "a/", count: 60)] {
            XCTAssertThrowsError(try SigningArchive.validatePath(value, directory: true), value)
        }
        XCTAssertEqual(try SigningArchive.validatePath("Payload/A.app/", directory: true), "Payload/A.app")
        XCTAssertEqual(try SigningArchive.validatePath("Payload/A.app/Info.plist", directory: false), "Payload/A.app/Info.plist")
    }

    func testExactImportSizeLimitAndEmptyFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        XCTAssertThrowsError(try SigningArchive.read(file))
        let sample = Data([1, 2, 3])
        try sample.write(to: file)
        XCTAssertThrowsError(try SigningArchive.read(file, limit: 2))
        XCTAssertEqual(try SigningArchive.read(file, limit: 3), sample)
    }

    /// Generic signing errors must never surface raw English
    /// enum tokens or error domains to the user.
    func testSigningDescriptionsNeverLeakRawTokens() {
        let failures: [SigningFailure] = [
            .untrustedProfile, .invalidIdentity, .profileMismatch,
            .missingCapability, .invalidPackage, .expired,
            .duplicateBundle, .signingFailed, .readbackFailed, .noExtension,
        ]
        for failure in failures {
            let text = signingDescription(failure)
            XCTAssertFalse(text.isEmpty)
            XCTAssertNotEqual(text, failure.rawValue)
            // A camelCase raw value is an identifier token and must
            // never appear in user copy. A single lowercase word
            // (`.expired`) is ordinary English: "has expired" in a
            // full sentence is copy, not a leaked token, so for
            // those the sentence check below is the guard instead
            // of a substring ban on the word itself.
            if failure.rawValue.contains(where: { $0.isUppercase }) {
                XCTAssertFalse(text.contains(failure.rawValue), text)
            }
            XCTAssertTrue(
                text.contains(" ") || text.contains("。"),
                "Description must be a sentence, not a token: \(text)")
        }
        for error: Error in [
            ProvisioningError.configuration, ProvisioningError.device,
            ProvisioningError.certificate, ProvisioningError.bundle,
            ProvisioningError.invalidResponse, ProvisioningError.apple(401, "NOT_AUTHORIZED"),
            SigningLocalError.keychain(-25300),
            NSError(domain: "NSCocoaErrorDomain", code: 260),
        ] {
            let text = signingDescription(error)
            XCTAssertFalse(text.isEmpty)
            XCTAssertFalse(text.contains("NSCocoaErrorDomain"), text)
            XCTAssertFalse(text.contains("NOT_AUTHORIZED"), text)
            XCTAssertFalse(text.contains("configuration"), text)
        }
    }

    /// Topping up profiles merges with the saved set instead of
    /// replacing it; duplicates collapse, new entries win order.
    func testMergedProfilesKeepExistingAndDedupe() {
        let a = Data([1]), b = Data([2]), c = Data([3])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [a, b], adding: [c]),
                       [c, a, b])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [a, b], adding: [b]),
                       [b, a])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [a, b], adding: []),
                       [a, b])
        XCTAssertEqual(SigningWorker.mergedProfiles(existing: [], adding: [a, a]),
                       [a])
    }

    /// Material commits before the account record (the
    /// "signed in" marker), and either failure rolls the
    /// pair back instead of leaving half a set behind.
    func testSigningCommitOrderAndRollback() {
        var events: [String] = []
        try? SigningCommit.run(
            saveMaterial: { events.append("material") },
            saveAccount: { events.append("account") },
            rollbackMaterial: { events.append("rollback-material") },
            rollbackAccount: { events.append("rollback-account") })
        XCTAssertEqual(events, ["material", "account"])

        events = []
        XCTAssertThrowsError(try SigningCommit.run(
            saveMaterial: { events.append("material"); throw SigningLocalError.storage },
            saveAccount: { events.append("account") },
            rollbackMaterial: { events.append("rollback-material") },
            rollbackAccount: { events.append("rollback-account") }))
        XCTAssertEqual(events, ["material", "rollback-material"])

        events = []
        XCTAssertThrowsError(try SigningCommit.run(
            saveMaterial: { events.append("material") },
            saveAccount: { events.append("account"); throw SigningLocalError.storage },
            rollbackMaterial: { events.append("rollback-material") },
            rollbackAccount: { events.append("rollback-account") }))
        XCTAssertEqual(events, ["material", "account", "rollback-account", "rollback-material"])
    }

    /// Readback comparison catches any field that did not
    /// survive the round trip, and an overview error after a
    /// save is never overwritten by a success message.
    func testReadbackComparisonAndSaveOutcome() {
        let saved = SigningMaterial(archive: Data([1]), password: "pw",
                                    profiles: [Data([2])], team: nil)
        XCTAssertTrue(SigningStorage.materialMatches(saved, saved))
        var changed = saved
        changed.profiles = []
        XCTAssertFalse(SigningStorage.materialMatches(saved, changed))
        changed = saved
        changed.password = "other"
        XCTAssertFalse(SigningStorage.materialMatches(saved, changed))
        changed = saved
        changed.archive = Data([9])
        XCTAssertFalse(SigningStorage.materialMatches(saved, changed))

        let ok = signingSaveOutcome(success: "saved", overviewError: nil)
        XCTAssertTrue(ok.ok)
        XCTAssertEqual(ok.message, "saved")
        let failed = signingSaveOutcome(success: "saved", overviewError: "overview failed")
        XCTAssertFalse(failed.ok)
        XCTAssertEqual(failed.message, "overview failed")
        XCTAssertNotEqual(signingDescription(SigningLocalError.readback),
                          signingDescription(SigningLocalError.storage))
        let profileErrors = [
            signingDescription(SigningLocalError.profileTeamMismatch),
            signingDescription(SigningLocalError.profileDeviceMismatch),
            signingDescription(SigningLocalError.profileDeviceUnknown),
        ]
        XCTAssertEqual(Set(profileErrors).count, 3)
        XCTAssertTrue(profileErrors.allSatisfy { !$0.isEmpty })
    }

    /// IPA replacement stages the new package beside the old
    /// one and swaps; a failed replacement leaves the old
    /// package intact instead of deleting it first.
    func testReplaceFileKeepsOldPackageOnFailure() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let destination = dir.appendingPathComponent("input.ipa")
        let staged = dir.appendingPathComponent("staged.ipa")
        try Data([1]).write(to: destination)
        // Missing staged file: old package untouched.
        XCTAssertThrowsError(try SigningWorker.replaceFile(at: destination, with: staged))
        XCTAssertEqual(try Data(contentsOf: destination), Data([1]))
        // Successful swap replaces the contents.
        try Data([2]).write(to: staged)
        try SigningWorker.replaceFile(at: destination, with: staged)
        XCTAssertEqual(try Data(contentsOf: destination), Data([2]))
        XCTAssertFalse(fm.fileExists(atPath: staged.path))
        // No destination yet: staged file becomes it.
        let fresh = dir.appendingPathComponent("fresh.ipa")
        try Data([3]).write(to: staged)
        try SigningWorker.replaceFile(at: fresh, with: staged)
        XCTAssertEqual(try Data(contentsOf: fresh), Data([3]))
        // No incoming leftovers.
        let leftovers = try fm.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasPrefix(".incoming-") }
        XCTAssertTrue(leftovers.isEmpty, "\(leftovers)")
    }

    /// P1-02: a pending manual import (B) lives in its own
    /// area. Renewing another app (A) copies from the
    /// renewal cache into a task work directory; renewal
    /// success, failure and cancellation never touch B's
    /// file or displayed identity. A failed replacement
    /// import also keeps B.
    func testPendingImportSurvivesRenewalOfAnotherApp() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = PendingImportStore(root: root)
        let pendingB = PendingImport(bundleID: "com.example.b", version: "2.0",
                                     build: "20", importedAt: Date(timeIntervalSince1970: 100))
        let stagedB = root.appendingPathComponent("staged-b.ipa")
        try Data([0xB]).write(to: stagedB)
        try store.save(staged: stagedB, identity: pendingB)
        XCTAssertEqual(store.current(), pendingB)
        let bytesB = try Data(contentsOf: store.packageURL)

        // Renewal cache for A is a different area entirely.
        let cacheA = root.appendingPathComponent("apps/com.example.a.ipa")
        try fm.createDirectory(at: cacheA.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        try Data([0xA]).write(to: cacheA)
        XCTAssertNotEqual(store.packageURL.path, cacheA.path)

        // Simulate the renewal task lifecycle three ways:
        // copy A into a task work directory, then succeed,
        // fail, or cancel. None of them writes to pending.
        for outcome in ["success", "failure", "cancel"] {
            let work = root.appendingPathComponent("work-\(outcome)", isDirectory: true)
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            let snapshot = work.appendingPathComponent("source.ipa")
            try fm.copyItem(at: cacheA, to: snapshot)
            switch outcome {
            case "success":
                try Data([0xA, 0xA]).write(to: work.appendingPathComponent("signed.ipa"))
            case "failure":
                try? fm.removeItem(at: snapshot)
            default:
                break // cancelled before install: work dir dropped
            }
            try? fm.removeItem(at: work)
            XCTAssertEqual(store.current(), pendingB, outcome)
            XCTAssertEqual(try Data(contentsOf: store.packageURL), bytesB, outcome)
        }

        // A replacement import whose staged file is missing
        // fails and keeps B byte-for-byte.
        let pendingC = PendingImport(bundleID: "com.example.c", version: "3.0",
                                     build: "30", importedAt: Date(timeIntervalSince1970: 200))
        XCTAssertThrowsError(try store.save(
            staged: root.appendingPathComponent("missing.ipa"), identity: pendingC))
        XCTAssertEqual(store.current(), pendingB)
        XCTAssertEqual(try Data(contentsOf: store.packageURL), bytesB)

        // Clearing only happens for the installed identity.
        store.clear(ifMatches: pendingC)
        XCTAssertEqual(store.current(), pendingB)
        store.clear(ifMatches: pendingB)
        XCTAssertNil(store.current())
    }

    func testSuspensionReasonsAreDistinctAndActionable() {
        let reasons: [SignedAppSuspension] = [
            .notInstalled, .installedVersionMismatch, .installedUnverifiable,
            .cacheMissing, .cacheMismatch, .cacheSaveFailed,
        ]
        let texts = reasons.map(signingSuspensionDescription)
        XCTAssertEqual(Set(texts).count, reasons.count)
        XCTAssertTrue(texts.allSatisfy { !$0.isEmpty })
        for reason in reasons {
            XCTAssertEqual(
                signingDescription(SigningLocalError.renewalSuspended(reason)),
                signingSuspensionDescription(reason))
        }
        XCTAssertNotEqual(signingDescription(DVTInstallError.notInstalled(bundleID: "x")),
                          signingDescription(DVTInstallError.installedMismatch(bundleID: "x")))
        // Unmapped FFI failures name stage + code, never a bare
        // "unknown error" (57000011 device report).
        let rejected = signingDescription(DVTInstallError.transport(
            stage: .installOrUpgrade,
            underlying: .underlying(code: 42, subCode: 7, message: "InstallFailed")))
        XCTAssertTrue(rejected.contains("42/7"), rejected)
        XCTAssertTrue(rejected.contains("InstallFailed"), rejected)
        XCTAssertFalse(rejected.contains("未知错误"), rejected)
        XCTAssertFalse(rejected.contains("unknown error"), rejected)
    }

    /// P1-07: cache and registry commit as one unit. Copy
    /// failure, verification failure and registry failure
    /// all leave the previous cache and registry intact;
    /// only a verified staged copy replaces the cache.
    func testCacheCommitIsTransactional() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = SigningCacheStore(root: root)
        let oldRecord = SignedAppRecord(bundleID: "com.example.a", version: "1.0",
                                        build: "10", expiry: Date(), signedAt: Date())
        let newRecord = SignedAppRecord(bundleID: "com.example.a", version: "2.0",
                                        build: "20", expiry: Date(), signedAt: Date())
        var registry = [oldRecord]
        try fm.createDirectory(at: store.cacheURL(oldRecord.bundleID)
            .deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: store.cacheURL(oldRecord.bundleID))
        let source = root.appendingPathComponent("source.ipa")
        try Data([2]).write(to: source)
        let verifyNew: (URL) throws -> SigningPolicy.AppSnapshot = { _ in
            newRecord.snapshot
        }

        // Registry failure rolls the cache back.
        var commit = store.commit(
            source: source, record: newRecord, registry: [newRecord],
            verify: verifyNew,
            saveRegistry: { _ in throw SigningLocalError.storage })
        XCTAssertFalse(commit.cacheSaved)
        XCTAssertFalse(commit.registrySaved)
        XCTAssertEqual(commit.error, .registryFailed)
        XCTAssertEqual(try Data(contentsOf: store.cacheURL(oldRecord.bundleID)), Data([1]))
        XCTAssertEqual(registry, [oldRecord])

        // Verification mismatch never replaces the cache.
        commit = store.commit(
            source: source, record: newRecord, registry: [newRecord],
            verify: { _ in oldRecord.snapshot },
            saveRegistry: { registry = $0 })
        XCTAssertEqual(commit.error, .verificationFailed)
        XCTAssertEqual(try Data(contentsOf: store.cacheURL(oldRecord.bundleID)), Data([1]))
        XCTAssertEqual(registry, [oldRecord])

        // Missing source (copy failure) keeps everything.
        commit = store.commit(
            source: root.appendingPathComponent("missing.ipa"),
            record: newRecord, registry: [newRecord],
            verify: verifyNew, saveRegistry: { registry = $0 })
        XCTAssertFalse(commit.cacheSaved)
        XCTAssertEqual(try Data(contentsOf: store.cacheURL(oldRecord.bundleID)), Data([1]))
        XCTAssertEqual(registry, [oldRecord])

        // Clean commit replaces cache and registry together.
        commit = store.commit(
            source: source, record: newRecord, registry: [newRecord],
            verify: verifyNew, saveRegistry: { registry = $0 })
        XCTAssertTrue(commit.cacheSaved)
        XCTAssertTrue(commit.registrySaved)
        XCTAssertNil(commit.error)
        XCTAssertEqual(try Data(contentsOf: store.cacheURL(newRecord.bundleID)), Data([2]))
        XCTAssertEqual(registry, [newRecord])

        // No temporaries survive any path, and stale ones
        // from an interrupted commit are cleaned.
        let appsDir = store.cacheURL(newRecord.bundleID).deletingLastPathComponent()
        try Data([9]).write(to: appsDir.appendingPathComponent(".tmp-stale.ipa"))
        store.cleanupStaleTemporaries()
        let leftovers = try fm.contentsOfDirectory(atPath: appsDir.path)
            .filter { $0.hasPrefix(".") }
        XCTAssertTrue(leftovers.isEmpty, "\(leftovers)")
        XCTAssertEqual(try Data(contentsOf: store.cacheURL(newRecord.bundleID)), Data([2]))

        // Disk-full is distinguished from a generic failure,
        // and partial success wording never claims the
        // install itself failed.
        XCTAssertEqual(SigningCacheError.mapping(
            NSError(domain: NSCocoaErrorDomain,
                    code: CocoaError.fileWriteOutOfSpace.rawValue)), .outOfSpace)
        XCTAssertEqual(SigningCacheError.mapping(
            NSError(domain: NSPOSIXErrorDomain, code: 28)), .outOfSpace)
        XCTAssertEqual(SigningCacheError.mapping(
            NSError(domain: NSPOSIXErrorDomain, code: 13)), .copyFailed)
        let partial = signingCacheOutcomeSuffix(SigningCacheCommit(
            cacheSaved: false, registrySaved: false, error: .outOfSpace))
        XCTAssertFalse(partial.isEmpty)
        XCTAssertEqual(signingCacheOutcomeSuffix(SigningCacheCommit(
            cacheSaved: true, registrySaved: true, error: nil)), "")
    }

    /// Fault injection: storage preparation failing after
    /// a verified device install must come back as partial
    /// success (cache and record unsaved), never thrown as
    /// an install failure. The same holds for a missing
    /// source package, and disk-full keeps its own reason.
    func testPrepareFailureAfterVerifiedInstallIsPartialSuccess() async {
        let worker = SigningWorker()
        let bundleID = "com.example.prepare-failure-"
            + UUID().uuidString.lowercased()
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".ipa")

        let unavailable = await worker.persistVerifiedInstallCache(
            bundleID: bundleID, version: "1.0", build: "10",
            expiry: Date(), sourcePackage: source,
            prepareStorage: {
                throw NSError(domain: NSPOSIXErrorDomain, code: 13)
            })
        XCTAssertFalse(unavailable.cacheSaved)
        XCTAssertFalse(unavailable.registrySaved)
        XCTAssertEqual(unavailable.error, .storageUnavailable)
        XCTAssertFalse(signingCacheOutcomeSuffix(unavailable).isEmpty)

        let full = await worker.persistVerifiedInstallCache(
            bundleID: bundleID, version: "1.0", build: "10",
            expiry: Date(), sourcePackage: source,
            prepareStorage: {
                throw NSError(domain: NSPOSIXErrorDomain, code: 28)
            })
        XCTAssertFalse(full.cacheSaved)
        XCTAssertFalse(full.registrySaved)
        XCTAssertEqual(full.error, .outOfSpace)

        let missingSource = await worker.persistVerifiedInstallCache(
            bundleID: bundleID, version: "1.0", build: "10",
            expiry: Date(), sourcePackage: nil,
            prepareStorage: { })
        XCTAssertFalse(missingSource.cacheSaved)
        XCTAssertFalse(missingSource.registrySaved)
        XCTAssertEqual(missingSource.error, .copyFailed)
        XCTAssertFalse(signingCacheOutcomeSuffix(missingSource).isEmpty)
    }

    /// P1-06: the import UDID is part of the saved
    /// material identity, and material/records written by
    /// older builds (without the new fields) still decode.
    func testMaterialUDIDAndLegacyDecoding() throws {
        var saved = SigningMaterial(archive: Data([1]), password: "pw",
                                    profiles: [], team: nil)
        saved.deviceUDID = "01234567-89ABCDEF01234567"
        XCTAssertTrue(SigningStorage.materialMatches(saved, saved))
        var other = saved
        other.deviceUDID = "ffffffff-ffffffffffffffff"
        XCTAssertFalse(SigningStorage.materialMatches(saved, other))
        other.deviceUDID = nil
        XCTAssertFalse(SigningStorage.materialMatches(saved, other))

        // Legacy material plist without deviceUDID.
        let legacyMaterial: [String: Any] = [
            "archive": Data([1]), "password": "pw", "profiles": [Data](),
        ]
        let materialData = try PropertyListSerialization.data(
            fromPropertyList: legacyMaterial, format: .binary, options: 0)
        let decoded = try PropertyListDecoder().decode(
            SigningMaterial.self, from: materialData)
        XCTAssertNil(decoded.deviceUDID)
        XCTAssertEqual(decoded.password, "pw")

        // Legacy signed-app record without suspension fields.
        let legacyRecord: [String: Any] = [
            "bundleID": "com.example.a", "version": "1.0", "build": "10",
            "expiry": Date(timeIntervalSince1970: 1000),
            "signedAt": Date(timeIntervalSince1970: 500),
        ]
        let recordData = try PropertyListSerialization.data(
            fromPropertyList: legacyRecord, format: .binary, options: 0)
        let record = try PropertyListDecoder().decode(
            SignedAppRecord.self, from: recordData)
        XCTAssertNil(record.suspension)
        XCTAssertTrue(record.autoRenewActive)

        // Round trip keeps the new fields.
        var suspended = record
        suspended.suspension = .notInstalled
        suspended.autoRenewEnabled = false
        let roundTrip = try PropertyListDecoder().decode(
            SignedAppRecord.self,
            from: PropertyListEncoder().encode(suspended))
        XCTAssertEqual(roundTrip, suspended)
        XCTAssertFalse(roundTrip.autoRenewActive)

        // A renamed install records the installed identifier
        // as the record identity and keeps the original IPA
        // identifier for display; legacy records decode with
        // no original identifier.
        XCTAssertNil(record.renamedFrom)
        var renamed = record
        renamed.bundleID = "com.random9x.app"
        renamed.renamedFrom = "com.zhosix.glass"
        let renamedRoundTrip = try PropertyListDecoder().decode(
            SignedAppRecord.self,
            from: PropertyListEncoder().encode(renamed))
        XCTAssertEqual(renamedRoundTrip, renamed)
        XCTAssertEqual(renamedRoundTrip.bundleID, "com.random9x.app")
        XCTAssertEqual(renamedRoundTrip.renamedFrom, "com.zhosix.glass")
    }

    /// The imported-IPA failure must name both identifiers
    /// and the way out; stage tokens must never reach the
    /// user as raw log words.
    func testProfileDiagnosisAndStageCopyAreActionable() {
        let mismatch = signingDescription(SigningProfileError(
            componentID: "com.zhosix.glass",
            diagnosis: .identifierMismatch(available: ["com.random9x.app"])))
        XCTAssertTrue(mismatch.contains("com.zhosix.glass"), mismatch)
        XCTAssertTrue(mismatch.contains("com.random9x.app"), mismatch)
        let others: [SigningProfileError] = [
            SigningProfileError(componentID: "com.zhosix.glass", diagnosis: .noProfiles),
            SigningProfileError(componentID: "com.zhosix.glass",
                                diagnosis: .certificateMismatch(matching: ["com.zhosix.glass"])),
            SigningProfileError(componentID: "com.zhosix.glass",
                                diagnosis: .identifierAndCertificateMismatch(available: ["com.random9x.app"])),
            SigningProfileError(componentID: "com.zhosix.glass",
                                diagnosis: .expired(matching: ["com.zhosix.glass"])),
            SigningProfileError(componentID: "com.zhosix.glass",
                                diagnosis: .teamMismatch(teams: ["TEAMAAAAAA", "TEAMBBBBBB"])),
        ]
        let texts = others.map(signingDescription)
        XCTAssertEqual(Set(texts + [mismatch]).count, texts.count + 1)
        XCTAssertTrue(texts.allSatisfy { $0.contains("com.zhosix.glass") })
        XCTAssertNotEqual(mismatch, signingDescription(SigningFailure.profileMismatch))
        // The mismatch copy offers the in-app rename instead
        // of telling the user to rebuild the IPA elsewhere.
        XCTAssertTrue(mismatch.contains("改包名") || mismatch.contains("Rename"),
                      mismatch)

        // An extension without a profile for its renamed
        // identifier fails by name, original and renamed.
        let renameFailure = signingDescription(SigningRenameError(
            originalMainID: "com.zhosix.glass",
            renamedMainID: "com.random9x.app",
            missingComponents: [.init(
                originalID: "com.zhosix.glass.Widget",
                renamedID: "com.random9x.app.Widget")]))
        XCTAssertTrue(renameFailure.contains("com.zhosix.glass.Widget"),
                      renameFailure)
        XCTAssertTrue(renameFailure.contains("com.random9x.app.Widget"),
                      renameFailure)
        XCTAssertNotEqual(renameFailure, mismatch)

        let stages = ["Apple ID", "Apple Developer", "ZSign", "LocalDevVPN",
                      "validate", "lookupBefore", "upload", "installOrUpgrade",
                      "lookupAfter", "cleanup", "something-new"]
        let stageTexts = stages.map(signingStageDescription)
        XCTAssertTrue(stageTexts.allSatisfy { !$0.isEmpty })
        for (token, text) in zip(stages, stageTexts) where token != "Apple ID" {
            XCTAssertNotEqual(text, token)
            XCTAssertFalse(text.contains(token), text)
        }
        XCTAssertEqual(Set(stageTexts.dropLast()).count, stages.count - 1)
    }

    func testSigningMaterialDoesNotPersistInUserDefaults() throws {
        let payload = SigningMaterial(archive: Data([1]), password: "ephemeral-test-input", profiles: [], team: nil)
        XCTAssertThrowsError(try payload.identity())
        XCTAssertNil(UserDefaults.standard.string(forKey: "aurora.signing.password"))
    }
}

final class SigningVaultTests: XCTestCase {
    private func sample(_ number: UInt8) -> SigningMaterial {
        SigningMaterial(archive: Data([number]), password: UUID().uuidString, profiles: [Data([number])], team: nil)
    }

    private func exercise(_ body: (SigningVault, URL, SymmetricKey) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = SymmetricKey(size: .bits256)
        let vault = SigningVault(root: url, namespace: "tests", identify: {
            String(repeating: String($0.archive[0], radix: 16), count: 64)
        }, key: { _ in key })
        try body(vault, url, key)
    }

    func testLegacyMigrationAndFailedMigrationPreserveData() throws {
        try exercise { vault, root, key in
            let url = root.appendingPathComponent("material.bin")
            let value = sample(1)
            let bytes = try PropertyListEncoder().encode(value)
            let sealed = try XCTUnwrap(AES.GCM.seal(bytes, using: key, authenticating: Data("tests".utf8)).combined)
            let damaged = Data(sealed.dropLast())
            try damaged.write(to: url)
            XCTAssertThrowsError(try vault.inventory())
            XCTAssertEqual(try Data(contentsOf: url), damaged)
            try sealed.write(to: url)
            let id = try XCTUnwrap(vault.inventory().selected)
            XCTAssertTrue(try SigningStorage.materialMatches(vault.load(id), value))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testIndependentEntriesRollbackSelectionAndDeletion() throws {
        try exercise { vault, root, _ in
            let a = String(repeating: "1", count: 64), b = String(repeating: "2", count: 64)
            let first = sample(1), second = sample(2)
            try vault.save(first, id: a, makeDefault: true)
            XCTAssertThrowsError(try vault.save(second, id: b, makeDefault: true) { throw SigningLocalError.storage })
            XCTAssertEqual(try vault.inventory().selected, a)
            XCTAssertEqual(try vault.inventory().ids, [a])
            try vault.save(second, id: b, makeDefault: true)
            XCTAssertEqual(try vault.inventory().selected, b)
            try vault.select(a)
            try vault.save(second, id: b, makeDefault: false)
            XCTAssertThrowsError(try vault.remove(a) { throw SigningLocalError.storage })
            XCTAssertTrue(try SigningStorage.materialMatches(vault.load(a), first))
            XCTAssertEqual(try vault.inventory().selected, a)
            try Data([1]).write(to: root.appendingPathComponent("default.bin"))
            XCTAssertNil(try vault.inventory().selected)
            XCTAssertEqual(try vault.inventory().ids, [a, b])
            try vault.select(b)
            try Data([0]).write(to: root.appendingPathComponent(a + ".identity"))
            XCTAssertThrowsError(try vault.load(a))
            try vault.remove(a)
            XCTAssertEqual(try vault.inventory().ids, [b])
            XCTAssertTrue(try SigningStorage.materialMatches(vault.load(b), second))
        }
    }

    func testSwappingEncryptedEntriesOrLosingKeyDoesNotRebind() throws {
        try exercise { vault, root, _ in
            let a = String(repeating: "1", count: 64), b = String(repeating: "2", count: 64)
            try vault.save(sample(1), id: a, makeDefault: true)
            try vault.save(sample(2), id: b, makeDefault: false)
            let fileA = root.appendingPathComponent(a + ".identity")
            let fileB = root.appendingPathComponent(b + ".identity")
            let before = try Data(contentsOf: fileA)
            let locked = SigningVault(root: root, namespace: "tests", identify: { _ in a }) { create in
                XCTAssertFalse(create)
                throw SigningLocalError.storage
            }
            XCTAssertThrowsError(try locked.load(a))
            XCTAssertThrowsError(try locked.save(sample(1), id: a, makeDefault: true))
            XCTAssertEqual(try Data(contentsOf: fileA), before)
            try Data(contentsOf: fileB).write(to: fileA)
            XCTAssertThrowsError(try vault.load(a))
            XCTAssertEqual(try vault.inventory().selected, a)
            XCTAssertEqual(try vault.load(b).archive, sample(2).archive)
        }
    }

    func testConcurrentWritesRemainAuthenticated() throws {
        try exercise { vault, _, _ in
            let values = (1...8).map { sample(UInt8($0)) }
            DispatchQueue.concurrentPerform(iterations: 32) { n in
                let i = n % values.count
                let id = String(repeating: String(i + 1), count: 64)
                do {
                    try vault.save(values[i], id: id, makeDefault: true)
                } catch {
                    XCTFail("Concurrent write \(n) failed: \(error)")
                }
            }
            XCTAssertEqual(try vault.inventory().ids.count, values.count)
            for (i, value) in values.enumerated() {
                let id = String(repeating: String(i + 1), count: 64)
                XCTAssertTrue(try SigningStorage.materialMatches(vault.load(id), value))
            }
        }
    }
}

/// Batch (ZIP / multi-file) identity import: per-item
/// outcomes, path-traversal and size guards, and `.cer`
/// view-only handling. ZIP fixtures are built by hand
/// (stored entries) so the tests need no archive tool.
final class SigningBatchImportTests: XCTestCase {
    private func crc32(_ data: Data) -> UInt32 {
        let table: [UInt32] = (0...255).map { seed in
            var value = UInt32(seed)
            for _ in 0..<8 { value = value & 1 != 0 ? 0xEDB88320 ^ (value >> 1) : value >> 1 }
            return value
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }

    private func storedZip(_ entries: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        for (name, data) in entries {
            let nameBytes = Data(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(out.count)
            func u16(_ v: Int) -> Data { var x = UInt16(v).littleEndian; return Data(bytes: &x, count: 2) }
            func u32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
            out += u32(0x04034B50); out += u16(20); out += u16(0); out += u16(0)
            out += u16(0); out += u16(0); out += u32(crc)
            out += u32(UInt32(data.count)); out += u32(UInt32(data.count))
            out += u16(nameBytes.count); out += u16(0); out += nameBytes; out += data
            central += u32(0x02014B50); central += u16(20); central += u16(20)
            central += u16(0); central += u16(0); central += u16(0); central += u16(0)
            central += u32(crc); central += u32(UInt32(data.count)); central += u32(UInt32(data.count))
            central += u16(nameBytes.count); central += u16(0); central += u16(0)
            central += u16(0); central += u16(0); central += u32(0); central += u32(offset)
            central += nameBytes
        }
        func u16(_ v: Int) -> Data { var x = UInt16(v).littleEndian; return Data(bytes: &x, count: 2) }
        func u32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }
        let cdOffset = UInt32(out.count)
        out += central
        out += u32(0x06054B50); out += u16(0); out += u16(0)
        out += u16(entries.count); out += u16(entries.count)
        out += u32(UInt32(central.count)); out += u32(cdOffset); out += u16(0)
        return out
    }

    private func tempFile(_ data: Data, ext: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + "." + ext)
        try data.write(to: url)
        return url
    }

    private func outcome(_ batch: SigningIdentityBatch, _ name: String) -> SigningBatchOutcome? {
        batch.items.first { $0.name == name }?.outcome
    }

    func testZipPairImportsWithPerItemReport() throws {
        let zip = try tempFile(storedZip([
            ("cert.p12", Data([1, 2, 3])),
            ("dev.mobileprovision", Data([4, 5])),
            ("notes.txt", Data([6])),
        ]), ext: "zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        let batch = try SigningArchive.identityBatchDetailed([zip])
        XCTAssertEqual(batch.identity, Data([1, 2, 3]))
        XCTAssertEqual(batch.profiles, [Data([4, 5])])
        XCTAssertEqual(outcome(batch, "cert.p12"), .acceptedIdentity)
        XCTAssertEqual(outcome(batch, "dev.mobileprovision"), .acceptedProfile)
        XCTAssertEqual(outcome(batch, "notes.txt"), .rejected(.unsupportedType))
        // The wrapper still yields the pair despite the one
        // rejected sibling.
        let pair = try SigningArchive.identityBatch([zip])
        XCTAssertEqual(pair.0, Data([1, 2, 3]))
        XCTAssertEqual(pair.1.count, 1)
    }

    func testZipTraversalEntryRejectedOthersKept() throws {
        let zip = try tempFile(storedZip([
            ("../evil.p12", Data([9])),
            ("good.p12", Data([1])),
            ("/abs.mobileprovision", Data([2])),
        ]), ext: "zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        let batch = try SigningArchive.identityBatchDetailed([zip])
        XCTAssertEqual(outcome(batch, "../evil.p12"), .rejected(.unsafePath))
        XCTAssertEqual(outcome(batch, "/abs.mobileprovision"), .rejected(.unsafePath))
        XCTAssertEqual(batch.identity, Data([1]))
        XCTAssertTrue(batch.profiles.isEmpty)
    }

    func testZipOversizeEntryAndDuplicateIdentityRejected() throws {
        let zip = try tempFile(storedZip([
            ("big.p12", Data(count: (4 << 20) + 1)),
            ("a.p12", Data([1])),
            ("b.pfx", Data([2])),
        ]), ext: "zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        let batch = try SigningArchive.identityBatchDetailed([zip])
        XCTAssertEqual(outcome(batch, "big.p12"), .rejected(.oversize))
        XCTAssertEqual(outcome(batch, "a.p12"), .acceptedIdentity)
        XCTAssertEqual(outcome(batch, "b.pfx"), .rejected(.duplicateIdentity))
        XCTAssertEqual(batch.identity, Data([1]))
    }

    func testZipCerIsViewOnlyAndNeverIdentity() throws {
        let zip = try tempFile(storedZip([
            ("cert.cer", Data([7, 7, 7])),
            ("dev.provisionprofile", Data([3])),
        ]), ext: "zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        let batch = try SigningArchive.identityBatchDetailed([zip])
        XCTAssertNil(batch.identity)
        XCTAssertEqual(batch.certificates, [Data([7, 7, 7])])
        XCTAssertEqual(outcome(batch, "cert.cer"), .acceptedCertificate)
        XCTAssertEqual(batch.profiles.count, 1)
        // No signable identity in the batch: the strict
        // wrapper must still refuse by name.
        XCTAssertThrowsError(try SigningArchive.identityBatch([zip])) {
            XCTAssertEqual($0 as? SigningFailure, .invalidIdentity)
        }
    }

    func testMultiFileBatchReportsEachItem() throws {
        let p12 = try tempFile(Data([1]), ext: "p12")
        let cer = try tempFile(Data([2]), ext: "cer")
        let txt = try tempFile(Data([3]), ext: "txt")
        defer { for url in [p12, cer, txt] { try? FileManager.default.removeItem(at: url) } }
        let batch = try SigningArchive.identityBatchDetailed([p12, cer, txt])
        XCTAssertEqual(batch.identity, Data([1]))
        XCTAssertEqual(batch.certificates, [Data([2])])
        XCTAssertEqual(outcome(batch, p12.lastPathComponent), .acceptedIdentity)
        XCTAssertEqual(outcome(batch, cer.lastPathComponent), .acceptedCertificate)
        XCTAssertEqual(outcome(batch, txt.lastPathComponent), .rejected(.unsupportedType))
    }
}
