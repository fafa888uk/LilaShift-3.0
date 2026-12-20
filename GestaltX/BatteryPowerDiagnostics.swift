// SPDX-License-Identifier: GPL-3.0-only
//
//  BatteryPowerDiagnostics.swift
//  Battery / charging-power diagnostics (MiniWatts increment).
//  The adapter/power-source reading approach — resolving IOKit
//  powerd symbols with dlsym at runtime and parsing
//  IOPSCopyExternalPowerAdapterDetails (including the UsbHvcMenu
//  PD profile list and UsbHvcHvcIndex) — follows MiniWatts
//  (ResistanceTo, Apache-2.0, checked at f39623f 2026-12-20;
//  per-file check: no SPDX headers, repository LICENSE is
//  Apache-2.0, NOTICE credits ios-charging-monitor MIT for the
//  dlsym method). No upstream code is copied; the parser below
//  is LilaShift's own and pure over dictionaries for tests.
//  Cell-side power/health/temperature reuse the existing
//  read-only PowerTelemetry powerlog reader. Adapter voltage ×
//  current is the negotiated ceiling, not a live measurement,
//  and is labelled as such. HID temperature-sensor arrays,
//  widgets and Live Activities are not included (extension
//  target + per-model sensor variance); nothing here claims a
//  thermal-control effect.

import Foundation

struct AdapterPDProfile: Identifiable, Equatable, Sendable {
    let index: Int
    let voltageMillivolts: Int
    let currentMilliamps: Int
    var id: Int { index }
    var watts: Double {
        Double(voltageMillivolts) * Double(currentMilliamps) / 1_000_000
    }
}

struct BatteryPowerReading: Equatable, Sendable {
    var percent: Int?
    var isCharging = false
    var externalConnected = false
    var fullyCharged = false
    var lowPowerMode = false
    var timeRemainingMinutes: Int?
    var adapterName: String?
    var adapterManufacturer: String?
    var adapterRatedWatts: Double?
    var adapterCeilingWatts: Double?
    var adapterVoltageMillivolts: Int?
    var adapterCurrentMilliamps: Int?
    var profiles: [AdapterPDProfile] = []
    var negotiatedProfile: AdapterPDProfile?
    /// From the powerlog (existing PowerTelemetry), when readable.
    var cellPowerWatts: Double?
    var cellTemperatureCelsius: Double?
    var trueHealthPercent: Double?
    var cycleCount: Int?
    var powerlogMessage: String?
}

enum BatteryPowerParser {
    private static func int(_ key: String, in dict: [String: Any]?) -> Int? {
        (dict?[key] as? NSNumber)?.intValue
    }
    private static func bool(_ key: String, in dict: [String: Any]?) -> Bool {
        (dict?[key] as? NSNumber)?.boolValue ?? false
    }

    /// Pure parse of powerd dictionaries (adapter details +
    /// first power-source description). Unknown/missing fields
    /// stay nil; placeholder 0xFFFF PD entries are dropped.
    static func parse(adapter: [String: Any]?,
                      powerSource: [String: Any]?) -> BatteryPowerReading {
        var reading = BatteryPowerReading()
        reading.percent = int("Current Capacity", in: powerSource)
        reading.isCharging = bool("Is Charging", in: powerSource)
        reading.fullyCharged = bool("Is Charged", in: powerSource)
        reading.lowPowerMode = bool("LPM Active", in: powerSource)
        reading.externalConnected = adapter != nil
            || (powerSource?["Power Source State"] as? String) == "AC Power"
        let timeKey = reading.isCharging ? "Time to Full Charge" : "Time to Empty"
        if let minutes = int(timeKey, in: powerSource), minutes > 0 {
            reading.timeRemainingMinutes = minutes
        }
        reading.adapterName = (adapter?["Name"] as? String)
            ?? (adapter?["Description"] as? String)
        reading.adapterManufacturer = adapter?["Manufacturer"] as? String
        reading.adapterVoltageMillivolts = int("Voltage", in: adapter)
            ?? int("AdapterVoltage", in: adapter)
        reading.adapterCurrentMilliamps = int("Current", in: adapter)
        if let voltage = reading.adapterVoltageMillivolts,
           let current = reading.adapterCurrentMilliamps, voltage > 0, current > 0 {
            reading.adapterCeilingWatts = Double(voltage) * Double(current) / 1_000_000
        }
        if let menu = adapter?["UsbHvcMenu"] as? [[String: Any]] {
            reading.profiles = menu.compactMap { entry in
                guard let voltage = int("MaxVoltage", in: entry),
                      let current = int("MaxCurrent", in: entry),
                      voltage > 0, current > 0,
                      voltage != 0xFFFF, current != 0xFFFF else { return nil }
                return AdapterPDProfile(index: int("Index", in: entry) ?? 0,
                                        voltageMillivolts: voltage,
                                        currentMilliamps: current)
            }.sorted { $0.voltageMillivolts < $1.voltageMillivolts }
        }
        if let active = int("UsbHvcHvcIndex", in: adapter),
           let profile = reading.profiles.first(where: { $0.index == active }) {
            reading.negotiatedProfile = profile
        } else if let voltage = reading.adapterVoltageMillivolts,
                  let current = reading.adapterCurrentMilliamps, voltage > 0 {
            reading.negotiatedProfile = AdapterPDProfile(
                index: -1, voltageMillivolts: voltage, currentMilliamps: current)
        }
        if let watts = int("Watts", in: adapter) {
            reading.adapterRatedWatts = Double(watts)
        } else {
            reading.adapterRatedWatts = reading.negotiatedProfile?.watts
                ?? reading.adapterCeilingWatts
        }
        return reading
    }
}

