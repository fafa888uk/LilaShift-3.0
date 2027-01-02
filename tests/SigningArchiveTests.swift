// SPDX-License-Identifier: GPL-3.0-only
import SigningEngine
import Security
import XCTest
import ZIPFoundation
@testable import GestaltX

final class SigningArchiveTests: XCTestCase {
    func testCertificateFirstSeparatesHostExpiryFromFileReadiness() throws {
        let now = Date()
        var state = SigningOverview()
        state.hostOnlyExpiry = now.addingTimeInterval(10000)
        XCTAssertEqual(state.intakeAction(hasDraft: false, now: now), .identity)
        XCTAssertEqual(state.intakeAction(hasDraft: true, now: now), .review)
        state.usesImportedIdentity = true
        state.inactiveAccountSaved = true
        state.materialSaved = true
        state.certificateExpiry = now.addingTimeInterval(9000)
        XCTAssertEqual(state.intakeAction(hasDraft: false, now: now), .profiles)
        state.profileCount = 2
        state.latestProfileExpiry = now.addingTimeInterval(4500)
        XCTAssertEqual(state.intakeAction(hasDraft: false, now: now), .package)
        state.pendingImport = PendingImport(bundleID: "org.test.fixture", version: "1", build: "2", importedAt: now)
        XCTAssertEqual(state.intakeAction(hasDraft: false, now: now), .sign)
        XCTAssertEqual(state.intakeAction(hasDraft: true, now: now), .review)
        XCTAssertEqual(state.intakeAction(hasDraft: false, now: now.addingTimeInterval(5000)), .profiles)
        XCTAssertEqual(state.intakeAction(hasDraft: false, now: now.addingTimeInterval(9500)), .identity)
    }

    func testExplicitIdentityIsNotReplacedBySavedSignInAndDecodesLegacyMaterial() throws {
        let legacy = SigningMaterial(archive: Data([1]), password: "", profiles: [], team: nil)
        let encoded = try PropertyListEncoder().encode(legacy)
        var state = try PropertyListDecoder().decode(SigningMaterial.self, from: encoded)
        XCTAssertNil(state.importedIdentity)
        XCTAssertTrue(state.allowsAccountRefresh)
        state.importedIdentity = true
        XCTAssertFalse(SigningStorage.materialMatches(legacy, state))
        let roundtrip = try PropertyListDecoder().decode(SigningMaterial.self, from: PropertyListEncoder().encode(state))
        XCTAssertFalse(roundtrip.allowsAccountRefresh)
        XCTAssertTrue(SigningStorage.materialMatches(state, roundtrip))
        state.importedIdentity = false
        XCTAssertTrue(state.allowsAccountRefresh)
    }

    func testFileSigningRequiresBoundInputAndRejectsSelfOrUpdates() {
        let id = "org.test.sample"
        var pending = PendingImport(bundleID: id, version: "1", build: "2", importedAt: Date(), componentIDs: [id])
        XCTAssertFalse(pending.permitsFileExport(host: nil))
        pending.sourceSHA256 = String(repeating: "1", count: 64)
        XCTAssertTrue(pending.permitsFileExport(host: nil))
        XCTAssertFalse(pending.permitsFileExport(host: id))
        pending.updateSHA256 = pending.sourceSHA256
        XCTAssertFalse(pending.permitsFileExport(host: nil))
        pending.updateSHA256 = nil
        pending.componentIDs = [id, SigningPolicy.aurora]
        XCTAssertFalse(pending.permitsFileExport(host: nil))
        pending.componentIDs = [id, id]
        XCTAssertFalse(pending.permitsFileExport(host: nil))
    }

