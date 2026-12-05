// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import GestaltX

final class ShareLilaShiftTests: XCTestCase {
    func testShareTextUsesCurrentBrandAndInstalledBuild() {
        let text = ShareLilaShift.text()
        XCTAssertTrue(text.contains(GestaltBrand.displayName))
        XCTAssertTrue(text.contains(GestaltBrand.englishName))
        XCTAssertTrue(text.contains("\(GestaltBrand.version) (\(GestaltBrand.build))"))
        XCTAssertTrue(text.contains(GestaltBrand.updates.absoluteString))
        XCTAssertTrue(text.contains(ShareLilaShift.releaseURL.absoluteString))
    }

    func testShareDoesNotAdvertiseAnUnpublishedBuildAsThePublicRelease() {
        XCTAssertEqual(ShareLilaShift.releaseURL.host, "github.com")
        XCTAssertEqual(ShareLilaShift.releaseURL.path, "/fafa888uk/LilaShift-3.0/releases/latest")
        XCTAssertEqual(GestaltBrand.website.host, "fafa888.uk")
        XCTAssertEqual(GestaltBrand.updates.path, "/LilaShiftUpdates")
    }
}
