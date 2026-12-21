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
    /// Percent provenance: "powerd" / "registry-raw" / nil.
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
        if let rawCurrent = signedInt("AppleRawCurrentCapacity", in: dict),
           let rawMax = signedInt("AppleRawMaxCapacity", in: dict),
           rawCurrent > 0, rawMax > 0, rawCurrent <= rawMax, rawMax < 100_000 {
            // Raw gauge ratio is the closest to the status bar.
            reading.percent = Int((Double(rawCurrent) / Double(rawMax) * 100).rounded())
            reading.percentSource = "registry-raw"
        } else if reading.percent == nil,
           let capacity = signedInt("CurrentCapacity", in: dict),
           (0...100).contains(capacity) {
            reading.percent = capacity
            reading.percentSource = "registry"
        }
        if got, reading.cellSource == nil { reading.cellSource = "registry" }
        return got
    }
}


extension BatteryPowerParser {
    /// Pure merge of HID PMU/charger sensor values keyed by
    /// SMC key (volts/amps/°C). VQ0u×IQ0u = USB-C input,
    /// IQ0B×VQ0l = into the cell, TG0B = gas-gauge temp.
    /// Out-of-window values are dropped, never shown.
    @discardableResult
    static func mergeHIDSensors(_ sensors: [String: Double],
                                into reading: inout BatteryPowerReading) -> Bool {
        func sane(_ key: String, _ range: ClosedRange<Double>) -> Double? {
            sensors[key].flatMap { $0.isFinite && range.contains($0) ? $0 : nil }
        }
        var got = false
        let cellVolts = sane("VQ0l", 2.5...5.5) ?? sane("VP0u", 2.5...5.5)
        let cellAmps = sane("IQ0B", -10...10)
        if let cellVolts {
            reading.cellVoltageMillivolts = Int((cellVolts * 1000).rounded())
            got = true
        }
        if let cellAmps {
            reading.cellAmperageMilliamps = Int((cellAmps * 1000).rounded())
            // A lone 0 A (unplugged / no sensor) is not proof
            // the HID path produced a usable reading.
            if cellAmps != 0 { got = true }
        }
        if let cellVolts, let cellAmps, cellAmps != 0 {
            reading.cellPowerWatts = cellVolts * cellAmps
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
        if got { reading.cellSource = "hid" }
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
        let registryGot = BatteryPowerParser.mergeSmartBattery(registry.props, into: &reading)
        if !registryGot { diag.append(registry.diagnostic) }
        reading.diagnostic = diag.joined(separator: "；")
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
        -> (props: [String: Any]?, diagnostic: String) {
        cacheLock.lock()
        if Date().timeIntervalSince(cachedAt) < cacheTTL, let cached = cachedProps {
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
