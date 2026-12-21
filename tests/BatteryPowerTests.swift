import Foundation
import XCTest
@testable import GestaltX

/// 58000051 charging-page fix: AppleSmartBattery registry parse
/// and sampling history that records percent points even when
/// no cell watts are readable (58000050 history stayed at 0).
final class BatteryPowerTests: XCTestCase {
    func testSmartBatteryParseComputesCellWatts() {
        var reading = BatteryPowerReading()
        let dict: [String: Any] = [
            "AppleRawBatteryVoltage": NSNumber(value: 3950),
            "InstantAmperage": NSNumber(value: 2100),
            "Temperature": NSNumber(value: 2910),
            "CycleCount": NSNumber(value: 88),
            "AppleRawMaxCapacity": NSNumber(value: 3200),
            "DesignCapacity": NSNumber(value: 3400),
            "CurrentCapacity": NSNumber(value: 38),
            "PowerTelemetryData": ["SystemPowerIn": NSNumber(value: 12400)],
        ]
        XCTAssertTrue(BatteryPowerParser.mergeSmartBattery(dict, into: &reading))
        XCTAssertEqual(reading.cellPowerWatts ?? 0, 8.295, accuracy: 0.001)
        XCTAssertEqual(reading.systemPowerInWatts ?? 0, 12.4, accuracy: 0.001)
        XCTAssertEqual(reading.cellTemperatureCelsius ?? 0, 29.1, accuracy: 0.001)
        XCTAssertEqual(reading.cycleCount, 88)
        XCTAssertEqual(reading.trueHealthPercent ?? 0, 94.117, accuracy: 0.01)
        XCTAssertEqual(reading.percent, 38)
        XCTAssertEqual(reading.cellSource, "registry")
    }

    func testSmartBatteryNegativeAmperageTwoComplement() {
        var reading = BatteryPowerReading()
        let dict: [String: Any] = [
            "Voltage": NSNumber(value: 3900),
            "InstantAmperage": NSNumber(value: UInt64(bitPattern: -500)),
        ]
        XCTAssertTrue(BatteryPowerParser.mergeSmartBattery(dict, into: &reading))
        XCTAssertEqual(reading.cellAmperageMilliamps, -500)
        XCTAssertEqual(reading.cellPowerWatts ?? 0, -1.95, accuracy: 0.001)
    }

    func testHistoryRecordsPercentWithoutCellWatts() {
        var history = BatteryPowerHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var first = BatteryPowerReading()
        first.percent = 38
        var second = BatteryPowerReading()
        second.percent = 40
        history.append(first, at: start)
        history.append(second, at: start.addingTimeInterval(120))
        XCTAssertEqual(history.samples.count, 2)
        XCTAssertNil(history.averageWatts)
        XCTAssertEqual(ChargingRate.percentPerHour(history: history) ?? 0, 60, accuracy: 0.001)
        if case .estimatePercentPerHour = ChargingRate.source(reading: second, history: history) {
        } else {
            XCTFail("expected labelled estimate")
        }
    }

    func testHistoryAveragesOnlyWattSamples() {
        var history = BatteryPowerHistory()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var noWatts = BatteryPowerReading()
        noWatts.percent = 38
        var watts = BatteryPowerReading()
        watts.percent = 38
        watts.cellPowerWatts = 10
        history.append(noWatts, at: start)
        history.append(watts, at: start.addingTimeInterval(1))
        XCTAssertEqual(history.samples.count, 2)
        XCTAssertEqual(history.averageWatts ?? 0, 10, accuracy: 0.001)
        XCTAssertEqual(history.peakWatts ?? 0, 10, accuracy: 0.001)
    }
}
