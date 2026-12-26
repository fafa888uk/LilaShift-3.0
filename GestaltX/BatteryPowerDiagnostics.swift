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
//  Cell-side power: HID PMU/charger sensors first (the
//  ChargeSpeed/MiniWatts method — on iOS the sandbox filters
//  the battery registry to two keys, so AppleSmartBattery
//  registry watts are a macOS-only path; verified on device
//  58000052: registry read nothing), registry second,
//  powerlog last. HID approach credited to ChargeSpeed
//  (gregsramblings/ios-charging-monitor, MIT) and MiniWatts
//  (Apache-2.0); implementation below is LilaShift's own. Adapter voltage ×
//  current is the negotiated ceiling, not a live measurement,
//  and is labelled as such. Widgets and Live Activities
//  are not included (extension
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
    /// Only a complete pair from one sample can supply cell power.
    /// Priority: HID, registry, then a recent powerlog row.
    var cellPowerWatts: Double?
    var cellVoltageMillivolts: Int?
    var cellAmperageMilliamps: Int?
    /// PowerTelemetryData.SystemPowerIn (adapter input, mW→W),
    /// when the registry provides it. Distinct from cell power.
    var systemPowerInWatts: Double?
    var cellTemperatureCelsius: Double?
    var trueHealthPercent: Double?
    var cycleCount: Int?
    /// Actual full-charge capacity and design capacity in mAh,
    /// from the same registry values the health ratio is
    /// computed from (roadmap batch 2 item 17: the page showed
    /// the ratio but never the capacities themselves).
    var fullChargeCapacityMilliampHours: Int?
    var designCapacityMilliampHours: Int?
    struct HistoricalPower: Equatable, Sendable {
        let at: Date
        let watts: Double
    }
    var historicalPower: HistoricalPower?
    var cellSampledAt: Date?
    var percentSampledAt: Date?
    /// Provenance of cell watts only, never temperature or adapter input.
    var cellSource: String?
    var powerlogMessage: String?
    /// Percent provenance: "powerd" / "registry-raw" / "registry" / "powerlog".
    /// powerd and UIDevice both report a smoothed level that
    /// can sit ~2 points above the status bar (UIDevice is
    /// 5%-granular: 88% shows as 90%); labelled on the page.
    var percentSource: String?
    /// Human-readable read diagnostic: which path failed
    /// where, so one device screenshot can pin the cause.
    var diagnostic: String?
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
        if reading.percent != nil { reading.percentSource = "powerd" }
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

    /// Keep the pair and its provenance together. Neither half can be
    /// borrowed from another channel (or a previous poll of this one).
    private static func acceptPair(voltage: Int, amperage: Int, watts: Double,
                                   source: String, at: Date, into reading: inout BatteryPowerReading) {
        guard (1..<20_000).contains(voltage), amperage.magnitude < 20_000,
              BatteryPowerHistory.plausibleWatts.contains(watts) else { return }
        reading.cellVoltageMillivolts = voltage
        reading.cellAmperageMilliamps = amperage
        reading.cellPowerWatts = watts
        reading.cellSource = source
        reading.cellSampledAt = at
    }

    /// Pure parse of the AppleSmartBattery IORegistry property
    /// dictionary (iOS keys: Voltage/AppleRawBatteryVoltage mV,
    /// InstantAmperage/Amperage mA signed, Temperature in
    /// hundredths °C, capacities mAh, CurrentCapacity percent).
    /// Keep an already valid HID pair even when the registry is available.
    @discardableResult
    static func mergeSmartBattery(_ dict: [String: Any]?, sampledAt: Date = Date(),
                                  into reading: inout BatteryPowerReading) -> Bool {
        guard let dict else { return false }
        var got = false
        let voltage = ["AppleRawBatteryVoltage", "Voltage"]
            .compactMap { signedInt($0, in: dict) }.first { (1..<20_000).contains($0) }
        let amperage = ["InstantAmperage", "Amperage"]
            .compactMap { signedInt($0, in: dict) }.first { $0.magnitude < 20_000 }
        if let voltage, let amperage, reading.cellSource != "hid" {
            acceptPair(voltage: voltage, amperage: amperage,
                       watts: Double(voltage) * Double(amperage) / 1_000_000,
                       source: "registry", at: sampledAt, into: &reading)
            got = reading.cellSource == "registry"
        }
        if reading.systemPowerInWatts == nil,
           let telemetry = dict["PowerTelemetryData"] as? [String: Any],
           let milliwatts = signedInt("SystemPowerIn", in: telemetry),
           milliwatts > 0, milliwatts < 200_000 {
            reading.systemPowerInWatts = Double(milliwatts) / 1000
            got = true
        }
        if reading.cellTemperatureCelsius == nil,
           let rawTemp = signedInt("Temperature", in: dict), rawTemp != 0,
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
            reading.fullChargeCapacityMilliampHours = rawMax
            reading.designCapacityMilliampHours = design
            let health = Double(rawMax) / Double(design) * 100
            if (1...150).contains(health) {
                reading.trueHealthPercent = health
                got = true
            }
        }
        if let rawCurrent = signedInt("AppleRawCurrentCapacity", in: dict),
           let rawMax = signedInt("AppleRawMaxCapacity", in: dict),
           rawCurrent > 0, rawMax > 0, rawCurrent <= rawMax, rawMax < 100_000 {
            // Raw gauge ratio is the closest to the status bar.
            reading.percent = Int((Double(rawCurrent) / Double(rawMax) * 100).rounded())
            reading.percentSource = "registry-raw"
            reading.percentSampledAt = sampledAt
        } else if reading.percent == nil,
           let capacity = signedInt("CurrentCapacity", in: dict),
           (0...100).contains(capacity) {
            reading.percent = capacity
            reading.percentSource = "registry"
            reading.percentSampledAt = sampledAt
        }
        return got
    }
}


