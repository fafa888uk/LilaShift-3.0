// SPDX-License-Identifier: GPL-3.0-only
// Tests for 液态玻璃定制 (system Liquid Glass customization): the
// catalog, the pure write planner (backup-original restore,
// companion keys, springboard mirroring, slider clamping), the
// read-back verifier, and the home / registry / beautify wiring.
// The device write itself (hotd0g grant, disk write, reboot
// effect) is not exercised here and stays unverified until a
// real-device pass.
import Foundation
import XCTest
@testable import GestaltX

final class LiquidGlassCustomTests: XCTestCase {

    // MARK: Catalog

    func testCatalogCoversTaskListExactlyOnce() {
        let ids = GlassCustomCatalog.switches.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "switch ids unique")
        XCTAssertEqual(Set(ids), [
            "dockSpecular", "folderSpecular", "widgetSpecular",
            "specularEverywhere", "clearGlassShadows",
            "dockGlassOff", "flatIcons", "lockScreenGlassOff",
            "fallbackGray", "disableSwiftUI",
            "ignoreLinkedOn", "ignoreOptOut", "ignoreHardware",
            "searchShadowOff", "glassTimeOff", "glassButtonsOff",
            "solariumHDR", "aquaDuck", "disableSolarium",
        ])
        let keys = GlassCustomCatalog.allKeys
        XCTAssertEqual(Set(keys).count, keys.count, "preference keys unique")
        for item in GlassCustomCatalog.switches {
            XCTAssertFalse(item.titleZH.isEmpty, item.id)
            XCTAssertFalse(item.detailZH.isEmpty, item.id)
        }
    }

    func testDangerousSwitchCarriesControlCenterWarning() throws {
        let item = try XCTUnwrap(GlassCustomCatalog.switches.first {
            $0.id == "disableSwiftUI"
        })
        XCTAssertTrue(item.dangerous)
        XCTAssertEqual(item.key, "com.apple.SwiftUI.DisableSolarium")
        XCTAssertTrue(item.warningZH?.contains("控制中心") == true)
        XCTAssertTrue(item.warningZH?.contains("iOS 27") == true)
        // Two switches are dangerous-gated: this one and
        // disableSolarium (both carry the warning + gate).
        XCTAssertEqual(
            Set(GlassCustomCatalog.switches.filter(\.dangerous).map(\.id)),
            ["disableSwiftUI", "disableSolarium"])
    }

    func testCompanionKeysTravelWithTheirSwitch() {
        let byID = Dictionary(uniqueKeysWithValues:
            GlassCustomCatalog.switches.map { ($0.id, $0) })
        XCTAssertEqual(byID["fallbackGray"]?.allKeys,
                       ["UISolariumForceFallback", "SolariumForceFallback"])
        XCTAssertEqual(byID["specularEverywhere"]?.allKeys,
                       ["SBDisableSpecularEverywhere",
                        "SBDisableSpecularEverywhereUsingLSSAssertion"])
    }

    // MARK: Reading state

    func testReadingStateFromPlistDictionary() {
        let state = GlassCustomState.reading(from: [
            "SBDisableGlassDock": true,
            "SBDisableDockSpecular": NSNumber(value: 1),
            "SBDisableFolderSpecular": false,
            GlassCustomCatalog.highlightOpacityKey: NSNumber(value: 0.42),
            // Out-of-range stored values clamp instead of leaking
            // into the slider.
            GlassCustomCatalog.borderOpacityKey: NSNumber(value: 1.7),
        ])
        XCTAssertEqual(state.toggles["dockGlassOff"], true)
        XCTAssertEqual(state.toggles["dockSpecular"], true)
        XCTAssertEqual(state.toggles["folderSpecular"], false)
        XCTAssertEqual(state.toggles["widgetSpecular"], false)
        XCTAssertTrue(state.customHighlight)
        XCTAssertEqual(state.highlightOpacity, 0.42, accuracy: 0.001)
        XCTAssertTrue(state.customBorder)
        XCTAssertEqual(state.borderOpacity, 1.0, accuracy: 0.001)

        let empty = GlassCustomState.reading(from: [:])
        XCTAssertFalse(empty.customHighlight)
        XCTAssertFalse(empty.customBorder)
        XCTAssertTrue(empty.toggles.values.allSatisfy { !$0 })
    }

    // MARK: Planning writes

    func testTurningOnWritesOnlyChangedSwitchAndCompanions() {
        var desired = GlassCustomState()
        desired.toggles["fallbackGray"] = true
        let plan = GlassCustomPlanner.plan(
            from: GlassCustomState(), to: desired,
            globalOriginals: [:], springBoardOriginals: [:],
            mirrorSpringBoard: false)
        XCTAssertEqual(plan.global, [
            "UISolariumForceFallback": .bool(true),
            "SolariumForceFallback": .bool(true),
        ])
        XCTAssertTrue(plan.springBoard.isEmpty)
    }

    func testNoChangePlansNoWrites() {
        var state = GlassCustomState()
        state.toggles["dockGlassOff"] = true
        state.customHighlight = true
        state.highlightOpacity = 0.30
        let plan = GlassCustomPlanner.plan(
            from: state, to: state,
            globalOriginals: [:], springBoardOriginals: [:],
            mirrorSpringBoard: true)
        XCTAssertTrue(plan.global.isEmpty)
        XCTAssertTrue(plan.springBoard.isEmpty)
    }

    func testTurningOffRestoresBackedUpOriginal() {
        var baseline = GlassCustomState()
        baseline.toggles["dockGlassOff"] = true
        baseline.toggles["ignoreOptOut"] = true
        var desired = baseline
        desired.toggles["dockGlassOff"] = false
        desired.toggles["ignoreOptOut"] = false
        // Dock key was originally absent; the opt-out key held an
        // explicit false before LilaShift first wrote it.
        let originals: GlassCustomOriginals = [
            "SBDisableGlassDock": nil,
            "com.apple.SwiftUI.IgnoreSolariumOptOut": .bool(false),
        ]
        let plan = GlassCustomPlanner.plan(
            from: baseline, to: desired,
            globalOriginals: originals, springBoardOriginals: [:],
            mirrorSpringBoard: false)
        XCTAssertEqual(plan.global.count, 2)
        XCTAssertEqual(plan.global["SBDisableGlassDock"], .some(nil),
                       "originally absent restores by removing the key")
        XCTAssertEqual(
            plan.global["com.apple.SwiftUI.IgnoreSolariumOptOut"],
            .some(.bool(false)),
            "explicit original value is written back, not removed")
    }

    func testTurningOffWithoutBackupRemovesKey() {
        var baseline = GlassCustomState()
        baseline.toggles["flatIcons"] = true
        var desired = baseline
        desired.toggles["flatIcons"] = false
        let plan = GlassCustomPlanner.plan(
            from: baseline, to: desired,
            globalOriginals: [:], springBoardOriginals: [:],
            mirrorSpringBoard: false)
        XCTAssertEqual(plan.global["SBUseFlatIconsEverywhere"], .some(nil))
    }

    func testSpringBoardMirrorOnlyForSBKeysBeforeIOS27() {
        var desired = GlassCustomState()
        desired.toggles["dockSpecular"] = true
        desired.toggles["disableSwiftUI"] = true
        desired.customHighlight = true
        desired.highlightOpacity = 0.25

        let mirrored = GlassCustomPlanner.plan(
            from: GlassCustomState(), to: desired,
            globalOriginals: [:], springBoardOriginals: [:],
            mirrorSpringBoard: true)
        XCTAssertEqual(mirrored.springBoard,
                       ["SBDisableDockSpecular": .bool(true)],
                       "only SB keys mirror; SwiftUI and slider keys do not")

        let notMirrored = GlassCustomPlanner.plan(
            from: GlassCustomState(), to: desired,
            globalOriginals: [:], springBoardOriginals: [:],
            mirrorSpringBoard: false)
        XCTAssertTrue(notMirrored.springBoard.isEmpty)
        XCTAssertEqual(notMirrored.global.count, 3)
    }

    func testSliderPlanClampsAndRestores() {
        var desired = GlassCustomState()
        desired.customHighlight = true
        desired.highlightOpacity = 1.4
        let on = GlassCustomPlanner.plan(
            from: GlassCustomState(), to: desired,
            globalOriginals: [:], springBoardOriginals: [:],
            mirrorSpringBoard: false)
        XCTAssertEqual(
            on.global[GlassCustomCatalog.highlightOpacityKey],
            .some(.number(1.0)))

        var baseline = GlassCustomState()
        baseline.customBorder = true
        baseline.borderOpacity = 0.20
        var off = baseline
        off.customBorder = false
        let originals: GlassCustomOriginals = [
            GlassCustomCatalog.borderOpacityKey: .number(0.08),
        ]
        let restored = GlassCustomPlanner.plan(
            from: baseline, to: off,
            globalOriginals: originals, springBoardOriginals: [:],
            mirrorSpringBoard: false)
        XCTAssertEqual(
            restored.global[GlassCustomCatalog.borderOpacityKey],
            .some(.number(0.08)))
    }

    func testResetPlanRestoresOnlyRecordedKeysInEachDomain() {
        let originals: GlassCustomOriginals = [
            "SBDisableGlassDock": .bool(false),
            GlassCustomCatalog.highlightOpacityKey: nil,
            GlassCustomCatalog.borderOpacityKey: .number(0),
            "unrelated": .bool(true),
        ]
        let plan = GlassCustomPlanner.resetPlan(
            globalOriginals: originals, springBoardOriginals: [
                "SBDisableFolderSpecular": nil,
                GlassCustomCatalog.borderOpacityKey: .number(0.6),
                "SBUnrelated": nil,
            ],
            mirrorSpringBoard: true)
        XCTAssertEqual(Set(plan.global.keys),
                       ["SBDisableGlassDock", GlassCustomCatalog.highlightOpacityKey,
                        GlassCustomCatalog.borderOpacityKey])
        XCTAssertEqual(plan.global["SBDisableGlassDock"],
                       .some(.bool(false)))
        XCTAssertEqual(
            plan.global[GlassCustomCatalog.highlightOpacityKey],
            .some(nil))
        XCTAssertEqual(plan.global[GlassCustomCatalog.borderOpacityKey], .some(.number(0)))
        XCTAssertEqual(Set(plan.springBoard.keys), ["SBDisableFolderSpecular"])
        XCTAssertEqual(plan.springBoard["SBDisableFolderSpecular"], .some(nil))
    }

    func testExistingHighlightWithNoBackupDoesNotPlanRemoval() {
        let key = GlassCustomCatalog.highlightOpacityKey
        let state = GlassCustomState.reading(from: [key: 0.30])
        XCTAssertTrue(state.customHighlight)
        let plan = GlassCustomPlanner.resetPlan(
            globalOriginals: [:], springBoardOriginals: [:], mirrorSpringBoard: true)
        XCTAssertTrue(plan.global.isEmpty)
        XCTAssertTrue(plan.springBoard.isEmpty)
    }

    func testResetDoesNotMirrorAnUnrecordedKey() {
        let key = "SBDisableGlassDock"
        let plan = GlassCustomPlanner.resetPlan(
            globalOriginals: [key: nil], springBoardOriginals: [:], mirrorSpringBoard: true)
        XCTAssertEqual(plan.global[key], .some(nil))
        XCTAssertTrue(plan.springBoard.isEmpty)
        let noMirror = GlassCustomPlanner.resetPlan(
            globalOriginals: [:], springBoardOriginals: [key: .bool(false)], mirrorSpringBoard: false)
        XCTAssertTrue(noMirror.global.isEmpty)
        XCTAssertTrue(noMirror.springBoard.isEmpty)
    }

    // MARK: Read-back verification

    func testReadBackMismatchDetection() {
        let changes: GlassCustomPlanner.ChangeSet = [
            "SBDisableGlassDock": .bool(true),
            "SBUseFlatIconsEverywhere": nil,
            GlassCustomCatalog.highlightOpacityKey: .number(0.30),
        ]
        XCTAssertTrue(GlassCustomPlanner.mismatches(changes, in: [
            "SBDisableGlassDock": true,
            GlassCustomCatalog.highlightOpacityKey: NSNumber(value: 0.30),
        ]).isEmpty)
        XCTAssertEqual(GlassCustomPlanner.mismatches(changes, in: [
            "SBDisableGlassDock": false,
            "SBUseFlatIconsEverywhere": true,
            GlassCustomCatalog.highlightOpacityKey: NSNumber(value: 0.31),
        ]), [GlassCustomCatalog.highlightOpacityKey,
             "SBDisableGlassDock", "SBUseFlatIconsEverywhere"].sorted())
        // A missing key never matches an expected value.
        XCTAssertEqual(GlassCustomPlanner.mismatches(
            ["SBDisableGlassDock": .bool(true)], in: [:]),
            ["SBDisableGlassDock"])
    }

    func testPlistChangesKeepExplicitRemovals() {
        let plist = GlassCustomPlanner.plistChanges([
            "SBDisableGlassDock": .bool(true),
            "SBUseFlatIconsEverywhere": nil,
        ])
        XCTAssertEqual(plist.count, 2, "removal entries must survive")
        XCTAssertEqual(plist["SBDisableGlassDock"] as? Bool, true)
        XCTAssertTrue(plist.keys.contains("SBUseFlatIconsEverywhere"))
        XCTAssertNil(plist["SBUseFlatIconsEverywhere"] ?? nil)
    }

    // MARK: Wiring

    func testPageResolvesAndSitsOnHomeAndBeautify() {
        XCTAssertEqual(AuroraDestination.resolve("page.liquidGlassCustom"),
                       .official(.liquidGlassCustom))
        XCTAssertNotNil(FeatureCatalog.pageItems.first {
            $0.id == "page.liquidGlassCustom"
        })
        let feature = LilaFeatureRegistry.feature(id: "page.liquidGlassCustom")
        XCTAssertNotNil(feature)
        XCTAssertEqual(feature?.category, .home)
        XCTAssertTrue(AuroraHomeCore.orderedIDs
            .contains("page.liquidGlassCustom"))
        let beauty = AuroraHomeCore.sections.first { $0.id == "beauty" }
        // The 58000062 regrouping leads the beauty section with
        // the Facet entries; the invariant is that the page sits
        // in the beauty section, not that it is first.
        XCTAssertTrue(beauty?.entryIDs.contains("page.liquidGlassCustom") == true)
        XCTAssertTrue(BeautifyCatalog.allEntries.contains {
            $0.id == "beauty.liquidGlassCustom"
                && $0.targetID == "page.liquidGlassCustom"
        })
        // Searchable by the words a user would type.
        for query in ["液态玻璃定制", "去亮边", "solarium"] {
            XCTAssertTrue(
                LilaFeatureRegistry.search(query).contains {
                    $0.id == "page.liquidGlassCustom"
                }, query)
        }
        // Distinct from the per-app glass page.
        XCTAssertNotEqual(
            AuroraDestination.resolve("page.liquidGlassCustom"),
            AuroraDestination.resolve("page.appGlass"))
    }
}
