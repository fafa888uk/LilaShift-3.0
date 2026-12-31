// SPDX-License-Identifier: GPL-3.0-only
import Dispatch
import XCTest
@testable import GestaltX

final class W8ResourceMetricsTests: XCTestCase {
    func testScrollCadenceDoesNotTreatIdleOrFirstCallbackAsFrames() throws {
        var sample = W8ScrollCadence()
        sample.record(20)
        XCTAssertNil(sample.report())
        for i in 1...60 { sample.record(20 + Double(i) / 60) }
        sample.split()
        for i in 0...120 { sample.record(100 + Double(i) / 120) }
        let result = try XCTUnwrap(sample.report())
        XCTAssertEqual(result.count, 180)
        XCTAssertEqual(result.duration, 2, accuracy: 0.00001)
        XCTAssertEqual(result.callbacksPerSecond, 90, accuracy: 0.001)
        XCTAssertEqual(result.longGaps, 0)
        XCTAssertEqual(result.p95, 1.0 / 60, accuracy: 0.00001)
    }

    func testScrollCadenceShowsLongGapsInsteadOfSmoothingThemAway() throws {
        var sample = W8ScrollCadence()
        for i in 0...19 { sample.record(Double(i) * 0.01) }
        sample.record(0.27)
        sample.record(.nan)
        sample.record(42)
        sample.record(42)
        let result = try XCTUnwrap(sample.report())
        XCTAssertEqual(result.longGaps, 1)
        XCTAssertEqual(result.p95, 0.01, accuracy: 0.00001)
        XCTAssertEqual(result.longest, 0.08, accuracy: 0.00001)
        for i in 1...10_000 { sample.record(42 + Double(i) / 120) }
        XCTAssertEqual(sample.report()?.count, W8ScrollCadence.capacity)
    }

    func testOldScrollViewCannotStopHintForNewTab() {
        var owners = ScrollHintOwners()
        let first = UUID(), second = UUID()
        owners.activate(first)
        owners.activate(first)
        owners.activate(second)
        owners.release(first)
        owners.release(first)
        XCTAssertFalse(owners.isEmpty)
        owners.release(second)
        XCTAssertTrue(owners.isEmpty)
        owners.activate(first)
        owners.clear()
        XCTAssertTrue(owners.isEmpty)
    }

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