extension BatteryPowerParser {
    /// Pure merge of HID PMU/charger sensor values keyed by
    /// SMC key (volts/amps/°C). VQ0u×IQ0u = USB-C input,
    /// IQ0B×VQ0l = into the cell, TG0B = gas-gauge temp.
    /// Out-of-window values are dropped, never shown.
    @discardableResult
    static func mergeHIDSensors(_ sensors: [String: Double], sampledAt: Date = Date(),
                                into reading: inout BatteryPowerReading) -> Bool {
        func sane(_ key: String, _ range: ClosedRange<Double>) -> Double? {
            sensors[key].flatMap { $0.isFinite && range.contains($0) ? $0 : nil }
        }
        var got = false
        let cellVolts = sane("VQ0l", 2.5...5.5) ?? sane("VP0u", 2.5...5.5)
        let cellAmps = sane("IQ0B", -10...10)
        // HID uses zero current as a placeholder. Keep fallback available.
        if let cellVolts, let cellAmps, cellAmps != 0 {
            acceptPair(voltage: Int((cellVolts * 1000).rounded()),
                       amperage: Int((cellAmps * 1000).rounded()), watts: cellVolts * cellAmps,
                       source: "hid", at: sampledAt, into: &reading)
            got = true
        }
        if let inVolts = sane("VQ0u", 3...30), let inAmps = sane("IQ0u", -10...10),
           inAmps != 0 {
            reading.systemPowerInWatts = inVolts * inAmps
            got = true
        }
        if reading.cellTemperatureCelsius == nil,
           let temp = sane("TG0B", -20...80) ?? sane("TG0C", -20...80) {
            reading.cellTemperatureCelsius = temp
            got = true
        }
        return got
    }

    /// A poll is not a new observation. Allow at most one minute of
    /// logging latency; older measurements are labelled as history only.
    static let logFreshness: TimeInterval = 60

