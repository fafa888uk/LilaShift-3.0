// SPDX-License-Identifier: GPL-3.0-only
import XCTest
import CoreImage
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

    func testQRDecodesToTheExactWiFiPayload() throws {
        let data = try XCTUnwrap(WiFiSharingCode.encode(ssid: "WiFi", password: "a:1;b,23", open: false, hidden: false))
        XCTAssertEqual(data, "WIFI:T:WPA;S:WiFi;P:a\\:1\\;b\\,23;;")
        let image = try XCTUnwrap(WiFiSharingCode.render(data)?.cgImage)
        let input = CIImage(cgImage: image)
        let white = CIImage(color: .white).cropped(to: input.extent.insetBy(dx: -50, dy: -50))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil))
        let decoded = detector.features(in: input.composited(over: white)).compactMap { $0 as? CIQRCodeFeature }
        XCTAssertEqual(decoded.first?.messageString, data)
    }
}
