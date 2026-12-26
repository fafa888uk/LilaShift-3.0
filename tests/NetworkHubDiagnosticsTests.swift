// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import GestaltX

/// Unit tests for the local tunnel diagnostic timeline's pure
/// logic: bounded ring, expiry, and the field allow-list that keeps
/// addresses, domains and configuration content out of the log.
/// Device behaviour is covered by the on-device acceptance matrix;
/// these tests pin the storage contract only.
final class NetworkHubDiagnosticsTests: XCTestCase {
    private func line(ts: Int, event: String = "probe") -> String {
        HubTunnelDiagnostics.encodedLine(
            actor: "app", session: "abcd1234", event: event,
            fields: [:], now: TimeInterval(ts), uptime: 0)
    }

    func testEncodedLineFiltersNonAllowlistedFields() {
        let encoded = HubTunnelDiagnostics.encodedLine(
            actor: "app", session: "abcd1234", event: "probe",
            fields: ["category": "ok", "ms": "42",
                     "address": "203.0.113.7", "domain": "example.test",
                     "url": "https://example.test", "config": "secret"],
            now: 1_700_000_000, uptime: 10)
        XCTAssertTrue(encoded.contains("\"category\":\"ok\""))
        XCTAssertTrue(encoded.contains("\"ms\":\"42\""))
        XCTAssertFalse(encoded.contains("203.0.113.7"))
        XCTAssertFalse(encoded.contains("example.test"))
        XCTAssertFalse(encoded.contains("secret"))
        XCTAssertFalse(encoded.contains("\"address\""))
    }

    func testTrimmedLinesCapsEventCount() {
        let now = 1_700_000_000
        let existing = (0..<400).map { line(ts: now - $0, event: "e\($0)") }
        let trimmed = HubTunnelDiagnostics.trimmedLines(
            existing: existing, appending: line(ts: now), now: TimeInterval(now))
        XCTAssertEqual(trimmed.count, HubTunnelDiagnostics.maxEvents)
        XCTAssertEqual(trimmed.last, line(ts: now))
    }

    func testTrimmedLinesCapsBytes() {
        let now = 1_700_000_000
        let fat = HubTunnelDiagnostics.encodedLine(
            actor: "app", session: "abcd1234", event: "probe",
            fields: ["interfaces": String(repeating: "wifi,", count: 40)],
            now: TimeInterval(now), uptime: 0)
        let existing = Array(repeating: fat, count: 400)
        let trimmed = HubTunnelDiagnostics.trimmedLines(
            existing: existing, appending: fat, now: TimeInterval(now))
        XCTAssertLessThanOrEqual(
            trimmed.joined(separator: "\n").utf8.count + 1,
            HubTunnelDiagnostics.maxBytes)
        XCTAssertGreaterThan(trimmed.count, 0)
    }

    func testTrimmedLinesDropsExpiredAndMalformed() {
        let now = 1_700_000_000
        let expired = line(ts: now - 8 * 24 * 3600)
        let fresh = line(ts: now - 60)
        let trimmed = HubTunnelDiagnostics.trimmedLines(
            existing: [expired, "not a log line", fresh],
            appending: line(ts: now), now: TimeInterval(now))
        XCTAssertFalse(trimmed.contains(expired))
        XCTAssertFalse(trimmed.contains("not a log line"))
        XCTAssertTrue(trimmed.contains(fresh))
        XCTAssertEqual(trimmed.count, 2)
    }

    func testSessionCodesAreShortHex() {
        for _ in 0..<50 {
            let code = HubTunnelDiagnostics.newSessionCode()
            XCTAssertEqual(code.count, 8)
            XCTAssertTrue(code.allSatisfy { $0.isHexDigit })
        }
    }

    func testTimestampParsing() {
        XCTAssertEqual(HubTunnelDiagnostics.timestamp(of: line(ts: 1_700_000_123)), 1_700_000_123)
        XCTAssertNil(HubTunnelDiagnostics.timestamp(of: "{\"event\":\"x\"}"))
    }
}
