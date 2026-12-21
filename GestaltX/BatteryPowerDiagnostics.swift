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
    /// Cell-side values: IOKit AppleSmartBattery registry first,
    /// powerlog (existing PowerTelemetry) as fallback.
    var cellPowerWatts: Double?
    var cellVoltageMillivolts: Int?
    var cellAmperageMilliamps: Int?
    /// PowerTelemetryData.SystemPowerIn (adapter input, mW→W),
    /// when the registry provides it. Distinct from cell power.
    var systemPowerInWatts: Double?
    var cellTemperatureCelsius: Double?
    var trueHealthPercent: Double?
    var cycleCount: Int?
    /// Where cell values came from: "registry" / "powerlog" / nil.
    var cellSource: String?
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

extension BatteryPowerParser {
    /// Signed value from a registry number. Amperage is stored
    /// two's-complement; a huge unsigned value is a small
    /// negative current, not a real reading.
    static func signedInt(_ key: String, in dict: [String: Any]?) -> Int? {
        guard let number = dict?[key] as? NSNumber else { return nil }
        return Int(Int64(bitPattern: number.uint64Value))
    }

    /// Pure parse of the AppleSmartBattery IORegistry property
    /// dictionary (iOS keys: Voltage/AppleRawBatteryVoltage mV,
    /// InstantAmperage/Amperage mA signed, Temperature in
    /// hundredths °C, capacities mAh, CurrentCapacity percent).
    /// Merges into `reading`; existing values are only filled,
    /// never overwritten with nil. Returns true when any
    /// cell-side value was read.
    @discardableResult
    static func mergeSmartBattery(_ dict: [String: Any]?,
                                  into reading: inout BatteryPowerReading) -> Bool {
        guard let dict else { return false }
        var got = false
        let voltage = signedInt("AppleRawBatteryVoltage", in: dict)
            ?? signedInt("Voltage", in: dict)
        let amperage = signedInt("InstantAmperage", in: dict)
            ?? signedInt("Amperage", in: dict)
        // Bounds are sanity windows, not measurements: a value
        // outside them is treated as unreadable, never shown.
        // magnitude (not abs) so Int.min cannot trap.
        if let voltage, voltage > 0, voltage < 20_000 {
            reading.cellVoltageMillivolts = voltage
            got = true
        }
        if let amperage, amperage.magnitude < 20_000 {
            reading.cellAmperageMilliamps = amperage
            got = true
        }
        if let v = reading.cellVoltageMillivolts,
           let a = reading.cellAmperageMilliamps {
            reading.cellPowerWatts = Double(v) * Double(a) / 1_000_000
        }
        if let telemetry = dict["PowerTelemetryData"] as? [String: Any],
           let milliwatts = signedInt("SystemPowerIn", in: telemetry),
           milliwatts > 0, milliwatts < 200_000 {
            reading.systemPowerInWatts = Double(milliwatts) / 1000
            got = true
        }
        if let rawTemp = signedInt("Temperature", in: dict), rawTemp != 0,
           rawTemp.magnitude < 100_000 {
            let celsius = rawTemp.magnitude > 120 ? Double(rawTemp) / 100 : Double(rawTemp)
            if (-20...80).contains(celsius) {
                reading.cellTemperatureCelsius = celsius
                got = true
            }
        }
        if let cycles = signedInt("CycleCount", in: dict),
           cycles >= 0, cycles < 100_000 {
            reading.cycleCount = cycles
            got = true
        }
        if let rawMax = signedInt("AppleRawMaxCapacity", in: dict),
           let design = signedInt("DesignCapacity", in: dict),
           rawMax > 0, design > 0, rawMax < 100_000, design < 100_000 {
            let health = Double(rawMax) / Double(design) * 100
            if (1...150).contains(health) {
                reading.trueHealthPercent = health
                got = true
            }
        }
        if reading.percent == nil,
           let capacity = signedInt("CurrentCapacity", in: dict),
           (0...100).contains(capacity) {
            reading.percent = capacity
        }
        if got { reading.cellSource = "registry" }
        return got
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
        // Cell-side truth first from the AppleSmartBattery
        // registry (readable without the powerlog SystemGroup
        // container, which a normally-signed app cannot open —
        // that is why 58000050 showed no real watts on device).
        BatteryPowerParser.mergeSmartBattery(smartBatteryProperties(), into: &reading)
        let telemetry = PowerTelemetry.read()
        if let sample = telemetry.batterySamples.first {
            if reading.cellPowerWatts == nil {
                reading.cellPowerWatts = sample.computedPowerWatts
                if reading.cellPowerWatts != nil { reading.cellSource = "powerlog" }
            }
            if reading.cellTemperatureCelsius == nil {
                reading.cellTemperatureCelsius = sample.temperatureCelsius
            }
            if reading.trueHealthPercent == nil {
                reading.trueHealthPercent = sample.trueHealthPercent
            }
            if reading.cycleCount == nil {
                reading.cycleCount = sample.cycleCount
            }
            if reading.percent == nil {
                reading.percent = sample.levelPercent.map { Int($0.rounded()) }
            }
        }
        if !telemetry.accessible, reading.cellSource == nil {
            reading.powerlogMessage = telemetry.message
        }
        return reading
    }

