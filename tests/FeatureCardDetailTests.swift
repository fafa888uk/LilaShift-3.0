// SPDX-License-Identifier: GPL-3.0-only
// Tests for the unified feature card (LilaShift 5.1.2 stage 4,
// task book §5): the eleven facts for every one of the 91
// catalog items, the seven availability states, and the honesty
// rules — preview-only pages never claim to write, pages that
// only edit in-app copies are not system writers, and an unread
// device never yields a usable status.
import XCTest

@testable import GestaltX

final class FeatureCardDetailTests: XCTestCase {

    /// The detail for one catalog item on an unread device: the
    /// state every card shows before the first device read.
    private func unreadDetail(for item: FeatureCatalogItem) -> FeatureCardDetail {
        let entry = item.kind == .preset ? PresetCatalog.entry(for: item.id) : nil
        return FeatureCardDetailBuilder.detail(
            for: item, entry: entry, status: nil, deviceRead: false)
    }

    private func statusDetail(
        for featureID: String, status: CompatibilityStatus
    ) -> CompatibilityStatusDetail {
        CompatibilityStatusDetail(
            featureID: featureID, status: status, reason: "test reason",
            evidence: [], riskLevel: .low,
            recommendsModification: status == .modifiable,
            restartRequired: status == .staged || status == .needsRestart,
            nativeAIWarning: nil)
    }

    private func presetDetail(
        for featureID: String,
        status: CompatibilityStatusDetail?,
        deviceRead: Bool
    ) throws -> FeatureCardDetail {
        let item = try XCTUnwrap(
            FeatureCatalog.presetItems.first { $0.id == featureID })
        let entry = try XCTUnwrap(PresetCatalog.entry(for: featureID))
        return FeatureCardDetailBuilder.detail(
            for: item, entry: entry, status: status, deviceRead: deviceRead)
    }

    // MARK: - Completeness for all 96 items

    func testEveryItemHasACompleteDetail() {
        for item in FeatureCatalog.allItems {
            let detail = unreadDetail(for: item)
            XCTAssertEqual(detail.itemID, item.id)
            XCTAssertFalse(detail.name.isEmpty, "Missing name for \(item.id)")
            XCTAssertFalse(detail.purpose.isEmpty, "Missing purpose for \(item.id)")
            XCTAssertFalse(detail.changes.isEmpty, "Missing changes for \(item.id)")
            XCTAssertFalse(
                detail.deviceRequirements.isEmpty,
                "Missing device requirements for \(item.id)")
            XCTAssertFalse(
                detail.systemRequirements.isEmpty,
                "Missing system requirements for \(item.id)")
            XCTAssertFalse(detail.recovery.isEmpty, "Missing recovery for \(item.id)")
            if detail.status != .available {
                XCTAssertNotNil(
                    detail.statusNote,
                    "\(item.id) is \(detail.status) but carries no note")
            }
        }
    }

    func testEveryPresetHasRiskAndRestoreMethod() {
        for item in FeatureCatalog.presetItems {
            let detail = unreadDetail(for: item)
            XCTAssertNotNil(detail.riskLevel, "Preset \(item.id) has no risk level")
            XCTAssertNotNil(detail.riskReason, "Preset \(item.id) has no risk reason")
            XCTAssertFalse(
                detail.recovery.isEmpty,
                "Preset \(item.id) has no restore method")
        }
    }

    func testEveryPageHasNoRiskLevel() {
        for item in FeatureCatalog.pageItems {
            let detail = unreadDetail(for: item)
            XCTAssertNil(detail.riskLevel, "Page \(item.id) must not carry a risk level")
            XCTAssertNil(detail.riskReason, "Page \(item.id) must not carry a risk reason")
        }
    }

    // MARK: - Preview-only pages

