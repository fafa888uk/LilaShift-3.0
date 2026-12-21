// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// 功能旁教程 coverage gate: every catalog item (presets + pages)
/// and every registry feature must resolve to a complete bundled
/// tutorial （用途 / 操作步骤 / 预期效果 / 失败处理）. Adding a
/// feature without a tutorial fails here — 没教程不许上架.
final class FeatureTutorialTests: XCTestCase {
    func testBundledTutorialsLoad() {
        XCTAssertFalse(FeatureTutorialCatalog.all.isEmpty,
                       "FeatureTutorials.json must be bundled and decodable")
    }

    func testEveryFeatureHasCompleteTutorial() {
        XCTAssertEqual(FeatureTutorialCatalog.missingIDs, [],
                       "Features without a complete tutorial: \(FeatureTutorialCatalog.missingIDs)")
    }

    func testNoOrphanTutorials() {
        XCTAssertEqual(FeatureTutorialCatalog.orphanIDs, [],
                       "Tutorials no feature points at: \(FeatureTutorialCatalog.orphanIDs)")
    }

    func testCatalogAndRegistryTutorialIDsAreRequired() {
        for item in FeatureCatalog.allItems {
            XCTAssertFalse(item.tutorialID.isEmpty, item.id)
            XCTAssertNotNil(item.tutorial, item.id)
        }
        for feature in LilaFeatureRegistry.all {
            XCTAssertFalse(feature.tutorialID.isEmpty, feature.id)
            XCTAssertNotNil(feature.tutorial, feature.id)
        }
    }

    func testTutorialSectionsAreFilled() {
        for tutorial in FeatureTutorialCatalog.all.values {
            XCTAssertTrue(tutorial.isComplete, tutorial.id)
            XCTAssertGreaterThanOrEqual(tutorial.steps.count, 2, tutorial.id)
        }
    }

    func testAliasIDsResolveToCompleteTutorial() {
        // Alias rows carry their own bundled entry (their row title
        // differs from the canonical feature), so both sides must
        // resolve to a complete tutorial.
        for (alias, canonical) in LilaFeatureRegistry.aliases {
            XCTAssertEqual(FeatureTutorialCatalog.tutorial(for: alias)?.isComplete,
                           true, alias)
            XCTAssertEqual(FeatureTutorialCatalog.tutorial(for: canonical)?.isComplete,
                           true, canonical)
        }
    }

    func testUnknownIDHasNoTutorial() {
        XCTAssertNil(FeatureTutorialCatalog.tutorial(for: "page.noSuchFeature"))
    }
}