    // Raw-pointer signatures on purpose: IOServiceGetMatchingService
    // CONSUMES the matching dictionary (releases the caller's +1).
    // Passing an ARC-owned CFDictionary from Swift therefore
    // over-releases it when the Swift variable goes out of scope —
    // the 58000051 charging-page crash on device. Keeping every CF
    // object as an opaque pointer makes ownership explicit: the
    // matching dict's only release is IOKit's consumption, and the
    // properties dict is taken retained exactly once.
    private typealias MatchingFn =
        @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
    private typealias GetServiceFn =
        @convention(c) (UInt32, UnsafeMutableRawPointer?) -> UInt32
    private typealias CreatePropsFn =
        @convention(c) (UInt32, UnsafeMutablePointer<UnsafeMutableRawPointer?>,
                        UnsafeRawPointer?, UInt32) -> Int32
    private typealias ReleaseFn = @convention(c) (UInt32) -> Int32

    /// Keys actually consumed by the parser. Extracting only
    /// these avoids bridging the whole registry dictionary
    /// (which carries CFData and other non-Swift values) into
    /// [String: Any].
    private static let smartBatteryKeys = [
        "AppleRawBatteryVoltage", "Voltage", "InstantAmperage",
        "Amperage", "Temperature", "CycleCount",
        "AppleRawMaxCapacity", "DesignCapacity", "CurrentCapacity",
    ]

    // The page samples once per second from a detached task;
    // a short cache keeps IOKit off that cadence without
    // visibly staling the watts (percent comes from UIDevice).
    private static let cacheLock = NSLock()
    private static var cachedProps: [String: Any]?
    private static var cachedAt = Date.distantPast
    private static let cacheTTL: TimeInterval = 2

    /// AppleSmartBattery IORegistry properties via dlsym (IOKit
    /// is not linked). nil when the service or symbols are
    /// unavailable — callers fall back, never invent. Every
    /// step is guarded; any failure returns nil, never crashes.
    static func smartBatteryProperties() -> [String: Any]? {
        cacheLock.lock()
        if Date().timeIntervalSince(cachedAt) < cacheTTL {
            let cached = cachedProps
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let fresh = readSmartBatteryProperties()
        cacheLock.lock()
        cachedProps = fresh
        cachedAt = Date()
        cacheLock.unlock()
        return fresh
    }

    private static func readSmartBatteryProperties() -> [String: Any]? {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        else { return nil }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let matching = sym("IOServiceMatching", MatchingFn.self),
              let getService = sym("IOServiceGetMatchingService", GetServiceFn.self),
              let createProps = sym("IORegistryEntryCreateCFProperties", CreatePropsFn.self),
              let release = sym("IOObjectRelease", ReleaseFn.self),
              let matchDict = "AppleSmartBattery".withCString({ matching($0) })
        else { return nil }
        // kIOMasterPortDefault / kIOMainPortDefault is 0.
        // getService consumes matchDict; do not release it here.
        let service = getService(0, matchDict)
        guard service != 0 else { return nil }
        defer { _ = release(service) }
        var propsPointer: UnsafeMutableRawPointer?
        // nil allocator == kCFAllocatorDefault.
        let result = createProps(service, &propsPointer, nil, 0)
        guard result == 0, let propsPointer else { return nil }
        let props = Unmanaged<CFDictionary>.fromOpaque(propsPointer)
            .takeRetainedValue() as NSDictionary
        var extracted: [String: Any] = [:]
        for key in smartBatteryKeys {
            if let value = props.object(forKey: key) {
                extracted[key] = value
            }
        }
        if let telemetry = props.object(forKey: "PowerTelemetryData") as? NSDictionary,
           let systemPowerIn = telemetry.object(forKey: "SystemPowerIn") {
            extracted["PowerTelemetryData"] = ["SystemPowerIn": systemPowerIn]
        }
        return extracted.isEmpty ? nil : extracted
    }
}

/// In-page sampling history (while the page is open): cell
/// power samples with a trapezoidal energy estimate. Pure and
/// bounded; abnormal values are dropped, not smoothed over.
struct BatteryPowerHistory: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        let at: Date
        /// nil when no cell sensor was readable that second;
        /// the percent point is still recorded so the labelled
        /// estimate can work (58000050 dropped these samples,
        /// leaving history at 0 and no estimate ever).
        let cellPowerWatts: Double?
        let percent: Int?
    }

    private(set) var samples: [Sample] = []
    /// 30 minutes at one sample per second.
    static let capacity = 1800
    /// Plausible cell-power window for phones/tablets.
    static let plausibleWatts = -60.0...60.0

    mutating func append(_ reading: BatteryPowerReading, at date: Date = Date()) {
        let watts = reading.cellPowerWatts.flatMap {
            Self.plausibleWatts.contains($0) ? $0 : nil
        }
        guard watts != nil || reading.percent != nil else { return }
        samples.append(Sample(at: date, cellPowerWatts: watts, percent: reading.percent))
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
    }

    private var wattSamples: [(at: Date, watts: Double)] {
        samples.compactMap { sample in
            sample.cellPowerWatts.map { (at: sample.at, watts: $0) }
        }
    }

    var averageWatts: Double? {
        let values = wattSamples.map(\.watts)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    var peakWatts: Double? { wattSamples.map(\.watts).max() }

    /// Trapezoidal watt-hours over the sampled window.
    var energyWattHours: Double? {
        let points = wattSamples
        guard points.count >= 2 else { return nil }
        var wattSeconds = 0.0
        for (previous, current) in zip(points, points.dropFirst()) {
            let dt = current.at.timeIntervalSince(previous.at)
            guard dt > 0, dt < 600 else { continue }
            wattSeconds += (previous.watts + current.watts) / 2 * dt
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