    func testPreviewOnlyPagesNeverClaimToWrite() {
        XCTAssertEqual(FeatureCardDetailBuilder.previewOnlyPageIDs.count, 10)
        for id in FeatureCardDetailBuilder.previewOnlyPageIDs {
            guard let item = FeatureCatalog.pageItems.first(where: { $0.id == id }) else {
                XCTFail("Preview-only page \(id) is not in the catalog")
                continue
            }
            let detail = unreadDetail(for: item)
            XCTAssertTrue(detail.previewOnly, "\(id) must be preview-only")
            XCTAssertFalse(detail.modifiesSystem, "\(id) must not modify the system")
            XCTAssertEqual(detail.status, .previewOnly, "\(id) must not claim availability")
            XCTAssertEqual(
                detail.changes, L("Preview and export only — nothing is changed."))
            XCTAssertEqual(detail.recovery, L("No recovery needed"))
            XCTAssertNil(detail.needsRestart, "\(id) must not claim a restart answer")
        }
    }

    func testCamloWalletPasscodeGuidePagesArePreviewOnly() {
        for id in ["page.camloMorph", "page.camloParallax", "page.camloCutout",
                   "page.camloParticles", "page.camloVideo", "page.camloDayNight",
                   "page.camloPreview", "page.camloInstalled", "page.camloXray",
                   "page.wallpaperStudio"] {
            XCTAssertTrue(
                FeatureCardDetailBuilder.previewOnlyPageIDs.contains(id),
                "\(id) must be in the preview-only set")
        }
    }

    // MARK: - System-writing pages

    func testSystemWritingPages() throws {
        XCTAssertEqual(
            FeatureCardDetailBuilder.systemWritingPageIDs,
            ["page.brightnessWrite", "page.dvtLocation",
             "page.facetStatusBar", "page.facetIconTheme", "page.facetBadges",
             "page.facetWalletCard", "page.facetRespring", "page.facetBackups",
             "page.appGlass", "page.liquidGlassCustom", "page.adLock",
             "page.posterBoard", "page.systemAdjust",
             "page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze",
             // M4 audit fix: these three pages write system
             // configuration (carrier bundle rebinding, the
             // seven-key iPad-mode set, pairing keys) and were
             // previously mislabelled read-only; they belong in
             // the system-writing set with their own recovery
             // text below.
             "page.carrier5G", "page.stageManager", "page.watchPairing"])
        for id in FeatureCardDetailBuilder.systemWritingPageIDs {
            guard let item = FeatureCatalog.pageItems.first(where: { $0.id == id }) else {
                XCTFail("System-writing page \(id) is not in the catalog")
                continue
            }
            let detail = unreadDetail(for: item)
            XCTAssertTrue(detail.modifiesSystem, "\(id) must modify the system")
            XCTAssertFalse(detail.previewOnly, "\(id) must not be preview-only")
            let expectedRecovery: String
            switch id {
            case "page.dvtLocation":
                expectedRecovery = L("Stop the simulation on the DVT page.")
            case "page.facetStatusBar", "page.facetIconTheme",
                 "page.facetBadges", "page.facetWalletCard":
                expectedRecovery = L("Restore from Personalization Backups, or the restore button on the tool page.")
            case "page.appGlass":
                expectedRecovery = L("Use Restore on the tool page to put the original switch state back.")
            case "page.adLock":
                expectedRecovery = LilaCopy.localized("在开屏锁页内点恢复（单个或全部）即可还原被锁的缓存文件夹。", "Restore (single or all) on the Splash Lock page puts the locked cache folders back.")
            case "page.posterBoard":
                expectedRecovery = LilaCopy.localized("在系统壁纸库页内移除装入的壁纸即可恢复。", "Remove the installed wallpapers on the PosterBoard page to restore.")
            case "page.liquidGlassCustom":
                expectedRecovery = LilaCopy.localized("在本页关掉开关或点「重置全部」，恢复写入前原值后重启。", "Turn switches off or Reset All on the tool page to restore pre-write originals, then reboot.")
            case "page.systemAdjust", "page.funCameraPro", "page.funMetalHUD", "page.funClockFreeze":
                expectedRecovery = try XCTUnwrap(item.preferencePage).recovery
            case "page.facetRespring":
                expectedRecovery = L("No recovery needed")
            case "page.carrier5G":
                expectedRecovery = LilaCopy.localized("在本页恢复原绑定（原绑定永久备份）后重启。", "Restore the original binding on this page (kept as a permanent backup), then reboot.")
            case "page.stageManager":
                expectedRecovery = LilaCopy.localized("在本页关闭 iPad 模式（写前原值已备份）后重启。", "Turn iPad mode off on this page (pre-write values are backed up), then reboot.")
            case "page.watchPairing":
                expectedRecovery = LilaCopy.localized("在本页恢复配对键的原值。", "Restore the pairing keys' original values on this page.")
            default:
                expectedRecovery = L("Restore from the Backups page.")
            }
            XCTAssertEqual(detail.recovery, expectedRecovery)
        }
        let brightnessItem = try XCTUnwrap(
            FeatureCatalog.pageItems.first { $0.id == "page.brightnessWrite" })
        let brightness = unreadDetail(for: brightnessItem)
        XCTAssertEqual(brightness.needsRestart, false)
        let dvtItem = try XCTUnwrap(
            FeatureCatalog.pageItems.first { $0.id == "page.dvtLocation" })
        let dvt = unreadDetail(for: dvtItem)
        XCTAssertEqual(dvt.status, .needsDeviceCondition)
        XCTAssertEqual(dvt.needsRestart, false)
        XCTAssertEqual(dvt.deviceRequirements, L("dvt.catalog.subtitle"))
    }

