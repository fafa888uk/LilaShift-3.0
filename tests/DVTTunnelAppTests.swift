// SPDX-License-Identifier: GPL-3.0-only
// Tunnel-jump selector contract (2026-12-22): eight apps plus
// manual and built-in, verified jump URLs, guidance present.
import XCTest
@testable import GestaltX

final class DVTTunnelAppTests: XCTestCase {
    func testAllCasesPresent() {
        XCTAssertEqual(DVTTunnelApp.allCases.count, 10)
        XCTAssertEqual(Set(DVTTunnelApp.allCases.map(\.rawValue)).count, 10)
    }

    func testJumpURLs() {
        XCTAssertEqual(DVTTunnelApp.shadowrocket.openURLString, "shadowrocket://connect")
        XCTAssertEqual(DVTTunnelApp.surge.openURLString, "surge:///start")
        XCTAssertEqual(DVTTunnelApp.loon.openURLString, "loon://on")
        XCTAssertEqual(DVTTunnelApp.stash.openURLString, "stash://start")
        XCTAssertEqual(DVTTunnelApp.egern.openURLString, "egern:/start")
        XCTAssertEqual(DVTTunnelApp.quantumultX.openURLString, "quantumult-x://")
        XCTAssertEqual(DVTTunnelApp.singBox.openURLString, "sing-box://")
        XCTAssertNil(DVTTunnelApp.manual.openURLString)
        XCTAssertNil(DVTTunnelApp.builtIn.openURLString)
    }

    func testGuidanceNonEmpty() {
        for app in DVTTunnelApp.allCases {
            XCTAssertFalse(app.guidance.isEmpty, app.rawValue)
            XCTAssertFalse(app.displayName.isEmpty, app.rawValue)
        }
    }

    func testUnknownRawValueFallsBack() {
        XCTAssertNil(DVTTunnelApp(rawValue: "bogus"))
    }
}
