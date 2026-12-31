// SPDX-License-Identifier: GPL-3.0-only
// W8 live monitoring charts (LilaShift 5.0.0, Wave 2 W8): the
// sampled series, the level mapping, the text formatting, the
// app-launch store, and the catalog registration. No timer, no
// view rendering, no other app is read.
import XCTest
import Combine
@testable import GestaltX

final class W8LiveChartsTests: XCTestCase {
    func testHistoryTrimsMemoryToMaxPoints() {
        var history = W8LiveChartsHistory()
        for index in 0..<130 {
            history.recordMemory(offsetSeconds: Double(index), mebibytes: Double(index))
        }
        XCTAssertEqual(history.memory.count, W8LiveChartsHistory.maxPoints)
        XCTAssertEqual(history.memory.first?.offsetSeconds, 10)
        XCTAssertEqual(history.memory.last?.offsetSeconds, 129)
        XCTAssertEqual(history.lowestMemoryMiB, 10)
        XCTAssertEqual(history.highestMemoryMiB, 129)
        XCTAssertEqual(history.averageMemoryMiB, 69.5)
    }

    func testHistoryMemoryStats() {
        var history = W8LiveChartsHistory()
        history.recordMemory(offsetSeconds: 0, mebibytes: 100)
        history.recordMemory(offsetSeconds: 2, mebibytes: 120)
        history.recordMemory(offsetSeconds: 4, mebibytes: 110)
        XCTAssertEqual(history.currentMemoryMiB, 110)
        XCTAssertEqual(history.lowestMemoryMiB, 100)
        XCTAssertEqual(history.highestMemoryMiB, 120)
        XCTAssertEqual(history.averageMemoryMiB, 110)
    }

    func testHistoryEmptyMemoryStatsAreNil() {
        let history = W8LiveChartsHistory()
        XCTAssertNil(history.currentMemoryMiB)
        XCTAssertNil(history.lowestMemoryMiB)
        XCTAssertNil(history.highestMemoryMiB)
        XCTAssertNil(history.averageMemoryMiB)
        XCTAssertEqual(history.pressureEventCounts.normal, 0)
        XCTAssertEqual(history.pressureEventCounts.warning, 0)
        XCTAssertEqual(history.pressureEventCounts.critical, 0)
        XCTAssertNil(history.latestPressureLevel)
        XCTAssertNil(history.latestTraffic)
    }

    func testPressureLevelMappingRoundTrips() {
        XCTAssertEqual(W8LiveChartsHistory.levelValue(.normal), 0)
        XCTAssertEqual(W8LiveChartsHistory.levelValue(.warning), 1)
        XCTAssertEqual(W8LiveChartsHistory.levelValue(.critical), 2)
        XCTAssertEqual(W8LiveChartsHistory.level(for: 0), .normal)
        XCTAssertEqual(W8LiveChartsHistory.level(for: 1), .warning)
        XCTAssertEqual(W8LiveChartsHistory.level(for: 2), .critical)
        XCTAssertNil(W8LiveChartsHistory.level(for: 3))
        XCTAssertNil(W8LiveChartsHistory.level(for: -1))
    }

    func testHistoryPressureCounts() {
        var history = W8LiveChartsHistory()
        history.recordPressure(offsetSeconds: 0, level: .normal)
        history.recordPressure(offsetSeconds: 2, level: .warning)
        history.recordPressure(offsetSeconds: 4, level: .critical)
        history.recordPressure(offsetSeconds: 6, level: .warning)
        XCTAssertEqual(history.pressureEventCounts.normal, 1)
        XCTAssertEqual(history.pressureEventCounts.warning, 2)
        XCTAssertEqual(history.pressureEventCounts.critical, 1)
        XCTAssertEqual(history.latestPressureLevel, .warning)
    }

    func testHistoryTrafficAppendsOnlyWhenMeasured() {
        var history = W8LiveChartsHistory()
        var totals = W8NetworkTotals()
        history.recordTraffic(offsetSeconds: 0, totals: totals)
        XCTAssertTrue(history.traffic.isEmpty, "Unmeasured totals must not be recorded as zero")
        totals.include(isNetwork: true, sent: [10], received: [20])
        history.recordTraffic(offsetSeconds: 2, totals: totals)
        XCTAssertEqual(history.traffic.count, 1)
        XCTAssertEqual(history.latestTraffic?.sentBytes, 10)
        XCTAssertEqual(history.latestTraffic?.receivedBytes, 20)
    }

