import Foundation
import XCTest
@testable import GestaltX

/// 58000051 charging-page fix: AppleSmartBattery registry parse
/// and sampling history that records percent points even when
/// no cell watts are readable (58000050 history stayed at 0).
final class BatteryPowerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func log(_ offset: TimeInterval, level: Double? = 42) -> BatteryTelemetrySample {
        .init(id: UUID(), timestamp: start.addingTimeInterval(offset), levelPercent: level,
              rawMaxCapacitymAh: nil, nominalCapacitymAh: nil, designCapacitymAh: nil,
              cycleCount: 23, voltagemV: 4000, amperagemA: 1500, temperatureCelsius: 32,
              isCharging: true)
    }

    func testCompleteHIDPairSurvivesPartialAndCompleteRegistrySamples() {
        var r = BatteryPowerReading()
        BatteryPowerParser.mergeHIDSensors(["VQ0l": 4, "IQ0B": 1], sampledAt: start, into: &r)
        for props in [["Amperage": 2000], ["Voltage": 3900, "Amperage": 2000]] {
            BatteryPowerParser.mergeSmartBattery(props, into: &r)
            XCTAssertEqual(r.cellPowerWatts, 4)
            XCTAssertEqual(r.cellSource, "hid")
            XCTAssertEqual(r.cellVoltageMillivolts, 4000)
            XCTAssertEqual(r.cellAmperageMilliamps, 1000)
            XCTAssertEqual(r.cellSampledAt, start)
        }
    }

    func testPartialSamplesNeverFormAPairOrStealPowerSource() {
        var r = BatteryPowerReading()
        BatteryPowerParser.mergeHIDSensors(["VQ0l": 4, "TG0B": 32], into: &r)
        BatteryPowerParser.mergeSmartBattery(["Amperage": 2000, "CycleCount": 20], into: &r)
        BatteryPowerParser.mergeSmartBattery(["Voltage": 4000], into: &r)
        XCTAssertNil(r.cellPowerWatts)
        XCTAssertNil(r.cellSource)
        XCTAssertNil(r.cellVoltageMillivolts)
        XCTAssertNil(r.cellAmperageMilliamps)
        BatteryPowerParser.mergeSmartBattery(["Voltage": 3900, "Amperage": -1000], into: &r)
        BatteryPowerParser.mergeHIDSensors(["VQ0u": 9, "IQ0u": 2], into: &r)
        XCTAssertEqual(r.cellSource, "registry")
        XCTAssertEqual(r.cellPowerWatts, -3.9)
        XCTAssertEqual(r.cellTemperatureCelsius, 32)
        XCTAssertEqual(r.systemPowerInWatts, 18)
    }

    func testExpiredLogIsHistoryOnlyAndFutureLogIsIgnored() {
        let limit = BatteryPowerParser.logFreshness
        for offset in [-limit - 1, 1] {
            var r = BatteryPowerReading()
            BatteryPowerParser.mergePowerlog(log(offset), now: start, into: &r)
            XCTAssertEqual(r.historicalPower?.watts, offset < 0 ? 6 : nil)
            XCTAssertNil(r.cellPowerWatts)
            XCTAssertNil(r.percent)
            XCTAssertNil(r.cellTemperatureCelsius)
            XCTAssertNil(r.cycleCount)
            var history = BatteryPowerHistory()
            history.append(r, at: start)
            XCTAssertTrue(history.samples.isEmpty)
            XCTAssertEqual(ChargingRate.source(reading: r, history: history), .unavailable)
        }
    }

    func testFreshLogUsesObservationTimeNotRepeatedPollsOrUUIDs() {
        var history = BatteryPowerHistory()
        for (offset, poll) in [(0.0, 5.0), (0.0, 20.0), (30.0, 31.0), (0.0, 35.0)] {
            let now = start.addingTimeInterval(poll)
            var r = BatteryPowerReading()
            BatteryPowerParser.mergePowerlog(log(offset), now: now, into: &r)
            XCTAssertEqual(r.cellSource, "powerlog")
            XCTAssertEqual(r.cellPowerWatts, 6)
            history.append(r, at: now)
        }
        XCTAssertEqual(history.samples.map { $0.at }, [start, start.addingTimeInterval(30)])
        XCTAssertEqual(history.energyWattHours ?? -1, 0.05, accuracy: 0.0001)
    }

    func testCachedPowerDoesNotSuppressIndependentPercentChanges() {
        var history = BatteryPowerHistory()
        for second in [0, 60] {
            var r = BatteryPowerReading()
            r.percent = second == 0 ? 38 : 40
            let now = start.addingTimeInterval(Double(second))
            BatteryPowerParser.mergePowerlog(log(0), now: now, into: &r)
            history.append(r, at: now)
        }
        XCTAssertEqual(history.samples.compactMap { $0.cellPowerWatts }, [6])
        XCTAssertNil(history.energyWattHours)
        XCTAssertEqual(ChargingRate.percentPerHour(history: history), 120)
    }

    func testLivePairWinsOverLogAndRegistryCacheIsNotDoubleCounted() {
        var history = BatteryPowerHistory()
        var r = BatteryPowerReading()
        BatteryPowerParser.mergeSmartBattery(["Voltage": 4000, "Amperage": 500],
                                             sampledAt: start, into: &r)
        BatteryPowerParser.mergePowerlog(log(-5, level: nil), now: start, into: &r)
        history.append(r, at: start)
        history.append(r, at: start.addingTimeInterval(1))
        XCTAssertEqual(r.cellSource, "registry")
        XCTAssertEqual(history.samples.count, 1)
        XCTAssertEqual(history.averageWatts, 2)
    }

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