    static func mergePowerlog(_ sample: BatteryTelemetrySample, now: Date,
                              into reading: inout BatteryPowerReading) {
        let age = now.timeIntervalSince(sample.timestamp)
        guard age.isFinite, age >= 0 else { return }
        if let v = sample.voltagemV, (1..<20_000).contains(v),
           let a = sample.amperagemA, a.magnitude < 20_000,
           let watts = sample.computedPowerWatts, BatteryPowerHistory.plausibleWatts.contains(watts) {
            if age > logFreshness {
                reading.historicalPower = .init(at: sample.timestamp, watts: watts)
            } else if reading.cellPowerWatts == nil {
                acceptPair(voltage: v, amperage: a, watts: watts, source: "powerlog",
                           at: sample.timestamp, into: &reading)
            }
        }
        guard age <= logFreshness else { return }
        if reading.cellTemperatureCelsius == nil, let celsius = sample.temperatureCelsius,
           (-20...80).contains(celsius) {
            reading.cellTemperatureCelsius = celsius
        }
        if reading.trueHealthPercent == nil { reading.trueHealthPercent = sample.trueHealthPercent }
        if reading.cycleCount == nil { reading.cycleCount = sample.cycleCount }
        if reading.percent == nil, let level = sample.levelPercent, (0...100).contains(level) {
            reading.percent = Int(level.rounded())
            reading.percentSource = "powerlog"
            reading.percentSampledAt = sample.timestamp
        }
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
        // Cell-side truth first from HID PMU/charger sensors:
        // on iOS the sandbox filters the battery registry to
        // two keys (58000052 on device: registry read nothing,
        // no crash), and the powerlog SystemGroup container
        // cannot be opened by a normally-signed app either.
        // Registry stays as second path (macOS-style layouts,
        // BatteryData nesting, alternate service names).
        var diag: [String] = []
        let hid = HIDSensors.read()
        BatteryPowerParser.mergeHIDSensors(hid.values, into: &reading)
        diag.append(hid.diagnostic)
        let registry = smartBatteryProperties()
        let registryGot = BatteryPowerParser.mergeSmartBattery(
            registry.props, sampledAt: registry.at, into: &reading)
        if !registryGot { diag.append(registry.diagnostic) }
        reading.diagnostic = diag.joined(separator: "；")
        let telemetry = PowerTelemetry.read()
        if let sample = telemetry.batterySamples.first {
            BatteryPowerParser.mergePowerlog(sample, now: Date(), into: &reading)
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
        "AppleRawMaxCapacity", "AppleRawCurrentCapacity",
        "DesignCapacity", "CurrentCapacity",
    ]

    // The page samples once per second from a detached task;
    // a short cache keeps IOKit off that cadence without
    // visibly staling the watts (percent comes from UIDevice).
    private static let cacheLock = NSLock()
    private static var cachedProps: (props: [String: Any]?, diagnostic: String)?
    private static var cachedAt = Date.distantPast
    private static let cacheTTL: TimeInterval = 2

    /// AppleSmartBattery IORegistry properties via dlsym (IOKit
    /// is not linked). nil when the service or symbols are
    /// unavailable — callers fall back, never invent. Every
    /// step is guarded; any failure returns nil, never crashes.
    static func smartBatteryProperties()
        -> (props: [String: Any]?, diagnostic: String, at: Date) {
        cacheLock.lock()
        let age = Date().timeIntervalSince(cachedAt)
        if age >= 0, age < cacheTTL, let cached = cachedProps {
            let stamp = cachedAt
            cacheLock.unlock()
            return (cached.props, cached.diagnostic, stamp)
        }
        cacheLock.unlock()
        let fresh = readSmartBatteryProperties()
        let stamp = Date()
        cacheLock.lock()
        cachedProps = fresh
        cachedAt = stamp
        cacheLock.unlock()
        return (fresh.props, fresh.diagnostic, stamp)
    }

    /// Service names tried in order. AppleSmartBattery is the
    /// macOS name; iOS publishes IOPMPowerSource (sandbox-
    /// filtered) and, on some builds, AppleSmartBatteryManager
    /// / AppleARMPMUCharger. First service yielding a usable
    /// voltage or current key wins; every attempt is reported
    /// in the diagnostic so a screenshot pins the failure.
    private static let registryServiceNames = [
        "AppleSmartBattery", "IOPMPowerSource",
        "AppleSmartBatteryManager", "AppleARMPMUCharger",
    ]

    private static func readSmartBatteryProperties()
        -> (props: [String: Any]?, diagnostic: String) {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        else { return (nil, "注册表：IOKit 加载失败") }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let matching = sym("IOServiceMatching", MatchingFn.self),
              let getService = sym("IOServiceGetMatchingService", GetServiceFn.self),
              let createProps = sym("IORegistryEntryCreateCFProperties", CreatePropsFn.self),
              let release = sym("IOObjectRelease", ReleaseFn.self)
        else { return (nil, "注册表：IOKit 符号缺失") }
        var notes: [String] = []
        for name in registryServiceNames {
            guard let matchDict = name.withCString({ matching($0) }) else {
                notes.append("\(name)：匹配字典创建失败")
                continue
            }
            // kIOMasterPortDefault / kIOMainPortDefault is 0.
            // getService consumes matchDict; do not release it.
            let service = getService(0, matchDict)
            guard service != 0 else {
                notes.append("\(name)：服务未找到")
                continue
            }
            var propsPointer: UnsafeMutableRawPointer?
            let result = createProps(service, &propsPointer, nil, 0)
            _ = release(service)
            guard result == 0, let propsPointer else {
                notes.append("\(name)：属性读取失败（错误码 \(result)）")
                continue
            }
            let props = Unmanaged<CFDictionary>.fromOpaque(propsPointer)
                .takeRetainedValue() as NSDictionary
            var extracted: [String: Any] = [:]
            // Top level first, then BatteryData nesting (newer
            // layouts moved capacity/temperature one level down).
            let scopes: [NSDictionary] = [props] +
                ((props.object(forKey: "BatteryData") as? NSDictionary).map { [$0] } ?? [])
            for scope in scopes {
                for key in smartBatteryKeys where extracted[key] == nil {
                    if let value = scope.object(forKey: key) {
                        extracted[key] = value
                    }
                }
                if extracted["PowerTelemetryData"] == nil,
                   let telemetry = scope.object(forKey: "PowerTelemetryData") as? NSDictionary,
                   let systemPowerIn = telemetry.object(forKey: "SystemPowerIn") {
                    extracted["PowerTelemetryData"] = ["SystemPowerIn": systemPowerIn]
                }
            }
            let usable = ["AppleRawBatteryVoltage", "Voltage",
                          "InstantAmperage", "Amperage"]
                .contains { extracted[$0] != nil }
            if usable {
                return (extracted, "注册表 \(name)：读到电压/电流键")
            }
            notes.append("\(name)：属性 \(props.count) 键，无电压/电流键（沙盒过滤）")
        }
        return (nil, "注册表：" + notes.joined(separator: "，"))
    }
}


/// HID PMU/charger sensor reader (own implementation of the
/// ChargeSpeed/MiniWatts method, MIT/Apache-2.0 credited in
/// the file header). A sandboxed app may create one
/// IOHIDEventSystemClient; Apple vendor power sensors live on
/// usage page 0xff08 (usage 2 = current A, 3 = voltage V) and
/// temperatures on 0xff00 usage 5. Each service's LocationID
/// is the four-letter SMC key in ASCII (IQ0u, VQ0u, IQ0B…).
/// The client and service list are created once and cached;
/// every step is guarded and failure yields an empty reading
/// plus a diagnostic, never a crash.
enum HIDSensors {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn =
        @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn =
        @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatFn = @convention(c) (CFTypeRef, Int32) -> Double