    func testPreferencePagesShareRequirementsAndRestoreInstructions() throws {
        for page in FeatureCatalogItem.PreferencePage.allCases {
            let item = try XCTUnwrap(FeatureCatalog.pageItems.first { $0.id == page.rawValue })
            let feature = try XCTUnwrap(LilaFeatureRegistry.feature(id: item.id))
            let detail = unreadDetail(for: item)
            XCTAssertEqual(feature.summary, page.summary)
            XCTAssertEqual(feature.risk, .medium)
            XCTAssertTrue(detail.modifiesSystem)
            XCTAssertEqual(detail.status, .needsDeviceCondition)
            XCTAssertEqual(detail.needsRestart, true)
            XCTAssertEqual(detail.deviceRequirements, page.requirement)
            XCTAssertEqual(detail.statusNote, page.requirement)
            XCTAssertEqual(detail.changes, page.changes)
            XCTAssertEqual(detail.recovery, page.recovery)
            XCTAssertNotEqual(detail.changes, L("Read-only — nothing is changed."))
        }
    }

    func testDuoCatalogDescribesChecksAndManualRecoveryWithoutAWrite() throws {
        let item = try XCTUnwrap(FeatureCatalog.pageItems.first { $0.id == "page.duoAdaptation" })
        let detail = unreadDetail(for: item)
        XCTAssertFalse(detail.modifiesSystem)
        XCTAssertFalse(detail.previewOnly, "The user saves local review notes")
        XCTAssertEqual(detail.status, .needsDeviceCondition)
        XCTAssertEqual(detail.needsRestart, false)
        XCTAssertEqual(detail.changes, L("Read-only — nothing is changed."))
        XCTAssertEqual(detail.recovery, LilaCopy.localized(
            "点应用名称查看恢复原设置指南，并核对旧版记录。",
            "Tap an app for recovery steps and a comparison with its prior record."))
    }

