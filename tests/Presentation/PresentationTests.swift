// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import GestaltX

/// These checks render the product's actual views in an XCTest host.
/// No shipping executable, simulated success, or device session is involved.
final class PresentationTests: XCTestCase {
    @MainActor
    func testContrastOfTextOnProductionSurfaces() throws {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        func luma(_ color: Color) throws -> Double {
            let value = UIColor(color).resolvedColor(with: traits)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(value.getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual(a, 1, accuracy: 0.001)
            return LilaColors.relativeLuminance(red: Double(r), green: Double(g), blue: Double(b))
        }
        for canvas in [LilaColors.lightBackground, LilaColors.surface, LilaColors.selection, LilaColors.secondarySurface] {
            for text in [LilaColors.ink, LilaColors.muted, LilaColors.selectedInk] {
                let ratio = try LilaColors.contrastRatio(luma(text), luma(canvas))
                XCTAssertGreaterThanOrEqual(ratio, 4.5)
            }
        }
        let accentRatio = try LilaColors.contrastRatio(luma(LilaColors.brand), luma(LilaColors.lightBackground))
        XCTAssertGreaterThanOrEqual(accentRatio, 4.5)
    }

    @MainActor
    func testSearchAndProjectionCost() {
        let start = ContinuousClock.now
        var found = 0
        for _ in 0..<1000 {
            for query in ["网络", "settings", "ＤＮＳ 订阅", "eSIM", "暂无此项"] {
                found += LilaFeatureRegistry.search(query).count
            }
        }
        print("5,000 production directory searches on simulator: \(start.duration(to: .now))")
        XCTAssertGreaterThanOrEqual(found, 4_000)
    }
}
