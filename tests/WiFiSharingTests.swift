// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import CoreImage
import NetworkExtension
import UIKit
@testable import GestaltX

final class WiFiSharingTests: XCTestCase {
    func testOpenNetworkOmitsPasswordAndEscapesSSID() {
        let payload = WiFiSharingCode.encode(ssid: "a;\"b:c,\\", password: "ignore", open: true, hidden: true)
        XCTAssertEqual(payload, "WIFI:T:nopass;S:a\\;\\\"b\\:c\\,\\\\;H:true;;")
    }

    func testInvalidProtectedPayload() {
        XCTAssertNil(WiFiSharingCode.encode(ssid: "A", password: "short", open: false, hidden: false))
        XCTAssertNil(WiFiSharingCode.encode(ssid: String(repeating: "紫", count: 11), password: "", open: true, hidden: false))
    }

    func testReadSuggestionsAreNeverPasswordsOrInsecureDowngrades() throws {
        var draft = WiFiShareDraft()
        let cafe = try XCTUnwrap(WiFiCurrentNetwork(name: "  Cafe  ", security: .open))
        draft.use(cafe, replacing: false)
        XCTAssertEqual(draft.payload, "WIFI:T:nopass;S:  Cafe  ;;")
        let office = try XCTUnwrap(WiFiCurrentNetwork(name: "Work", security: .personal))
        draft.use(office, replacing: true)
        XCTAssertFalse(draft.open)
        XCTAssertNil(draft.payload)
        draft.password = "87654321"
        draft.hidden = true
        let original = draft
        draft.use(cafe, replacing: false)
        XCTAssertEqual(draft, original, "A slow lookup must not consume a manually entered password")
        for kind: NEHotspotNetworkSecurityType in [.enterprise, .unknown] {
            let other = try XCTUnwrap(WiFiCurrentNetwork(name: "Lab", security: kind))
            XCTAssertNil(other.open)
            draft.use(other, replacing: true)
            XCTAssertEqual(draft, original)
        }
        draft.use(cafe, replacing: true)
        XCTAssertTrue(draft.password.isEmpty)
        XCTAssertFalse(draft.hidden)
        XCTAssertEqual(draft.payload, "WIFI:T:nopass;S:  Cafe  ;;")
    }

    func testNameAndKeyIdentityFollowBytesNotCanonicalEquivalence() {
        XCTAssertNil(WiFiCurrentNetwork(name: "", security: .open))
        XCTAssertNil(WiFiCurrentNetwork(name: "X\nY", security: .personal))
        XCTAssertNil(WiFiCurrentNetwork(name: String(repeating: "网", count: 11), security: .personal))
        XCTAssertNotEqual(WiFiShareDraft(ssid: "é"), WiFiShareDraft(ssid: "e\u{301}"))
        XCTAssertEqual(WiFiSharingCode.encode(ssid: "a;\u{301}", password: "", open: true, hidden: false),
                       "WIFI:T:nopass;S:a\\;\u{301};;")
        XCTAssertNil(WiFiSharingCode.encode(ssid: "A", password: String(repeating: "ａ", count: 21) + "0",
                                           open: false, hidden: false))
    }

    func testQRDecodesToTheExactWiFiPayload() throws {
        let data = try XCTUnwrap(WiFiSharingCode.encode(ssid: "WiFi", password: "a:1;b,23", open: false, hidden: false))
        XCTAssertEqual(data, "WIFI:T:WPA;S:WiFi;P:a\\:1\\;b\\,23;;")
        let image = try XCTUnwrap(WiFiSharingCode.render(data)?.cgImage)
        let input = CIImage(cgImage: image)
        // The actual share item needs to scan without a UI-supplied white border.
        XCTAssertEqual(image.width, image.height)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil))
        let decoded = detector.features(in: input).compactMap { $0 as? CIQRCodeFeature }
        XCTAssertEqual(decoded.first?.messageString, data)
    }
}