    func testLaunchArtworkCatalogDescribesLocalApplyAndRestore() throws {
        let item = try XCTUnwrap(FeatureCatalog.pageItems.first { $0.id == "page.launchArtwork" })
        let detail = unreadDetail(for: item)
        XCTAssertFalse(detail.modifiesSystem)
        XCTAssertFalse(detail.previewOnly, "Applying a local preview persists its file")
        XCTAssertEqual(detail.status, .available)
        XCTAssertEqual(detail.statusNote, AL("iOS does not allow Aurora to read or change another app’s launch screen."))
        XCTAssertEqual(detail.changes, AL("Stores the applied preview in Aurora."))
        XCTAssertEqual(detail.recovery, AL("Restore Local Preview"))
        XCTAssertEqual(detail.needsRestart, false)
    }

    func testPlistWorkspaceIsNotASystemWriter() {
        // The local plist workspace edits copies inside the app and
        // never changes the source file, so it must not be listed
        // as a system writer — and its recovery is the original.
        XCTAssertFalse(
            FeatureCardDetailBuilder.systemWritingPageIDs.contains("page.plistWorkspace"))
        guard let item = FeatureCatalog.pageItems.first(where: { $0.id == "page.plistWorkspace" }) else {
            XCTFail("page.plistWorkspace is not in the catalog")
            return
        }
        let detail = unreadDetail(for: item)
        XCTAssertFalse(detail.modifiesSystem)
        XCTAssertEqual(detail.recovery, L("Restore Original"))
    }

    func testNoPageClaimsAvailableWhenPreviewOnly() {
        for item in FeatureCatalog.pageItems {
            let detail = unreadDetail(for: item)
            if detail.previewOnly {
                XCTAssertNotEqual(
                    detail.status, .available,
                    "\(item.id) is preview-only but claims to be available")
            }
        }
    }

    // MARK: - Live status mapping (presets)

    func testUnreadPresetsAreUnverified() throws {
        let detail = try presetDetail(for: "ai", status: nil, deviceRead: false)
        XCTAssertEqual(detail.status, .unverified)
        XCTAssertEqual(detail.statusNote, L("Device not read yet"))
    }

    func testReadDeviceWithoutAStatusIsAvailable() throws {
        // Groups and the model-number entry have no single live
        // status; on a read device they are usable, not unverified.
        let group = try presetDetail(for: "preset.aiOnly", status: nil, deviceRead: true)
        XCTAssertEqual(group.status, .available)
        XCTAssertNil(group.statusNote)
    }

    func testLiveStatusMapping() throws {
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .nativeSupported),
                deviceRead: true).status, .available)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .modifiable),
                deviceRead: true).status, .available)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .enabled),
                deviceRead: true).status, .available)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .staged),
                deviceRead: true).status, .available)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .needsRestart),
                deviceRead: true).status, .available)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .unverified),
                deviceRead: true).status, .unverified)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .readFailed),
                deviceRead: true).status, .unverified)
        XCTAssertEqual(
            try presetDetail(
                for: "ai",
                status: statusDetail(for: "ai", status: .unsupported),
                deviceRead: true).status, .unavailable)
    }

    func testCautionCapabilityIsExperimentalWhenUsable() throws {
        // "aod" carries a caution flag: modifiable on the device
        // means experimental, not plain available. A non-caution
        // capability ("ai") under the same status stays available.
        let caution = try presetDetail(
            for: "aod",
            status: statusDetail(for: "aod", status: .modifiable),
            deviceRead: true)
        XCTAssertEqual(caution.status, .experimental)
        let plain = try presetDetail(
            for: "ai",
            status: statusDetail(for: "ai", status: .modifiable),
            deviceRead: true)
        XCTAssertEqual(plain.status, .available)
    }

    // MARK: - The seven states

    func testSevenAvailabilityStatesHaveTitles() {
        XCTAssertEqual(FeatureAvailabilityStatus.allCases.count, 7)
        XCTAssertEqual(
            Set(FeatureAvailabilityStatus.allCases.map(\.title)).count, 7,
            "Each availability state needs a distinct title")
        for status in FeatureAvailabilityStatus.allCases {
            XCTAssertFalse(status.title.isEmpty, "Missing title for \(status)")
        }
    }
}