    private struct Service {
        let ref: CFTypeRef
        let key: String
        let eventType: Int64
    }

    private static let powerEventType: Int64 = 25
    private static let temperatureEventType: Int64 = 15
    private static let wantedKeys: Set<String> = [
        "VQ0u", "IQ0u", "IQ0B", "VQ0l", "VP0u", "TG0B", "TG0C",
    ]

    private static let lock = NSLock()
    private static var client: CFTypeRef?
    private static var services: [Service] = []
    private static var setupDiagnostic = "HID传感器：未初始化"
    private static var copyEventFn: CopyEventFn?
    private static var getFloatFn: GetFloatFn?

    private static func setupIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard client == nil else { return }
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit",
                                  RTLD_NOW) else {
            setupDiagnostic = "HID传感器：IOKit 加载失败"
            return
        }
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let create = sym("IOHIDEventSystemClientCreate", CreateFn.self),
              let setMatching = sym("IOHIDEventSystemClientSetMatching", SetMatchingFn.self),
              let copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServicesFn.self),
              let copyProperty = sym("IOHIDServiceClientCopyProperty", CopyPropertyFn.self),
              let copyEvent = sym("IOHIDServiceClientCopyEvent", CopyEventFn.self),
              let getFloat = sym("IOHIDEventGetFloatValue", GetFloatFn.self)
        else {
            setupDiagnostic = "HID传感器：符号缺失"
            return
        }
        guard let created = create(kCFAllocatorDefault)?.takeRetainedValue() else {
            setupDiagnostic = "HID传感器：客户端创建失败（沙盒拒绝）"
            return
        }
        client = created
        copyEventFn = copyEvent
        getFloatFn = getFloat
        var found: [Service] = []
        let queries: [([String: Any], Int64)] = [
            (["PrimaryUsagePage": 0xff08], powerEventType),
            (["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5], temperatureEventType),
        ]
        for (matching, eventType) in queries {
            setMatching(created, matching as CFDictionary)
            let refs = copyServices(created)?.takeRetainedValue() as? [CFTypeRef] ?? []
            for ref in refs {
                let location = (copyProperty(ref, "LocationID" as CFString)?
                    .takeRetainedValue() as? NSNumber)?.uint32Value ?? 0
                let key = smcKey(location)
                if wantedKeys.contains(key) {
                    found.append(Service(ref: ref, key: key, eventType: eventType))
                }
            }
        }
        services = found
        setupDiagnostic = found.isEmpty
            ? "HID传感器：未发现 PMU 传感器服务"
            : "HID传感器：发现 \(found.count) 个目标传感器"
    }

    private static func smcKey(_ location: UInt32) -> String {
        guard location != 0 else { return "" }
        let bytes = withUnsafeBytes(of: location.bigEndian) { Array($0) }
        guard bytes.allSatisfy({ (32...126).contains($0) }) else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Current sensor values averaged over duplicate services
    /// (newer iOS publishes each key twice; they are one
    /// signal, averaged, never summed).
    static func read() -> (values: [String: Double], diagnostic: String) {
        setupIfNeeded()
        lock.lock()
        let currentServices = services
        let copyEvent = copyEventFn
        let getFloat = getFloatFn
        let setupNote = setupDiagnostic
        lock.unlock()
        guard let copyEvent, let getFloat, !currentServices.isEmpty else {
            return ([:], setupNote)
        }
        var sums: [String: (total: Double, count: Int)] = [:]
        for service in currentServices {
            // Current keys are noisy; average a few fresh reads.
            let reads = (service.key == "IQ0u" || service.key == "IQ0B") ? 4 : 1
            var samples: [Double] = []
            for _ in 0..<reads {
                if let event = copyEvent(service.ref, service.eventType, 0, 0)?
                    .takeRetainedValue() {
                    let value = getFloat(event, Int32(service.eventType << 16))
                    if value.isFinite, abs(value) < 1000 { samples.append(value) }
                }
            }
            guard !samples.isEmpty else { continue }
            let mean = samples.reduce(0, +) / Double(samples.count)
            var entry = sums[service.key] ?? (0, 0)
            entry.total += mean
            entry.count += 1
            sums[service.key] = entry
        }
        let values = sums.mapValues { $0.total / Double($0.count) }
        if values.isEmpty {
            return ([:], setupNote + "，但读数为空")
        }
        let detail = ["VQ0u", "IQ0u", "IQ0B", "VQ0l"]
            .compactMap { key in values[key].map { "\(key)=\(String(format: "%.2f", $0))" } }
            .joined(separator: " ")
        return (values, setupNote + (detail.isEmpty ? "" : "（\(detail)）"))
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
        let percentAt: Date
    }

    private(set) var samples: [Sample] = []
    private var lastPowerTime: Date?
    private var lastPercentTime: Date?
    /// 30 minutes at one sample per second.
    static let capacity = 1800
    /// Plausible cell-power window for phones/tablets.
    static let plausibleWatts = -60.0...60.0

    mutating func append(_ reading: BatteryPowerReading, at date: Date = Date()) {
        let powerTime = reading.cellSampledAt ?? date
        let percentTime = reading.percentSampledAt ?? date
        // Re-reading a log row creates a different UUID, not a new
        // measurement. Live percentages may still advance independently.
        func isNew(_ time: Date, after previous: Date?, isLog: Bool) -> Bool {
            let age = date.timeIntervalSince(time)
            return age.isFinite && age >= 0 && (!isLog || age <= BatteryPowerParser.logFreshness)
                && (previous.map { time > $0 } ?? true)
        }
        let watts = reading.cellPowerWatts.flatMap { value -> Double? in
            guard Self.plausibleWatts.contains(value),
                  isNew(powerTime, after: lastPowerTime, isLog: reading.cellSource == "powerlog")
            else { return nil }
            return value
        }
        let percent = reading.percent.flatMap { value -> Int? in
            guard (0...100).contains(value),
                  isNew(percentTime, after: lastPercentTime, isLog: reading.percentSource == "powerlog")
            else { return nil }
            return value
        }
        guard watts != nil || percent != nil else { return }
        if watts != nil { lastPowerTime = powerTime }
        if percent != nil { lastPercentTime = percentTime }
        samples.append(Sample(at: watts == nil ? percentTime : powerTime,
                              cellPowerWatts: watts, percent: percent, percentAt: percentTime))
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
            sample.percent.map { (at: sample.percentAt, percent: $0) }
        }
        guard let first = points.first, let last = points.last else { return nil }
        let seconds = last.at.timeIntervalSince(first.at)
        let delta = Double(last.percent - first.percent)
        guard seconds >= 60, delta != 0 else { return nil }
        return delta / seconds * 3600
    }
}

