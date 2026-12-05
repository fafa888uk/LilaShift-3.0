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
        XCTAssertEqual(ShareLilaShift.releaseURL.host, GestaltBrand.website.host)
        XCTAssertEqual(ShareLilaShift.releaseURL.fragment, "download-section")
        XCTAssertEqual(GestaltBrand.updates.path, "/LilaShiftUpdates")
    }
}