/// Runtime dlsym reader for powerd (IOKit is private on iOS;
/// nothing is linked). Returns nil dictionaries when the
/// symbols or data are unavailable — never invented numbers.
enum BatteryPowerReader {
    private typealias CopyAdapterFn = @convention(c) () -> Unmanaged<CFDictionary>?
    private typealias CopyInfoFn = @convention(c) () -> Unmanaged<CFTypeRef>?
    private typealias CopyListFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias DescriptionFn =
        @convention(c) (CFTypeRef, CFTypeRef) -> Unmanaged<CFDictionary>?

    static func read() -> BatteryPowerReading {
        var adapter: [String: Any]?
        var powerSource: [String: Any]?
        if let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) {
            func sym<T>(_ name: String, _ type: T.Type) -> T? {
                dlsym(handle, name).map { unsafeBitCast($0, to: type) }
            }
            if let copyAdapter = sym("IOPSCopyExternalPowerAdapterDetails", CopyAdapterFn.self) {
                adapter = copyAdapter()?.takeRetainedValue() as? [String: Any]
            }
            if let copyInfo = sym("IOPSCopyPowerSourcesInfo", CopyInfoFn.self),
               let copyList = sym("IOPSCopyPowerSourcesList", CopyListFn.self),
               let description = sym("IOPSGetPowerSourceDescription", DescriptionFn.self),
               let blob = copyInfo()?.takeRetainedValue(),
               let list = copyList(blob)?.takeRetainedValue() as? [CFTypeRef],
               let first = list.first {
                powerSource = description(blob, first)?.takeUnretainedValue() as? [String: Any]
            }
        }
        var reading = BatteryPowerParser.parse(adapter: adapter, powerSource: powerSource)
        let telemetry = PowerTelemetry.read()
        if let sample = telemetry.batterySamples.first {
            reading.cellPowerWatts = sample.computedPowerWatts
            reading.cellTemperatureCelsius = sample.temperatureCelsius
            reading.trueHealthPercent = sample.trueHealthPercent
            reading.cycleCount = sample.cycleCount
            if reading.percent == nil {
                reading.percent = sample.levelPercent.map { Int($0.rounded()) }
            }
        }
        if !telemetry.accessible {
            reading.powerlogMessage = telemetry.message
        }
        return reading
    }
}

/// In-page sampling history (while the page is open): cell
/// power samples with a trapezoidal energy estimate. Pure and
/// bounded; abnormal values are dropped, not smoothed over.
struct BatteryPowerHistory: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        let at: Date
        let cellPowerWatts: Double
        let percent: Int?
    }

    private(set) var samples: [Sample] = []
    static let capacity = 240
    /// Plausible cell-power window for phones/tablets.
    static let plausibleWatts = -60.0...60.0

    mutating func append(_ reading: BatteryPowerReading, at date: Date = Date()) {
        guard let watts = reading.cellPowerWatts,
              Self.plausibleWatts.contains(watts) else { return }
        samples.append(Sample(at: date, cellPowerWatts: watts, percent: reading.percent))
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
    }

    var averageWatts: Double? {
        guard !samples.isEmpty else { return nil }
        return samples.map(\.cellPowerWatts).reduce(0, +) / Double(samples.count)
    }

    var peakWatts: Double? { samples.map(\.cellPowerWatts).max() }

    /// Trapezoidal watt-hours over the sampled window.
    var energyWattHours: Double? {
        guard samples.count >= 2 else { return nil }
        var wattSeconds = 0.0
        for (previous, current) in zip(samples, samples.dropFirst()) {
            let dt = current.at.timeIntervalSince(previous.at)
            guard dt > 0, dt < 600 else { continue }
            wattSeconds += (previous.cellPowerWatts + current.cellPowerWatts) / 2 * dt
        }
        return wattSeconds / 3600
    }
}

/// Charging-rate presentation model (ChargeSpeed/MiniWatts
/// method): real cell watts when the sensor/powerlog provides
/// them; otherwise an explicitly-labelled estimate from the
/// observed percent change — never presented as real watts.
/// ChargeSpeed (gregsramblings/ios-charging-monitor, MIT) is
/// credited for the PMU-sensor approach; no code is copied.
enum ChargingRateSource: Equatable, Sendable {
    case realWatts(Double)
    case estimatePercentPerHour(Double)
    case unavailable
}

enum ChargingRate {
    static func source(reading: BatteryPowerReading,
                       history: BatteryPowerHistory) -> ChargingRateSource {
        if let watts = reading.cellPowerWatts,
           BatteryPowerHistory.plausibleWatts.contains(watts) {
            return .realWatts(watts)
        }
        if let rate = percentPerHour(history: history) {
            return .estimatePercentPerHour(rate)
        }
        return .unavailable
    }

    /// Observed charge-level slope; needs a real percent change
    /// over at least 60 seconds, otherwise nil (no guessing).
    static func percentPerHour(history: BatteryPowerHistory) -> Double? {
        let points = history.samples.compactMap { sample in
            sample.percent.map { (at: sample.at, percent: $0) }
        }
        guard let first = points.first, let last = points.last else { return nil }
        let seconds = last.at.timeIntervalSince(first.at)
        let delta = Double(last.percent - first.percent)
        guard seconds >= 60, delta != 0 else { return nil }
        return delta / seconds * 3600
    }
}