/// Long-term battery health trend (roadmap batch 2 item 17):
/// one snapshot per day of the true-health percentage and the
/// cycle count, kept on-device in UserDefaults. Recording is
/// deliberately boring — same-day refreshes replace the day's
/// snapshot, nothing is uploaded, and a day with no readable
/// health value leaves no row (no guessing, no interpolation).
enum BatteryHealthHistory {
    struct Snapshot: Codable, Equatable, Sendable {
        var day: String
        var healthPercent: Double
        var cycleCount: Int?
        var fullChargeCapacityMilliampHours: Int?
    }

    private static let key = "battery.healthHistory.v1"
    private static let cap = 180

    static func load(from defaults: UserDefaults = .standard) -> [Snapshot] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([Snapshot].self, from: data)
        else { return [] }
        return decoded
    }

    static func record(_ reading: BatteryPowerReading,
                       now: Date = Date(),
                       defaults: UserDefaults = .standard) {
        guard let health = reading.trueHealthPercent else { return }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: now)
        var snapshots = load(from: defaults)
        let snapshot = Snapshot(
            day: day, healthPercent: health,
            cycleCount: reading.cycleCount,
            fullChargeCapacityMilliampHours: reading.fullChargeCapacityMilliampHours)
        if let index = snapshots.firstIndex(where: { $0.day == day }) {
            snapshots[index] = snapshot
        } else {
            snapshots.append(snapshot)
        }
        snapshots.sort { $0.day < $1.day }
        if snapshots.count > cap { snapshots.removeFirst(snapshots.count - cap) }
        if let data = try? JSONEncoder().encode(snapshots) {
            defaults.set(data, forKey: key)
        }
    }
}
