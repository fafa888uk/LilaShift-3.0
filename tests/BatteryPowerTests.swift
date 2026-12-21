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

    /// 58000052 crash hardening: extreme registry values must
    /// be dropped, never trap (abs(Int.min)) or be displayed.
    func testSmartBatteryExtremeValuesDroppedNotTrap() {
        var reading = BatteryPowerReading()
        let dict: [String: Any] = [
            "AppleRawBatteryVoltage": NSNumber(value: UInt64.max),
            "InstantAmperage": NSNumber(value: UInt64(bitPattern: Int64.min)),
            "Temperature": NSNumber(value: UInt64(bitPattern: Int64.min)),
            "CycleCount": NSNumber(value: UInt64.max),
            "AppleRawMaxCapacity": NSNumber(value: 999_999),
            "DesignCapacity": NSNumber(value: 1),
            "CurrentCapacity": NSNumber(value: 500),
            "PowerTelemetryData": ["SystemPowerIn": NSNumber(value: UInt64.max)],
        ]
        XCTAssertFalse(BatteryPowerParser.mergeSmartBattery(dict, into: &reading))
        XCTAssertNil(reading.cellPowerWatts)
        XCTAssertNil(reading.cellVoltageMillivolts)
        XCTAssertNil(reading.cellAmperageMilliamps)
        XCTAssertNil(reading.systemPowerInWatts)
        XCTAssertNil(reading.cellTemperatureCelsius)
        XCTAssertNil(reading.cycleCount)
        XCTAssertNil(reading.trueHealthPercent)
        XCTAssertNil(reading.percent)
        XCTAssertNil(reading.cellSource)
    }

    func testSmartBatteryNilAndEmptyDict() {
        var reading = BatteryPowerReading()
        XCTAssertFalse(BatteryPowerParser.mergeSmartBattery(nil, into: &reading))
        XCTAssertFalse(BatteryPowerParser.mergeSmartBattery([:], into: &reading))
        XCTAssertNil(reading.cellSource)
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

    /// 58000053: HID PMU sensors are the real-watts path on
    /// iOS (registry is sandbox-filtered). VQ0u×IQ0u = input,
    /// IQ0B×VQ0l = into cell.
    func testHIDSensorsComputeInputAndCellWatts() {
        var reading = BatteryPowerReading()
        let sensors = ["VQ0u": 9.0, "IQ0u": 2.0, "IQ0B": 3.5,
                       "VQ0l": 4.0, "TG0B": 29.5]
        XCTAssertTrue(BatteryPowerParser.mergeHIDSensors(sensors, into: &reading))
        XCTAssertEqual(reading.systemPowerInWatts ?? 0, 18.0, accuracy: 0.001)
        XCTAssertEqual(reading.cellPowerWatts ?? 0, 14.0, accuracy: 0.001)
        XCTAssertEqual(reading.cellVoltageMillivolts, 4000)
        XCTAssertEqual(reading.cellAmperageMilliamps, 3500)
        XCTAssertEqual(reading.cellTemperatureCelsius ?? 0, 29.5, accuracy: 0.001)
        XCTAssertEqual(reading.cellSource, "hid")
    }

    func testHIDSensorsOutOfWindowDropped() {
        var reading = BatteryPowerReading()
        let sensors = ["VQ0u": 14800.0, "IQ0u": -17000.0,
                       "IQ0B": 0.0, "VQ0l": 99.0, "TG0B": 500.0]
        XCTAssertFalse(BatteryPowerParser.mergeHIDSensors(sensors, into: &reading))
        XCTAssertNil(reading.cellPowerWatts)
        XCTAssertNil(reading.systemPowerInWatts)
        XCTAssertNil(reading.cellSource)
    }

    /// Raw gauge ratio wins over smoothed powerd percent.
    func testRawCapacityRatioPercent() {
        var reading = BatteryPowerReading()
        reading.percent = 90
        reading.percentSource = "powerd"
        let dict: [String: Any] = [
            "AppleRawCurrentCapacity": NSNumber(value: 2992),
            "AppleRawMaxCapacity": NSNumber(value: 3400),
            "Voltage": NSNumber(value: 4100),
            "Amperage": NSNumber(value: 1000),
        ]
        XCTAssertTrue(BatteryPowerParser.mergeSmartBattery(dict, into: &reading))
        XCTAssertEqual(reading.percent, 88)
        XCTAssertEqual(reading.percentSource, "registry-raw")
    }
}
