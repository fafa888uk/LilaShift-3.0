// SPDX-License-Identifier: GPL-3.0-only
import Dispatch
import XCTest
@testable import GestaltX

final class W8ResourceMetricsTests: XCTestCase {
    func testUnobservedIsNotZeroAndCachedTransactionsAreIgnored() {
        var totals = W8NetworkTotals()
        XCTAssertNil(totals.sent)
        XCTAssertNil(totals.received)
        totals.include(isNetwork: false, sent: [20], received: [200])
        XCTAssertNil(totals.sent)
        XCTAssertNil(totals.received)
    }

    func testTotalsAddRealComponentsAndIgnoreNegativeValues() {
        var totals = W8NetworkTotals()
        totals.include(isNetwork: true, sent: [-1], received: [0])
        XCTAssertNil(totals.sent)
        XCTAssertEqual(totals.received, 0)
        totals.include(isNetwork: true, sent: [10, 20], received: [30, -1])
        totals.include(isNetwork: true, sent: [40], received: [5, 6])
        XCTAssertEqual(totals.sent, 70)
        XCTAssertEqual(totals.received, 41)
    }

    func testTotalsSaturateWithoutWrapping() {
        var totals = W8NetworkTotals()
        totals.include(isNetwork: true, sent: [Int64.max, Int64.max, 10], received: [])
        XCTAssertEqual(totals.sent, UInt64.max)
        XCTAssertNil(totals.received)
    }

    func testProcessCPURequiresTwoTimedSamplesAndSupportsMultipleCores() {
        XCTAssertNil(W8ResourceMetrics.cpuPercent(previous: nil, current: 10, elapsed: 2))
        XCTAssertNil(W8ResourceMetrics.cpuPercent(previous: 10, current: 12, elapsed: 0))
        XCTAssertNil(W8ResourceMetrics.cpuPercent(previous: 10, current: 12, elapsed: 90))
        XCTAssertNil(W8ResourceMetrics.cpuPercent(previous: 10, current: 9, elapsed: 2))
        XCTAssertNil(W8ResourceMetrics.cpuPercent(previous: 10, current: .infinity, elapsed: 2))
        XCTAssertEqual(W8ResourceMetrics.cpuPercent(previous: 10, current: 10, elapsed: 2), 0)
        XCTAssertEqual(W8ResourceMetrics.cpuPercent(previous: 10, current: 13, elapsed: 2), 150)
    }

    func testThermalAndPowerChangeCadenceWithoutAlteringReadings() {
        XCTAssertEqual(W8ResourceMetrics.interval(lowPower: false, thermal: .nominal), 2)
        XCTAssertEqual(W8ResourceMetrics.interval(lowPower: true, thermal: .nominal), 5)
        XCTAssertEqual(W8ResourceMetrics.interval(lowPower: false, thermal: .serious), 5)
        XCTAssertEqual(W8ResourceMetrics.interval(lowPower: true, thermal: .critical), 8)
    }

    func testPressurePriorityAndUnknown() {
        XCTAssertNil(W8PressureLevel(event: []))
        XCTAssertEqual(W8PressureLevel(event: .normal), .normal)
        XCTAssertEqual(W8PressureLevel(event: [.warning, .normal]), .warning)
        XCTAssertEqual(W8PressureLevel(event: [.critical, .warning]), .critical)
    }
}