    func testRuntimeTextFormatsHoursMinutesSeconds() {
        XCTAssertEqual(W8LiveChartsFormatting.runtimeText(seconds: 0), "00:00:00")
        XCTAssertEqual(W8LiveChartsFormatting.runtimeText(seconds: 59), "00:00:59")
        XCTAssertEqual(W8LiveChartsFormatting.runtimeText(seconds: 3661), "01:01:01")
        XCTAssertEqual(W8LiveChartsFormatting.runtimeText(seconds: 90061), "25:01:01")
        XCTAssertEqual(W8LiveChartsFormatting.runtimeText(seconds: -5), "00:00:00")
    }

    func testMebibytesTextFormatsOneDecimal() {
        XCTAssertEqual(W8LiveChartsFormatting.mebibytesText(123.44), "123.4 MiB")
        XCTAssertEqual(W8LiveChartsFormatting.mebibytesText(0), "0.0 MiB")
    }

    @MainActor
    func testStoreRuntimeTicksFromLaunchInstant() {
        let launchedAt = Date(timeIntervalSince1970: 1_000_000)
        let store = W8LiveChartsStore(launchedAt: launchedAt)
        XCTAssertEqual(store.runtimeSeconds, 0)
        store.tickRuntime(now: Date(timeIntervalSince1970: 1_003_661))
        XCTAssertEqual(store.runtimeSeconds, 3661)
    }

    @MainActor
    func testRepeatedRuntimeAndUnmeasuredTrafficDoNotPublish() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let store = W8LiveChartsStore(launchedAt: start)
        var publications = 0
        let observer = store.objectWillChange.sink { publications += 1 }
        store.tickRuntime(now: start.addingTimeInterval(1.1))
        store.tickRuntime(now: start.addingTimeInterval(1.9))
        store.recordTraffic(totals: W8NetworkTotals(), now: start)
        withExtendedLifetime(observer) { XCTAssertEqual(publications, 1) }
        XCTAssertNil(store.monitoringStartedAt)
    }

    @MainActor
    func testStoreRecordsSamplesFromMonitoringStart() {
        let launchedAt = Date(timeIntervalSince1970: 1_000_000)
        let store = W8LiveChartsStore(launchedAt: launchedAt)
        let start = Date(timeIntervalSince1970: 1_000_100)
        store.recordMemory(bytes: 104_857_600, now: start)
        store.recordMemory(bytes: 115_343_360, now: start.addingTimeInterval(2))
        store.recordMemory(bytes: nil, now: start.addingTimeInterval(4))
        XCTAssertEqual(store.history.memory.count, 2)
        XCTAssertEqual(store.history.memory.first?.offsetSeconds, 0)
        XCTAssertEqual(store.history.memory.last?.offsetSeconds, 2)
        XCTAssertEqual(store.history.currentMemoryMiB, 110)
        XCTAssertEqual(store.monitoringStartedAt, start)
        var totals = W8NetworkTotals()
        totals.include(isNetwork: true, sent: [30], received: [40])
        store.recordTraffic(totals: totals, now: start.addingTimeInterval(2))
        XCTAssertEqual(store.history.traffic.count, 1)
        XCTAssertEqual(store.history.latestTraffic?.sentBytes, 30)
    }

    func testResumingStartsANewChartSeriesWithoutFillingTheGap() {
        var history = W8LiveChartsHistory()
        var totals = W8NetworkTotals()
        totals.include(isNetwork: true, sent: [10], received: [20])
        history.recordMemory(offsetSeconds: 1, mebibytes: 150)
        history.recordTraffic(offsetSeconds: 1, totals: totals)
        history.beginSegment()
        history.recordMemory(offsetSeconds: 65, mebibytes: 100)
        history.recordTraffic(offsetSeconds: 65, totals: totals)
        XCTAssertEqual(history.memory.map(\.segment), [0, 1])
        XCTAssertEqual(history.traffic.map(\.segment), [0, 1])
        XCTAssertEqual(history.averageMemoryMiB, 125)
    }

    func testCatalogContainsLiveChartsPage() {
        guard let item = FeatureCatalog.pageItems.first(where: { $0.id == "page.liveCharts" }) else {
            XCTFail("Missing live monitoring charts page")
            return
        }
        XCTAssertEqual(item.kind, .page)
        XCTAssertEqual(item.category, .deviceDiagnostics)
        XCTAssertEqual(item.destination, .officialTools)
        XCTAssertFalse(item.chineseName.isEmpty, "Missing title for page.liveCharts")
        XCTAssertFalse(item.chineseDescription.isEmpty, "Missing subtitle for page.liveCharts")
        XCTAssertEqual(item.symbol, "chart.line.uptrend.xyaxis")
        XCTAssertNil(item.riskLevel, "Page item page.liveCharts must not carry a risk level")
    }
}