    func testProfilePickerRejectsJunkAndBoundsBatchWithoutChangingSavedIdentity() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mobileprovision")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([0x01, 0x02]).write(to: file)
        let selection = try SigningProfileSelection.read(urls: [file], existing: [], knownUDID: nil)
        XCTAssertEqual(selection.acceptedCount, 0)
        XCTAssertEqual(selection.rejected, 1)
        XCTAssertTrue(selection.merged.isEmpty)
        XCTAssertThrowsError(try SigningProfileSelection.read(urls: Array(repeating: file, count: 25), existing: [], knownUDID: nil))
    }

    private func profileBundleZip(entries: [(String, Data)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { offset, count in
                let start = Int(offset)
                let end = min(start + count, data.count)
                guard start < end else { return Data() }
                return data.subdata(in: start..<end)
            }
        }
        return url
    }

    // A certificate handout arrives as one zip: profiles next to
    // the .p12. Expansion must surface only the profile entries,
    // and invalid entries must count as rejected one by one —
    // never fail the whole bundle or swallow the batch.
    func testProfileZipExpansionKeepsOnlyProfileEntries() throws {
        let zip = try profileBundleZip(entries: [
            ("main.mobileprovision", Data([0x01, 0x02])),
            ("nested/share.provisionprofile", Data([0x03, 0x04])),
            ("cert.p12", Data([0x05, 0x06])),
            ("notes.txt", Data([0x07])),
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        let datas = try SigningProfileSelection.expandedProfileDatas(from: zip)
        XCTAssertEqual(datas, [Data([0x01, 0x02]), Data([0x03, 0x04])])
        let selection = try SigningProfileSelection.read(urls: [zip], existing: [], knownUDID: nil)
        XCTAssertEqual(selection.acceptedCount, 0)
        XCTAssertEqual(selection.rejected, 2)
        XCTAssertTrue(selection.merged.isEmpty)
    }

    func testProfileZipExpansionIsBounded() throws {
        let entries = (0..<25).map { ("p\($0).mobileprovision", Data([0x01])) }
        let zip = try profileBundleZip(entries: entries)
        defer { try? FileManager.default.removeItem(at: zip) }
        XCTAssertThrowsError(try SigningProfileSelection.expandedProfileDatas(from: zip))
    }

    func testSelectedAccountTargetKeepsAllComponentsIncludingLegacyShapes() throws {
        let main = "com.example.author"
        for parts in [["Share", "Widget", "Tunnel"], ["Share", "Widget"], ["Share", "Tunnel"], ["Share"], []] {
            let ids = [main] + parts.map { main + "." + $0 }
            let target = PendingImport(bundleID: main, version: "1", build: "2", importedAt: Date(), componentIDs: ids)
            XCTAssertEqual(try target.accountTargets(hostID: SigningPolicy.aurora), ids)
            XCTAssertThrowsError(try target.accountTargets(hostID: main))
            XCTAssertTrue(SigningWorker.hasEveryProfile(components: ids, eligiblePatterns: ids))
            XCTAssertFalse(SigningWorker.hasEveryProfile(components: ids, eligiblePatterns: Array(ids.dropLast())))
            XCTAssertTrue(SigningWorker.hasEveryProfile(components: ids, eligiblePatterns: ["com.example.*"]))
            var bad = target
            bad.componentIDs = nil
            XCTAssertThrowsError(try bad.accountTargets(hostID: nil))
            bad.componentIDs = ids + ["com.other.example"]
            XCTAssertThrowsError(try bad.accountTargets(hostID: nil))
            bad.componentIDs = ids + [main]
            XCTAssertThrowsError(try bad.accountTargets(hostID: nil))
            bad.componentIDs = ids
            bad.updateSHA256 = "restricted"
            XCTAssertThrowsError(try bad.accountTargets(hostID: nil))
        }
    }

    func testAccountDoesNotTargetHostWhenImportedSelectionBecomesIneligible() throws {
        for shape in [["Share", "Widget", "Tunnel"], ["Share", "Widget"], ["Share", "Tunnel"], ["Share"]] {
            let main = "com.example.selected"
            var selected = PendingImport(bundleID: main, version: "1", build: "1", importedAt: Date(),
                                         componentIDs: [main] + shape.map { main + "." + $0 })
            let host = SigningPolicy.aurora
            XCTAssertEqual(try PendingImport.profileRequest(selected, preferImport: true, stale: false, hostID: host), selected)
            XCTAssertNil(try PendingImport.profileRequest(selected, preferImport: false, stale: false, hostID: host))
            XCTAssertThrowsError(try PendingImport.profileRequest(selected, preferImport: true, stale: true, hostID: host))
            selected.componentIDs = nil
            XCTAssertThrowsError(try PendingImport.profileRequest(selected, preferImport: true, stale: false, hostID: host))
        }
        XCTAssertNil(try PendingImport.profileRequest(nil, preferImport: true, stale: false, hostID: SigningPolicy.aurora))
        XCTAssertThrowsError(try PendingImport.profileRequest(nil, preferImport: false, stale: true, hostID: nil))
    }

    func testReassignedInstallationRolesAreForDisplayNotSelfRenewal() throws {
        let host = "org.demo.reassigned"
        typealias Role = InstalledGroupPlan.Peer
        for roles: [Role] in [[.share], [.share, .widget], [.share, .tunnel], [.widget, .tunnel, .share]] {
            let entries = roles.enumerated().map { ($0.element.rawValue, host + ".part\($0.offset)") }
            let layout = try XCTUnwrap(SigningInstalledLayout(host: host, components: entries))
            var overview = SigningOverview()
            overview.installedLayout = layout
            overview.installedIDs = Set([host] + entries.map { $0.1 })
            XCTAssertEqual(overview.displayVariant, roles.contains(.tunnel) ? .full : .free)
            XCTAssertEqual(overview.displaysWidgets, roles.contains(.widget))
            XCTAssertNil(overview.variant)
            XCTAssertTrue(overview.renewalIDs.isEmpty)
            XCTAssertNil(SigningInstalledLayout(host: host, components: entries + [(Role.share.rawValue, host + ".extra")]))
            XCTAssertNil(SigningInstalledLayout(host: host, components: entries + [("unexpected", host + ".unknown")]))
        }
        XCTAssertNil(SigningInstalledLayout(host: host, components: [(Role.share.rawValue, "another.share")]))
        XCTAssertNil(SigningInstalledLayout(host: host, components: [(Role.tunnel.rawValue, host + ".only")]))
    }

    func testHostOnlyExpiryCannotAuthorizeRenewal() {
        var overview = SigningOverview()
        let initial = overview.expiryHeadline
        overview.certificateExpiry = .distantFuture
        XCTAssertEqual(overview.expiryHeadline, initial)
        overview.hostOnlyExpiry = Date().addingTimeInterval(86400)
        XCTAssertNotEqual(overview.expiryHeadline, initial)
        XCTAssertNil(overview.installed)
        XCTAssertTrue(overview.renewalIDs.isEmpty)
    }

    func testImportDoesNotDiagnoseStorageMetadataOrDamagedZipAsProtection() {
        let issues: [SigningPackageIssue] = [.zip, .unsafePath, .collision, .payload, .checksum, .executable,
                                           .protectedCode("test.app"), .protectedLibrary("Library.dylib"),
                                           .protectedComponents(["PlugIns/Share.appex"]),
                                           .bundleID, .version, .build, .componentCount]
        XCTAssertEqual(Set(issues.map { signingDescription($0) }).count, issues.count)
        for issue in issues {
            XCTAssertTrue(SigningImportStepError.isClassified(issue))
            XCTAssertFalse(issue.next.isEmpty)
        }
        XCTAssertNotEqual(signingDescription(SigningLocalError.invalidArchive),
                          SigningPackageIssue.protectedCode("test.app").message)
        // Protection verdicts name the component they blame.
        XCTAssertTrue(SigningPackageIssue.protectedComponents(["PlugIns/Share.appex"]).message
            .contains("PlugIns/Share.appex"))
        XCTAssertTrue(SigningPackageIssue.protectedLibrary("Library.dylib").message
            .contains("Library.dylib"))
    }

    func testSigningAccountReadFailureIsNeverAnAbsentRollbackRecord() throws {
        XCTAssertNil(try SigningStorage.decodeAccount(status: errSecItemNotFound, bytes: nil))
        XCTAssertThrowsError(try SigningStorage.decodeAccount(status: errSecInteractionNotAllowed, bytes: nil))
        XCTAssertThrowsError(try SigningStorage.decodeAccount(status: errSecAuthFailed, bytes: Data()))
        XCTAssertThrowsError(try SigningStorage.decodeAccount(status: errSecSuccess, bytes: nil))
        XCTAssertThrowsError(try SigningStorage.decodeAccount(status: errSecSuccess, bytes: Data("corrupt".utf8)))
    }

    func testPreflightUsesCompleteValidatedInventoryIncludingLastExtension() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let host = dir.appendingPathComponent("Host.app", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        func component(_ folder: URL, id: String) throws {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "fixture",
                        "CFBundleShortVersionString": "fixture", "CFBundleVersion": "test"]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            try data.write(to: folder.appendingPathComponent("Info.plist"))
            try Data("inventory-only".utf8).write(to: folder.appendingPathComponent("fixture"))
        }
        let mainID = "fixture.host"
        try component(host, id: mainID)
        let entries = (0..<16).map { "child\($0)" }
        let plugins = host.appendingPathComponent("PlugIns", isDirectory: true)
        for entry in entries.reversed() {
            try component(plugins.appendingPathComponent(entry + ".appex", isDirectory: true),
                          id: mainID + "." + entry)
        }
        let actual = try BundleSigner.componentIdentifiers(in: host)
        XCTAssertEqual(actual, [mainID] + entries.map { mainID + "." + $0 }.sorted())
        XCTAssertNil(try BundleSigner.installedComponentIDs(in: host))
        let extra = plugins.appendingPathComponent("Other.appex", isDirectory: true)
        try component(extra, id: "other.host.child")
        XCTAssertThrowsError(try BundleSigner.componentIdentifiers(in: host))
        try component(extra, id: mainID + "." + entries[0])
        XCTAssertThrowsError(try BundleSigner.componentIdentifiers(in: host))
        try fm.removeItem(at: extra.appendingPathComponent("Info.plist"))
        XCTAssertThrowsError(try BundleSigner.componentIdentifiers(in: host))
    }

    func testProfileGuidanceDistinguishesEveryComponentFailureFromADeviceCheck() throws {
        typealias Status = SigningComponentCheck.Status
        let blockers: [Status] = [.wrongDevice, .unmapped, .missing, .wrongCertificate, .expired, .wrongTeam,
                                  .wrongIdentifier, .wrongIdentifierAndCertificate]
        XCTAssertTrue(blockers.allSatisfy { $0.blocks })
        let steps = try (blockers + [.deviceUnknown]).map { try XCTUnwrap($0.nextStep) }
        XCTAssertEqual(Set(steps).count, blockers.count + 1)
        XCTAssertTrue(steps.allSatisfy { !$0.isEmpty })
        XCTAssertTrue(Status.wrongDevice.nextStep?.contains("UDID") == true)
        XCTAssertFalse(Status.deviceUnknown.blocks)
        XCTAssertNil(Status.matched.nextStep)
    }

    func testFirstComponentRecoveryMatchesTheActualProfileAndCertificate() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        typealias Status = SigningComponentCheck.Status
        func profile(_ id: String, cert: Bool) -> SigningComponentCheck.Profile {
            .init(facts: .init(identifier: id, expiration: now.addingTimeInterval(100), containsCertificate: cert),
                  deviceCovered: true)
        }
        let pairs: [([SigningComponentCheck.Profile], Status)] = [
            ([], .missing),
            ([profile("unrelated.bundle", cert: true)], .wrongIdentifier),
            ([profile("fixture.app", cert: false)], .wrongCertificate),
            ([profile("unrelated.bundle", cert: false)], .wrongIdentifierAndCertificate),
            ([profile("fixture.app", cert: true)], .matched)
        ]
        for roles in [["share", "vpn", "widget"], ["share", "widget"], ["share", "vpn"], ["share"], []] {
            let ids = ["fixture.app"] + roles.map { "fixture.app." + $0 }
            let pending = PendingImport(bundleID: ids[0], version: "test", build: "fixture",
                                        importedAt: now, componentIDs: ids)
            for (profiles, expected) in pairs {
                let checks = SigningComponentCheck.evaluate(pending, renameTo: nil, profiles: profiles, now: now)
                XCTAssertEqual(checks.map(\.id), ids)
                XCTAssertEqual(checks.first?.status, expected)
                XCTAssertEqual(checks.first?.target, ids[0])
                XCTAssertEqual(checks.first?.status.blocks, expected != .matched)
            }
        }
    }

    func testComponentPreflightExplicitProfileLeavesExtensionsUncovered() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func profile(_ id: String, device: Bool? = true, cert: Bool = true, expires: TimeInterval = 60) -> SigningComponentCheck.Profile {
            .init(facts: .init(identifier: id, expiration: now.addingTimeInterval(expires), containsCertificate: cert),
                  deviceCovered: device)
        }
        for suffixes in [[".share", ".widget", ".vpn"], [".share", ".widget"], [".share", ".vpn"], [".share"]] {
            let ids = ["fixture.app"] + suffixes.map { "fixture.app" + $0 }
            let pending = PendingImport(bundleID: ids[0], version: "1", build: "1", importedAt: now, componentIDs: ids)
            var value = SigningOverview()
            value.pendingImport = pending
            value.certificateExpiry = now.addingTimeInterval(60)
            value.profileCount = 1
            value.pendingRenameCandidates = ["fixture.first", "fixture.second"]
            value.pendingProfileChecks = [profile("fixture.first")]
            // An explicit profile bound to the renamed main
            // identifier covers the main app only: no extension
            // has a profile of its own, and the system would
            // refuse a package that kept them, so every
            // extension row blocks on its identifier and the
            // install stays blocked (the strip path is the
            // way out, not a silent pass).
            XCTAssertNotNil(value.manualInstallBlocker(for: pending, renameTarget: "fixture.first", now: now))
            let singleChecks = value.componentChecks(for: pending, renameTarget: "fixture.first", now: now)
            XCTAssertEqual(singleChecks.first?.status, .matched)
            XCTAssertTrue(singleChecks.dropFirst().allSatisfy { $0.status == .wrongIdentifier })
            let second = [profile("fixture.first"), profile("fixture.second")] + suffixes.map { profile("fixture.second" + $0) }
            // fixture.second carries per-extension profiles and
            // now signs the whole package cleanly, while
            // fixture.first leaves every extension uncovered —
            // prioritising puts the fully covered candidate
            // first.
            XCTAssertEqual(SigningComponentCheck.prioritize(value.pendingRenameCandidates, pending: pending,
                                                           profiles: second, now: now).first, "fixture.second")
            value.pendingProfileChecks = second
            XCTAssertNil(value.manualInstallBlocker(for: pending, renameTarget: "fixture.second", now: now))
            XCTAssertEqual(value.componentChecks(for: pending, renameTarget: "fixture.second", now: now).count, ids.count)
            for (bad, status) in [(profile("fixture.first.*", device: false), SigningComponentCheck.Status.wrongDevice),
                                  (profile("fixture.first.*", cert: false), .wrongCertificate),
                                  (profile("fixture.first.*", expires: 0), .expired)] {
                value.pendingProfileChecks = [profile("fixture.first"), bad]
                let checks = value.componentChecks(for: pending, renameTarget: "fixture.first", now: now)
                XCTAssertEqual(checks.last?.status, status)
                XCTAssertNotNil(value.manualInstallBlocker(for: pending, renameTarget: "fixture.first", now: now))
            }
            value.pendingProfileChecks = [profile("fixture.app"), profile("fixture.app.*", device: nil)]
            XCTAssertEqual(value.componentChecks(for: pending, renameTarget: nil, now: now).last?.status, .deviceUnknown)
            value.appleIDUsername = "fixture"
            XCTAssertTrue(value.componentChecks(for: pending, renameTarget: nil, now: now).isEmpty)
        }
    }

    // The rename pre-flight with a single-identifier profile
    // (the random-ID shape): renaming the main app does not
    // extend the profile's reach — it covers the renamed main
    // identifier only, so every kept extension blocks on its
    // own identifier. (An earlier mirror lent the extensions
    // the main row's verdict; the packages it waved through
    // were refused by the system at install time.)
    func testRenamePreflightExplicitProfileCoversMainOnly() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func profile(_ id: String) -> SigningComponentCheck.Profile {
            .init(facts: .init(identifier: id, expiration: now.addingTimeInterval(60),
                               containsCertificate: true),
                  deviceCovered: true)
        }
        let ids = ["com.example.store", "com.example.store.share", "com.example.store.widget"]
        let pending = PendingImport(bundleID: ids[0], version: "1", build: "1",
                                    importedAt: now, componentIDs: ids)
        let candidate = "app.random1234.target5678"
        let checks = SigningComponentCheck.evaluate(
            pending, renameTo: candidate, profiles: [profile(candidate)], now: now)
        XCTAssertEqual(checks.first?.status, .matched)
        XCTAssertTrue(checks.dropFirst().allSatisfy { $0.status == .wrongIdentifier })
        // Each row keeps its own verdict: an anchor that does
        // not cover this device fails the main row on the
        // device, while the extensions still fail on their
        // identifiers — never a silent pass, never a borrowed
        // verdict.
        let uncovered = SigningComponentCheck.evaluate(
            pending, renameTo: candidate,
            profiles: [.init(facts: .init(identifier: candidate,
                                          expiration: now.addingTimeInterval(60),
                                          containsCertificate: true),
                             deviceCovered: false)], now: now)
        XCTAssertEqual(uncovered.first?.status, .wrongDevice)
        XCTAssertTrue(uncovered.dropFirst().allSatisfy { $0.status == .wrongIdentifier })
        // An extension with its own covering profile that is
        // expired or lacks the certificate is broken material
        // for that component and keeps its own verdict; an
        // extension with no covering profile at all blocks on
        // its identifier.
        let expiredCover = SigningComponentCheck.evaluate(
            pending, renameTo: candidate,
            profiles: [profile(candidate),
                       .init(facts: .init(identifier: candidate + ".share",
                                          expiration: now.addingTimeInterval(-60),
                                          containsCertificate: true),
                             deviceCovered: true)], now: now)
        XCTAssertEqual(expiredCover.first(where: { $0.target == candidate + ".share" })?.status, .expired)
        XCTAssertEqual(expiredCover.first(where: { $0.target == candidate + ".widget" })?.status, .wrongIdentifier)
        // A wildcard profile covering the renamed subtree
        // also leaves nothing blocked.
        let covered = SigningComponentCheck.evaluate(
            pending, renameTo: candidate,
            profiles: [profile(candidate), profile(candidate + ".*")], now: now)
        XCTAssertTrue(covered.allSatisfy { !$0.status.blocks })
        // No extensions: nothing to block.
        let solo = PendingImport(bundleID: ids[0], version: "1", build: "1",
                                 importedAt: now, componentIDs: [ids[0]])
        let soloChecks = SigningComponentCheck.evaluate(
            solo, renameTo: candidate, profiles: [profile(candidate)], now: now)
        XCTAssertTrue(soloChecks.allSatisfy { $0.status == .matched })
    }

    // The on-device strip case: a single-ID profile and a
    // package it cannot cover. With rename confirmed, the main
    // app matches and every extension is strippable. With
    // rename unconfirmed, the main app itself evaluates
    // .wrongIdentifier under the original identifier and the
    // strip path closes — the closure must name that guard
    // (the main app's own status), not stay silent.
    func testStripClosureNamesTheMainIdentifierGuard() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func profile(_ id: String) -> SigningComponentCheck.Profile {
            .init(facts: .init(identifier: id, expiration: now.addingTimeInterval(60),
                               containsCertificate: true),
                  deviceCovered: true)
        }
        let ids = ["com.example.store", "com.example.store.share", "com.example.store.widget"]
        let pending = PendingImport(bundleID: ids[0], version: "1", build: "1",
                                    importedAt: now, componentIDs: ids)
        let bound = "app.random1234.target5678"

        let unrenamed = SigningComponentCheck.evaluate(
            pending, renameTo: nil, profiles: [profile(bound)], now: now)
        XCTAssertEqual(unrenamed.first?.status, .wrongIdentifier)
        XCTAssertTrue(unrenamed.dropFirst().allSatisfy { $0.status == .wrongIdentifier })
        XCTAssertTrue(SigningComponentCheck.strippableComponents(
            checks: unrenamed, pending: pending, extensionPoints: nil).isEmpty)
        XCTAssertEqual(SigningComponentCheck.stripClosure(
            checks: unrenamed, pending: pending, extensionPoints: nil),
            .mainNotSignable(.wrongIdentifier))

        // Renamed, the single explicit profile covers the
        // main app only: every extension blocks on its
        // identifier, and identifier-side blockers are
        // exactly what the strip path exists for — the full
        // strippable set is offered and, the path being open,
        // there is no closure to explain.
        let renamed = SigningComponentCheck.evaluate(
            pending, renameTo: bound, profiles: [profile(bound)], now: now)
        XCTAssertEqual(renamed.first?.status, .matched)
        XCTAssertTrue(renamed.dropFirst().allSatisfy { $0.status == .wrongIdentifier })
        XCTAssertEqual(SigningComponentCheck.strippableComponents(
            checks: renamed, pending: pending, extensionPoints: nil), [ids[1], ids[2]])
        XCTAssertNil(SigningComponentCheck.stripClosure(
            checks: renamed, pending: pending, extensionPoints: nil))
    }

    func testStripClosureNamesMaterialAndTunnelBlockers() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ids = ["fixture.app", "fixture.app.share", "fixture.app.vpn"]
        let pending = PendingImport(bundleID: ids[0], version: "1", build: "1",
                                    importedAt: now, componentIDs: ids)
        typealias Check = SigningComponentCheck
        let teamBlocked = [
            Check(id: ids[0], target: ids[0], status: .matched),
            Check(id: ids[1], target: ids[1], status: .wrongTeam),
            Check(id: ids[2], target: ids[2], status: .wrongIdentifier),
        ]
        XCTAssertTrue(Check.strippableComponents(
            checks: teamBlocked, pending: pending, extensionPoints: nil).isEmpty)
        XCTAssertEqual(Check.stripClosure(
            checks: teamBlocked, pending: pending, extensionPoints: nil),
            .unstrippableBlocker(id: ids[1], status: .wrongTeam))

        let tunnelBlocked = [
            Check(id: ids[0], target: ids[0], status: .matched),
            Check(id: ids[1], target: ids[1], status: .wrongIdentifier),
            Check(id: ids[2], target: ids[2], status: .wrongIdentifier),
        ]
        let points = [ids[2]: "com.apple.networkextension.packet-tunnel"]
        XCTAssertTrue(Check.strippableComponents(
            checks: tunnelBlocked, pending: pending, extensionPoints: points).isEmpty)
        XCTAssertEqual(Check.stripClosure(
            checks: tunnelBlocked, pending: pending, extensionPoints: points),
            .tunnelBlocker(id: ids[2]))

        // Nothing blocking: no closure to explain.
        let clear = [
            Check(id: ids[0], target: ids[0], status: .matched),
            Check(id: ids[1], target: ids[1], status: .matched),
            Check(id: ids[2], target: ids[2], status: .deviceUnknown),
        ]
        XCTAssertNil(Check.stripClosure(
            checks: clear, pending: pending, extensionPoints: nil))
    }

    func testWildcardSigningPatternRecognition() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func profile(_ id: String, expires: TimeInterval = 60,
                     cert: Bool = true) -> SigningComponentCheck.Profile {
            .init(facts: .init(identifier: id, expiration: now.addingTimeInterval(expires),
                               containsCertificate: cert),
                  deviceCovered: true)
        }
        let ids = ["fixture.app", "fixture.app.share"]
        let pending = PendingImport(bundleID: ids[0], version: "1", build: "1",
                                    importedAt: now, componentIDs: ids)
        var overview = SigningOverview()
        overview.pendingImport = pending

        // A `.*` pattern covers the identifiers below its
        // prefix (fixture.* covers fixture.app), not the
        // prefix itself — SigningPolicy.matches semantics.
        overview.pendingProfileChecks = [profile("fixture.*")]
        XCTAssertEqual(overview.wildcardSigningPattern(for: pending, now: now), "fixture.*")
        overview.pendingProfileChecks = [profile("*")]
        XCTAssertEqual(overview.wildcardSigningPattern(for: pending, now: now), "*")
        // An explicit profile is the rename path, never the
        // wildcard path — even when it matches as-is.
        overview.pendingProfileChecks = [profile("fixture.app")]
        XCTAssertNil(overview.wildcardSigningPattern(for: pending, now: now))
        // A wildcard for another subtree does not cover.
        overview.pendingProfileChecks = [profile("fixture.other.*")]
        XCTAssertNil(overview.wildcardSigningPattern(for: pending, now: now))
        // Expired or certificate-less wildcards are not usable.
        overview.pendingProfileChecks = [profile("fixture.*", expires: -1)]
        XCTAssertNil(overview.wildcardSigningPattern(for: pending, now: now))
        overview.pendingProfileChecks = [profile("fixture.*", cert: false)]
        XCTAssertNil(overview.wildcardSigningPattern(for: pending, now: now))
    }

    func testSigningPreflightKeepsTeamDeviceAndMemoryWithTheChosenProfile() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func profile(_ id: String, after: TimeInterval = 120, team: String = "A", device: Bool? = true,
                     memory: Bool = false, certificate: Bool = true) -> SigningComponentCheck.Profile {
            .init(facts: .init(identifier: id, expiration: now.addingTimeInterval(after),
                               containsCertificate: certificate), deviceCovered: device, team: team,
                  grantsIncreasedMemory: memory)
        }

        for suffixes in [[".share", ".widget", ".vpn"], [".share", ".widget"], [".share", ".vpn"], [".share"]] {
            let ids = ["fixture.app"] + suffixes.map { "fixture.app" + $0 }
            let pending = PendingImport(bundleID: ids[0], version: "1", build: "1", importedAt: now, componentIDs: ids)
            var overview = SigningOverview()
            overview.pendingImport = pending
            overview.certificateExpiry = now.addingTimeInterval(600)
            overview.profileCount = 6
            overview.pendingRenameCandidates = ["fixture.one", "fixture.two"]
            let options = [profile("fixture.one", after: 90, memory: true),
                           profile("fixture.one", after: 150),
                           profile("fixture.one", after: 550, memory: true, certificate: false),
                           profile("fixture.one.*"),
                           profile("fixture.two", after: 240, memory: true),
                           profile("fixture.two.*", after: 240)]
            overview.pendingProfileChecks = options
            XCTAssertEqual(overview.pendingMemoryGrant(for: pending, renameTarget: "fixture.one", now: now), false)
            XCTAssertEqual(overview.pendingMemoryGrant(for: pending, renameTarget: "fixture.two", now: now), true)
            XCTAssertNil(overview.pendingMemoryGrant(for: pending, renameTarget: nil, now: now))
            XCTAssertNil(overview.pendingMemoryGrant(for: pending, renameTarget: "fixture.stale", now: now))
            XCTAssertNil(overview.manualInstallBlocker(for: pending, renameTarget: "fixture.one", now: now))
            XCTAssertNotNil(overview.manualInstallBlocker(for: pending, renameTarget: "fixture.one",
                                                         requiresIncreasedMemory: true, now: now))
            XCTAssertNil(overview.manualInstallBlocker(for: pending, renameTarget: "fixture.two",
                                                      requiresIncreasedMemory: true, now: now))
            for (extra, status) in [
                (profile("fixture.one.share", after: 210, team: "B"), SigningComponentCheck.Status.wrongTeam),
                (profile("fixture.one.share", after: 210, device: false), .wrongDevice),
                (profile("fixture.one.share", after: 210, device: nil), .deviceUnknown),
                (profile("fixture.one.share", after: 80, device: false), .matched)
            ] {
                overview.pendingProfileChecks = options + [extra]
                let rows = overview.componentChecks(for: pending, renameTarget: "fixture.one", now: now)
                XCTAssertEqual(rows.first(where: { $0.target == "fixture.one.share" })?.status, status)
                XCTAssertEqual(overview.manualInstallBlocker(for: pending, renameTarget: "fixture.one", now: now) != nil,
                               status.blocks)
            }
            var legacy = pending
            legacy.componentIDs = nil
            overview.pendingImport = legacy
            XCTAssertNil(overview.pendingMemoryGrant(for: pending, renameTarget: "fixture.one", now: now))
            XCTAssertTrue(overview.componentChecks(for: legacy, renameTarget: "fixture.one", now: now).isEmpty)
            XCTAssertEqual(overview.pendingMemoryGrant(for: legacy, renameTarget: "fixture.one", now: now), false)
            overview.appleIDUsername = "fixture"
            XCTAssertNil(overview.pendingMemoryGrant(for: legacy, renameTarget: "fixture.one", now: now))
            var update = legacy
            update.bundleID = SigningPolicy.aurora
            overview.pendingImport = update
            overview.appleIDUsername = nil
            XCTAssertNil(overview.pendingMemoryGrant(for: update, renameTarget: "fixture.two", now: now))
        }
    }

    func testPendingComponentInventoryLegacyAndOTAStayDistinct() throws {
        let pending = PendingImport(bundleID: "fixture.app", version: "1", build: "1", importedAt: Date())
        let bytes = try PropertyListEncoder().encode(pending)
        let old = try PropertyListDecoder().decode(PendingImport.self, from: bytes)
        XCTAssertNil(old.componentIDs)
        let ota = PendingImport(bundleID: SigningPolicy.aurora, version: "1", build: "1", importedAt: Date(),
                                componentIDs: Array(SigningPolicy.requiredIDs))
        var overview = SigningOverview()
        overview.pendingImport = ota
        overview.pendingProfileChecks = []
        XCTAssertTrue(overview.componentChecks(for: ota, renameTarget: nil).isEmpty)
        XCTAssertNotNil(overview.manualInstallBlocker(for: ota, renameTarget: "fixture.app"))
    }

    func testInstallPreflightRequiresFileRegardlessOfPeerMetadata() throws {
        let store = DVTPairingStore(servicePrefix: "test.signing.\(UUID().uuidString)")
        defer { try? store.deleteAll() }

        // A manually imported file can exist without a peer description.
        try store.savePairingFile(DVTSecureBytes([1, 2, 3]))
        XCTAssertNoThrow(try SigningWorker.requireInstallPairing(store))

        try store.savePeerDevice(.init(udid: "device", model: "iPhone", name: "Test", accountID: "account"))
        try store.deletePairingFile()
        XCTAssertThrowsError(try SigningWorker.requireInstallPairing(store)) { error in
            XCTAssertEqual(error as? DVTError, .noPairingRecord)
        }
    }

    func testRenewalUsesActualComponentsWithoutDowngradingOTAShape() {
        let base: Set<String> = [SigningPolicy.aurora, SigningPolicy.shareID]
        for variant in [SigningPolicy.BuildVariant.full, .free] {
            for hasWidgets in [false, true] {
                var actual = base
                if hasWidgets { actual.insert(SigningPolicy.widgetsID) }
                if variant == .full { actual.insert(SigningPolicy.tunnelID) }
                var overview = SigningOverview()
                overview.variant = SigningPolicy.variant(componentIDs: actual)
                overview.installedIDs = actual
                XCTAssertEqual(overview.variant, variant)
                XCTAssertEqual(overview.renewalIDs, actual)
                XCTAssertEqual(OTAPackageVariant.installed(componentIDs: actual) != nil, hasWidgets)
            }
        }
        var unknown = SigningOverview()
        unknown.installedIDs = [SigningPolicy.aurora]
        XCTAssertTrue(unknown.renewalIDs.isEmpty)
    }

    func testManualPreflightRequiresTheSameImportAndExplicitEligibleTarget() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingImport(bundleID: "example.app", version: "1", build: "7", importedAt: now)
        var overview = SigningOverview()
        overview.pendingImport = pending
        overview.certificateExpiry = now.addingTimeInterval(600)
        overview.profileCount = 2
        overview.pendingDiagnosis = .identifierMismatch(available: ["example.second"])
        overview.pendingRenameCandidates = ["example.second"]
        XCTAssertNotNil(overview.manualInstallBlocker(for: pending, renameTarget: nil, now: now))
        XCTAssertNotNil(overview.manualInstallBlocker(for: pending, renameTarget: "example.other", now: now))
        XCTAssertNil(overview.manualInstallBlocker(for: pending, renameTarget: "example.second", now: now))
        var replacement = pending
        replacement.importedAt = now.addingTimeInterval(1)
        overview.pendingImport = replacement
        XCTAssertNotNil(overview.manualInstallBlocker(for: pending, renameTarget: "example.second", now: now))
        overview.pendingRenameCandidates = []
        overview.pendingDiagnosis = nil
        XCTAssertNotNil(overview.manualInstallBlocker(for: replacement, renameTarget: "example.second", now: now))
        XCTAssertNil(overview.manualInstallBlocker(for: replacement, renameTarget: nil, now: now))
    }

    func testManualPreflightDistinguishesMissingExpiredAndRefreshableMaterial() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingImport(bundleID: "example.app", version: "1", build: "7", importedAt: now)
        var overview = SigningOverview()
        overview.pendingImport = pending
        func blocker() -> String? {
            overview.manualInstallBlocker(for: pending, renameTarget: nil, now: now)
        }
        XCTAssertNotNil(blocker())
        overview.certificateExpiry = now.addingTimeInterval(1)
        XCTAssertNotNil(blocker())
        overview.appleIDUsername = "fixture"
        XCTAssertNil(blocker())
        overview.certificateExpiry = now
        XCTAssertNotNil(blocker())
        overview.certificateExpiry = now.addingTimeInterval(1)
        overview.appleIDUsername = nil
        overview.profileCount = 2
        overview.earliestProfileExpiry = now.addingTimeInterval(-10)
        XCTAssertNil(blocker(), "Another expired profile alone does not rule out a match")
        overview.profileUnreadableCount = 1
        XCTAssertNotNil(blocker())
        overview.profileUnreadableCount = 0
        overview.certificateUnreadable = true
        XCTAssertNotNil(blocker())
    }

    func testPendingUpdateBindingAndLegacyRecords() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let legacy: [String: Any] = ["bundleID": SigningPolicy.aurora, "version": "1",
                                     "build": "7", "importedAt": now]
        let data = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
        let pending = try PropertyListDecoder().decode(PendingImport.self, from: data)
        XCTAssertTrue(pending.isLilaShiftUpdate)
        XCTAssertNil(pending.updateSHA256)
        var overview = SigningOverview()
        overview.pendingImport = pending
        overview.certificateExpiry = now.addingTimeInterval(600)
        overview.profileCount = 1
        XCTAssertNotNil(overview.manualInstallBlocker(for: pending, renameTarget: nil, now: now))
        var verified = pending
        verified.updateSHA256 = String(repeating: "a", count: 64)
        XCTAssertNotEqual(verified, pending)
        let saved = try PropertyListEncoder().encode(verified)
        XCTAssertEqual(try PropertyListDecoder().decode(PendingImport.self, from: saved), verified)
        overview.pendingImport = verified
        XCTAssertNil(overview.manualInstallBlocker(for: verified, renameTarget: nil, now: now))
        overview.pendingRenameCandidates = ["example.wrong"]
        XCTAssertNotNil(overview.manualInstallBlocker(for: verified, renameTarget: "example.wrong", now: now))
    }

    func testPairingStatusDistinguishesUnknownMissingAndStored() {
        var overview = SigningOverview()
        let unknown = overview.installChannelStatus
        overview.installPairingRecordPresent = false
        let missing = overview.installChannelStatus
        overview.installPairingRecordPresent = true
        XCTAssertEqual(Set([unknown, missing, overview.installChannelStatus]).count, 3)
    }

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

    /// Unclassified errors in the generic fallback now carry
    /// their domain and code (a bare code could not be told
    /// apart from any other failure), and an import-step error
    /// additionally names the step that stopped. Classified
    /// errors keep their dedicated copy and are never wrapped.
    func testUnclassifiedAndImportStepDescriptionsCarryDomainAndCode() {
        let generic = signingDescription(NSError(domain: "NSCocoaErrorDomain", code: 260))
        XCTAssertTrue(generic.contains("NSCocoaErrorDomain"), generic)
        XCTAssertTrue(generic.contains("260"), generic)
        let step = signingDescription(SigningImportStepError(
            stepChinese: "提交待导入区", stepEnglish: "commit pending import",
            underlying: NSError(domain: NSPOSIXErrorDomain, code: 1)))
        XCTAssertTrue(step.contains("NSPOSIXErrorDomain"), step)
        XCTAssertTrue(step.contains("1"), step)
        XCTAssertNotEqual(step, generic)
        // Classified errors pass the step wrapper untouched.
        XCTAssertThrowsError(try SigningImportStepError.run(chinese: "x", english: "x") {
            throw SigningLocalError.useRenewal
        }) { error in
            XCTAssertTrue(error is SigningLocalError, "\(error)")
        }
        XCTAssertThrowsError(try SigningImportStepError.run(chinese: "解压更新包", english: "extract package") {
            throw NSError(domain: NSPOSIXErrorDomain, code: 1)
        }) { error in
            let wrapped = error as? SigningImportStepError
            XCTAssertNotNil(wrapped)
            XCTAssertEqual(wrapped?.underlying.domain, NSPOSIXErrorDomain)
            XCTAssertEqual(wrapped?.underlying.code, 1)
        }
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

    /// The import budget must fit a large legitimate package:
    /// the old per-entry ceiling (512 MiB uncompressed) rejected
    /// real 600 MB-class IPAs whose largest single entry passes
    /// it, and the routed inbox must not re-impose a smaller cap
    /// on a package the signing centre would accept.
    func testImportSizeBudgetFitsLargePackages() {
        XCTAssertEqual(SigningArchive.maxIPAFileBytes, 2 << 30)
        XCTAssertGreaterThanOrEqual(SigningArchive.maxIPAEntryBytes, 2 << 30)
        XCTAssertGreaterThanOrEqual(SigningArchive.maxIPATotalBytes, 4 << 30)
        XCTAssertEqual(SharedFileKind.ipa.byteLimit, SigningArchive.maxIPAFileBytes)
    }

    /// A single entry larger than the old 512 MiB per-entry cap
    /// (here 600 MiB of zeros, deflated to almost nothing in the
    /// fixture) must extract cleanly: the extractor streams in
    /// chunks, so entry size bounds disk, not memory.
    func testExtractAcceptsEntryAboveOldPerEntryCap() throws {
        var machO = Data()
        func appendLE(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { machO.append(contentsOf: $0) }
        }
        appendLE(0xfeed_facf) // MH_MAGIC_64
        appendLE(0x0100_000c) // CPU_TYPE_ARM64
        appendLE(0)
        appendLE(2) // MH_EXECUTE
        appendLE(1) // ncmds
        appendLE(24) // sizeofcmds
        appendLE(0)
        appendLE(0) // reserved
        appendLE(0x2c) // LC_ENCRYPTION_INFO_64
        appendLE(24)
        appendLE(0) // cryptoff
        appendLE(16) // cryptsize
        appendLE(0) // cryptid: unencrypted
        appendLE(0) // pad
        let infoData = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.example.bigapp",
                               "CFBundleExecutable": "TestApp"],
            format: .xml, options: 0)

        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("lilashift-big-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let ipa = root.appendingPathComponent("big.ipa")
        let bigSize = 600 << 20
        let archive = try Archive(url: ipa, accessMode: .create)
        for (path, data) in [("Payload/TestApp.app/Info.plist", infoData),
                             ("Payload/TestApp.app/TestApp", machO)] {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        try archive.addEntry(with: "Payload/TestApp.app/bigasset.bin", type: .file,
                             uncompressedSize: Int64(bigSize)) { _, size in
            Data(count: size)
        }

        let staging = root.appendingPathComponent("staging", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let app = try SigningArchive.extract(ipa, in: staging).app
        XCTAssertEqual(app.lastPathComponent, "TestApp.app")
        let extracted = app.appendingPathComponent("bigasset.bin")
        XCTAssertEqual(try extracted.resourceValues(forKeys: [.fileSizeKey]).fileSize, bigSize)
    }
}
