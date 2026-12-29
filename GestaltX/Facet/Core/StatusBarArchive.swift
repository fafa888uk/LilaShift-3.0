// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarArchive.swift
//  iOS 27+ ``StatusBarOverrides.archive`` writer.
//
//  Starting with iOS 27 SpringBoard reads an NSKeyedArchiver binary plist from
//  /var/mobile/Library/SpringBoard/StatusBarOverrides.archive via
//  SBSystemStatusStatusBarOverridesArchiver, storing an
//  _SBSystemStatusStatusBarOverridesArchiveRecord whose statusBarData is a full
//  STStatusBarData (cellular, clock, battery, Wi-Fi, back navigation).
//
//  The archive must be a *binary* plist: the same graph as XML unarchives the
//  strings fine but SpringBoard normalises its numeric fields to 0.
//
//  Layout and defaults follow iOS 27 SystemStatus.framework & GoldensHQ/GoldenNugget.
//

import Foundation
import Darwin

enum StatusBarArchive {
    static let path = "/private/var/mobile/Library/SpringBoard/StatusBarOverrides.archive"

    private static let cellularChain = [
        "STStatusBarDataCellularEntry",
        "STStatusBarDataNetworkEntry",
        "STStatusBarDataIntegerEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let wifiChain = [
        "STStatusBarDataWifiEntry",
        "STStatusBarDataNetworkEntry",
        "STStatusBarDataIntegerEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let batteryChain = [
        "STStatusBarDataBatteryEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let stringChain = [
        "STStatusBarDataStringEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let entryChain = [
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let boolEntryChain = [
        "STStatusBarDataBoolEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let locationChain = [
        "STStatusBarDataLocationEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let quietModeChain = [
        "STStatusBarDataQuietModeEntry",
        "STStatusBarDataBoolImageEntry",
        "STStatusBarDataImageEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let bluetoothChain = [
        "STStatusBarDataBluetoothEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static let tetheringChain = [
        "STStatusBarDataTetheringEntry",
        "STStatusBarDataEntry",
        "NSObject",
    ]

    private static func classDef(_ name: String, _ chain: [String]) -> BPValue {
        .dict([
            ("$classname", .string(name)),
            ("$classes", .array(chain.map { .string($0) })),
        ])
    }

    /// Builds the binary archive from a full `StatusBarConfig`.
    static func data(from config: StatusBarConfig) -> Data? {
        var objects: [BPValue] = [.string("$null")]
        func add(_ value: BPValue) -> Int {
            objects.append(value)
            return objects.count - 1
        }

        var dataPairs: [(String, BPValue)] = []
        var rootPairs: [(String, BPValue)] = []
        let rootIndex = add(.dict([]))
        let dataIndex = add(.dict([]))
        rootPairs.append(("statusBarData", .uid(dataIndex)))

        var classCache: [String: Int] = [:]
        func classUID(_ name: String, _ chain: [String]) -> BPValue {
            if let existing = classCache[name] { return .uid(existing) }
            let idx = add(classDef(name, chain))
            classCache[name] = idx
            return .uid(idx)
        }

        func addCellular(_ carrier: String?, badge: String? = nil, bars: Int?, type: Int = 0, enabled: Bool = true) -> Int {
            let clamped = max(0, min(5, bars ?? 4))
            let clampedType = max(0, min(15, type))
            let textRef: BPValue
            if let carrier, !carrier.isEmpty {
                textRef = .uid(add(.string(String(carrier.prefix(64)))))
            } else {
                textRef = .uid(0)
            }
            // SIM badge label: a real string when set; $null when
            // the badge override is on with empty text (hides the
            // carrier-supplied badge) or not overridden at all.
            let badgeRef: BPValue
            if let badge, !badge.isEmpty {
                badgeRef = .uid(add(.string(String(badge.prefix(64)))))
            } else {
                badgeRef = .uid(0)
            }
            let pairs: [(String, BPValue)] = [
                ("badgeString", badgeRef),
                ("callForwardingEnabled", .bool(false)),
                ("crossfadeString", textRef),
                ("displayRawValue", .int(0)),
                ("displayValue", .int(clamped)),
                ("enabled", .bool(enabled)),
                ("isBootstrapCellular", .bool(false)),
                ("lowDataModeActive", .bool(false)),
                ("numberSharingState", .int(0)),
                ("rawValue", .int(clamped)),
                ("showsSOSWhenDisabled", .bool(false)),
                ("sosAvailable", .bool(false)),
                ("status", .int(5)),
                ("string", textRef),
                ("suffixString", .uid(0)),
                ("type", .int(clampedType)),
                ("wifiCallingEnabled", .bool(false)),
                ("$class", classUID("STStatusBarDataCellularEntry", cellularChain)),
            ]
            return add(.dict(pairs))
        }

        func addStringEntry(_ text: String) -> Int {
            let textIndex = add(.string(String(text.prefix(64))))
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(true)),
                ("stringValue", .uid(textIndex)),
                ("$class", classUID("STStatusBarDataStringEntry", stringChain)),
            ]
            return add(.dict(pairs))
        }

        func addBattery(_ percent: Int, enabled: Bool = true) -> Int {
            let clamped = max(0, min(100, percent))
            let pairs: [(String, BPValue)] = [
                ("capacity", .int(clamped)),
                ("detailString", .uid(0)),
                ("enabled", .bool(enabled)),
                ("prominentlyShowsDetailString", .int(0)),
                ("saverModeActive", .int(0)),
                ("state", .int(0)),
                ("$class", classUID("STStatusBarDataBatteryEntry", batteryChain)),
            ]
            return add(.dict(pairs))
        }

        func addWifi(_ bars: Int, enabled: Bool = true) -> Int {
            let clamped = max(0, min(3, bars))
            let pairs: [(String, BPValue)] = [
                ("displayRawValue", .int(0)),
                ("displayValue", .int(clamped)),
                ("enabled", .bool(enabled)),
                ("lowDataModeActive", .bool(false)),
                ("rawValue", .int(clamped)),
                ("status", .int(5)),
                ("string", .uid(0)),
                ("type", .int(0)),
                ("$class", classUID("STStatusBarDataWifiEntry", wifiChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(false)),
                ("$class", classUID("STStatusBarDataEntry", entryChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledBoolEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("boolValue", .bool(false)),
                ("enabled", .bool(false)),
                ("$class", classUID("STStatusBarDataBoolEntry", boolEntryChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledLocationEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(false)),
                ("type", .int(0)),
                ("$class", classUID("STStatusBarDataLocationEntry", locationChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledQuietModeEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("boolValue", .bool(false)),
                ("enabled", .bool(false)),
                ("focusName", .uid(0)),
                ("imageName", .uid(0)),
                ("$class", classUID("STStatusBarDataQuietModeEntry", quietModeChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledBluetoothEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("batteryEntry", .uid(0)),
                ("enabled", .bool(false)),
                ("state", .int(0)),
                ("$class", classUID("STStatusBarDataBluetoothEntry", bluetoothChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledStringEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("enabled", .bool(false)),
                ("stringValue", .uid(0)),
                ("$class", classUID("STStatusBarDataStringEntry", stringChain)),
            ]
            return add(.dict(pairs))
        }

        func addDisabledTetheringEntry() -> Int {
            let pairs: [(String, BPValue)] = [
                ("connectionCount", .int(0)),
                ("enabled", .bool(false)),
                ("$class", classUID("STStatusBarDataTetheringEntry", tetheringChain)),
            ]
            return add(.dict(pairs))
        }

        // Line F1 (S-10): hide switches take precedence over the
        // matching value overrides, mirroring the source archive
        // builder — a hidden entry is written disabled instead of
        // the configured value entry.
        if config.hideCellular {
            dataPairs.append(("cellularEntry", .uid(addCellular(nil, bars: nil, type: 0, enabled: false))))
            dataPairs.append(("secondaryCellularEntry", .uid(addCellular(nil, bars: nil, type: 0, enabled: false))))
        } else {
            let hasPrimaryCellular = (config.carrierOn && !config.carrier.isEmpty) || config.gsmOn || config.carrierBadgeOn
            if hasPrimaryCellular {
                let name = config.carrierOn ? config.carrier : nil
                let badge = config.carrierBadgeOn ? config.carrierBadge : nil
                let bars = config.gsmOn ? config.gsmBars : nil
                dataPairs.append(("cellularEntry", .uid(addCellular(name, badge: badge, bars: bars, type: config.cellularType))))
            }
            if (config.secondaryCarrierOn && !config.secondaryCarrier.isEmpty) || config.secondaryGsmOn || config.secondaryCarrierBadgeOn {
                let name = config.secondaryCarrierOn ? config.secondaryCarrier : nil
                let badge = config.secondaryCarrierBadgeOn ? config.secondaryCarrierBadge : nil
                let bars = config.secondaryGsmOn ? config.secondaryGsmBars : nil
                let secondaryType = hasPrimaryCellular ? 0 : config.cellularType
                dataPairs.append(("secondaryCellularEntry", .uid(addCellular(name, badge: badge, bars: bars, type: secondaryType))))
            }
        }
        if config.hideClock {
            let disabled = addDisabledStringEntry()
            dataPairs.append(("timeEntry", .uid(disabled)))
            dataPairs.append(("shortTimeEntry", .uid(disabled)))
        } else if config.timeOn && !config.time.isEmpty {
            let entryIdx = addStringEntry(config.time)
            dataPairs.append(("timeEntry", .uid(entryIdx)))
            dataPairs.append(("shortTimeEntry", .uid(entryIdx)))
        }
        if config.hideBattery {
            dataPairs.append(("mainBatteryEntry", .uid(addBattery(0, enabled: false))))
        } else if config.batteryOn {
            dataPairs.append(("mainBatteryEntry", .uid(addBattery(config.battery))))
        }
        if config.hideWiFi {
            dataPairs.append(("wifiEntry", .uid(addWifi(0, enabled: false))))
        } else if config.wifiOn {
            dataPairs.append(("wifiEntry", .uid(addWifi(config.wifiBars))))
        }
        if config.breadcrumbOn && !config.breadcrumb.isEmpty {
            dataPairs.append(("backNavigationEntry", .uid(addStringEntry(config.breadcrumb))))
        }
        if config.hideVPN {
            dataPairs.append(("vpnEntry", .uid(addDisabledEntry())))
        }
        if config.hideLocation {
            dataPairs.append(("locationEntry", .uid(addDisabledLocationEntry())))
        }
        if config.hideRotationLock {
            dataPairs.append(("rotationLockEntry", .uid(addDisabledEntry())))
        }
        if config.hideAlarm {
            dataPairs.append(("alarmEntry", .uid(addDisabledEntry())))
        }
        if config.hideRingerSilence {
            dataPairs.append(("ringerSilenceEntry", .uid(addDisabledBoolEntry())))
        }
        if config.hideQuietMode {
            dataPairs.append(("quietModeEntry", .uid(addDisabledQuietModeEntry())))
        }
        if config.hideBluetooth {
            dataPairs.append(("bluetoothEntry", .uid(addDisabledBluetoothEntry())))
        }
        if config.hideTethering {
            dataPairs.append(("tetheringEntry", .uid(addDisabledTetheringEntry())))
        }

        dataPairs.append(("$class", classUID("STStatusBarData", ["STStatusBarData", "NSObject"])))
        objects[dataIndex] = .dict(dataPairs)

        let setClass = classUID("NSSet", ["NSSet", "NSObject"])
        rootPairs.append(("suppressedBackgroundActivityIdentifiers",
                          .uid(add(.dict([
                            ("$class", setClass),
                            ("NS.objects", .array([])),
                          ])))))
        rootPairs.append(("$class", classUID(
            "_SBSystemStatusStatusBarOverridesArchiveRecord",
            ["_SBSystemStatusStatusBarOverridesArchiveRecord", "NSObject"])))
        objects[rootIndex] = .dict(rootPairs)

        let archive = BPValue.dict([
            ("$archiver", .string("NSKeyedArchiver")),
            ("$version", .int(100000)),
            ("$top", .dict([("root", .uid(rootIndex))])),
            ("$objects", .array(objects)),
        ])
        let encoded = BinaryPlist.encode(archive)
        return encoded.isEmpty ? nil : encoded
    }

    /// Convenience builder for carrier-only overrides (used by selftests).
    static func data(primaryCarrier: String?, secondaryCarrier: String?,
                     primaryBars: Int?, secondaryBars: Int?) -> Data? {
        var cfg = StatusBarConfig()
        if let primaryCarrier, !primaryCarrier.isEmpty {
            cfg.carrierOn = true
            cfg.carrier = primaryCarrier
        }
        if let secondaryCarrier, !secondaryCarrier.isEmpty {
            cfg.secondaryCarrierOn = true
            cfg.secondaryCarrier = secondaryCarrier
        }
        if let primaryBars {
            cfg.gsmOn = true
            cfg.gsmBars = primaryBars
        }
        if let secondaryBars {
            cfg.secondaryGsmOn = true
            cfg.secondaryGsmBars = secondaryBars
        }
        return data(from: cfg)
    }

    /// Resolve binary UIDs through Foundation without loading SpringBoard classes.
    /// A valid non-cellular archive has two nil names. A decoding failure returns nil.
    static func carrierNames(from data: Data) -> (primary: String?, secondary: String?)? {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(Record.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
        decoder.setClass(BarData.self, forClassName: "STStatusBarData")
        decoder.setClass(Cellular.self, forClassName: "STStatusBarDataCellularEntry")
        let record = decoder.decodeObject(of: Record.self, forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        guard decoder.error == nil, let bar = record?.bar else {
            return nil
        }
        return (bar.primary?.name, bar.secondary?.name)
    }

    /// SIM badge labels stored in an archive, for diagnostics.
    static func cellularBadges(from data: Data) -> (primary: String?, secondary: String?)? {
        guard let bar = decodeBar(from: data) else { return nil }
        return (bar.primary?.badge, bar.secondary?.badge)
    }

    // MARK: - Preflight validation (upstream Facet v0.2.6, 2ab2de0)
    //
    // Cherry-picked from upstream Facet v0.2.6's StatusBarArchive:
    // validateForSystem / validateExactSubclasses and their strict proxy
    // classes, so a malformed archive is refused BEFORE SpringBoard's
    // file is touched. The carrier-badge (badgeString) additions from
    // the same upstream line are carried over in data(from:) above.

    private static let requiredEntryClasses: [String: String] = [
        "cellularEntry": "STStatusBarDataCellularEntry",
        "secondaryCellularEntry": "STStatusBarDataCellularEntry",
        "timeEntry": "STStatusBarDataStringEntry",
        "shortTimeEntry": "STStatusBarDataStringEntry",
        "mainBatteryEntry": "STStatusBarDataBatteryEntry",
        "wifiEntry": "STStatusBarDataWifiEntry",
        "backNavigationEntry": "STStatusBarDataStringEntry",
        "vpnEntry": "STStatusBarDataEntry",
        "locationEntry": "STStatusBarDataLocationEntry",
        "rotationLockEntry": "STStatusBarDataEntry",
        "alarmEntry": "STStatusBarDataEntry",
        "ringerSilenceEntry": "STStatusBarDataBoolEntry",
        "quietModeEntry": "STStatusBarDataQuietModeEntry",
        "bluetoothEntry": "STStatusBarDataBluetoothEntry",
        "tetheringEntry": "STStatusBarDataTetheringEntry",
    ]

    /// Pre-flight validation executed BEFORE touching SpringBoard's archive file.
    /// Returns nil when valid, or an error reason if malformed / rejected by SystemStatus.
    static func validateForSystem(_ data: Data) -> String? {
        guard data.count >= 64, data.starts(with: Data("bplist00".utf8)) else {
            return "not a binary plist"
        }
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        guard let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: &fmt),
              fmt == .binary,
              let top = raw as? [String: Any],
              (top["$archiver"] as? String) == "NSKeyedArchiver",
              let objects = top["$objects"] as? [Any], !objects.isEmpty else {
            return "binary plist round-trip failed"
        }
        // Reject any STStatusBarData dict containing unknown entry keys.
        let dicts = objects.compactMap { $0 as? [String: Any] }
        let statusDataClassIndices = Set(objects.enumerated().compactMap { idx, obj -> Int? in
            guard let d = obj as? [String: Any],
                  (d["$classname"] as? String) == "STStatusBarData" else { return nil }
            return idx
        })
        guard !statusDataClassIndices.isEmpty else {
            return "missing STStatusBarData class descriptor"
        }
        for d in dicts where d.keys.contains(where: { requiredEntryClasses[$0] != nil }) {
            for k in d.keys where k != "$class" && requiredEntryClasses[k] == nil {
                return "unexpected STStatusBarData key: \(k)"
            }
        }
        // Strict exact-subclass unarchive check (blocks v0.1.4 wrong-subclass crashes on all platforms).
        if let subclassErr = validateExactSubclasses(data) {
            return subclassErr
        }
        guard decodeBar(from: data) != nil else {
            return "projection unarchive check failed"
        }
        #if os(iOS)
        _ = dlopen("/System/Library/PrivateFrameworks/SystemStatus.framework/SystemStatus", RTLD_LAZY)
        if let stDataClass = NSClassFromString("STStatusBarData") {
            guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
                return "NSKeyedUnarchiver init failed"
            }
            decoder.requiresSecureCoding = true
            decoder.decodingFailurePolicy = .setErrorAndReturn
            LiveSystemStatusRecord.statusBarDataClass = stDataClass
            decoder.setClass(LiveSystemStatusRecord.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
            let rec = decoder.decodeObject(of: LiveSystemStatusRecord.self, forKey: NSKeyedArchiveRootObjectKey)
            decoder.finishDecoding()
            if let err = decoder.error {
                return "SystemStatus rejected archive: \(err.localizedDescription)"
            }
            guard let stObj = rec?.statusBarData as? NSObject else {
                return "SystemStatus decoded nil STStatusBarData"
            }
            for (key, expectedClass) in requiredEntryClasses {
                if let entry = stObj.value(forKey: key) as? NSObject {
                    let actualClass = NSStringFromClass(type(of: entry))
                    if actualClass != expectedClass {
                        return "SystemStatus subclass mismatch for \(key): expected \(expectedClass), got \(actualClass)"
                    }
                }
            }
        }
        #endif
        return nil
    }

    private static func validateExactSubclasses(_ data: Data) -> String? {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return "strict NSKeyedUnarchiver init failed"
        }
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(StrictRecord.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
        decoder.setClass(StrictBarData.self, forClassName: "STStatusBarData")
        decoder.setClass(StrictCellularEntry.self, forClassName: "STStatusBarDataCellularEntry")
        decoder.setClass(StrictStringEntry.self, forClassName: "STStatusBarDataStringEntry")
        decoder.setClass(StrictBatteryEntry.self, forClassName: "STStatusBarDataBatteryEntry")
        decoder.setClass(StrictWifiEntry.self, forClassName: "STStatusBarDataWifiEntry")
        decoder.setClass(StrictBaseEntry.self, forClassName: "STStatusBarDataEntry")
        decoder.setClass(StrictLocationEntry.self, forClassName: "STStatusBarDataLocationEntry")
        decoder.setClass(StrictBoolEntry.self, forClassName: "STStatusBarDataBoolEntry")
        decoder.setClass(StrictQuietModeEntry.self, forClassName: "STStatusBarDataQuietModeEntry")
        decoder.setClass(StrictBluetoothEntry.self, forClassName: "STStatusBarDataBluetoothEntry")
        decoder.setClass(StrictTetheringEntry.self, forClassName: "STStatusBarDataTetheringEntry")
        let rec = decoder.decodeObject(of: StrictRecord.self, forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        if let err = decoder.error {
            return "strict subclass check failed: \(err.localizedDescription)"
        }
        guard rec?.bar != nil else {
            return "strict subclass check decoded nil statusBarData"
        }
        return nil
    }

    // Disjoint proxy classes (none inherits from StrictBaseEntry) so encoding a base
    // STStatusBarDataEntry for locationEntry / quietModeEntry / ringerSilenceEntry /
    // bluetoothEntry fails NSKeyedUnarchiver's class check immediately.
    @objc(FacetStrictRecord)
    private final class StrictRecord: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        let bar: StrictBarData?
        required init?(coder: NSCoder) {
            bar = coder.decodeObject(of: StrictBarData.self, forKey: "statusBarData")
            _ = coder.decodeObject(of: [NSSet.self, NSString.self],
                                   forKey: "suppressedBackgroundActivityIdentifiers")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictBarData)
    private final class StrictBarData: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: StrictCellularEntry.self, forKey: "cellularEntry")
            _ = coder.decodeObject(of: StrictCellularEntry.self, forKey: "secondaryCellularEntry")
            _ = coder.decodeObject(of: StrictStringEntry.self, forKey: "timeEntry")
            _ = coder.decodeObject(of: StrictStringEntry.self, forKey: "shortTimeEntry")
            _ = coder.decodeObject(of: StrictBatteryEntry.self, forKey: "mainBatteryEntry")
            _ = coder.decodeObject(of: StrictWifiEntry.self, forKey: "wifiEntry")
            _ = coder.decodeObject(of: StrictStringEntry.self, forKey: "backNavigationEntry")
            _ = coder.decodeObject(of: StrictBaseEntry.self, forKey: "vpnEntry")
            _ = coder.decodeObject(of: StrictLocationEntry.self, forKey: "locationEntry")
            _ = coder.decodeObject(of: StrictBaseEntry.self, forKey: "rotationLockEntry")
            _ = coder.decodeObject(of: StrictBaseEntry.self, forKey: "alarmEntry")
            _ = coder.decodeObject(of: StrictBoolEntry.self, forKey: "ringerSilenceEntry")
            _ = coder.decodeObject(of: StrictQuietModeEntry.self, forKey: "quietModeEntry")
            _ = coder.decodeObject(of: StrictBluetoothEntry.self, forKey: "bluetoothEntry")
            _ = coder.decodeObject(of: StrictTetheringEntry.self, forKey: "tetheringEntry")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictCellularEntry)
    private final class StrictCellularEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "string")
            _ = coder.decodeObject(of: NSString.self, forKey: "crossfadeString")
            _ = coder.decodeObject(of: NSString.self, forKey: "badgeString")
            _ = coder.decodeObject(of: NSString.self, forKey: "suffixString")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictStringEntry)
    private final class StrictStringEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "stringValue")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictBatteryEntry)
    private final class StrictBatteryEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "detailString")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictWifiEntry)
    private final class StrictWifiEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "string")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictBaseEntry)
    private final class StrictBaseEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictLocationEntry)
    private final class StrictLocationEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictBoolEntry)
    private final class StrictBoolEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictQuietModeEntry)
    private final class StrictQuietModeEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: NSString.self, forKey: "focusName")
            _ = coder.decodeObject(of: NSString.self, forKey: "imageName")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictBluetoothEntry)
    private final class StrictBluetoothEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {
            _ = coder.decodeObject(of: StrictBatteryEntry.self, forKey: "batteryEntry")
        }
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    @objc(FacetStrictTetheringEntry)
    private final class StrictTetheringEntry: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        required init?(coder: NSCoder) {}
        func encode(with coder: NSCoder) { coder.failWithError(CocoaError(.featureUnsupported)) }
    }

    #if os(iOS)
    @objc(FacetLiveSystemStatusRecord)
    private final class LiveSystemStatusRecord: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        static var statusBarDataClass: AnyClass?

        let statusBarData: AnyObject?
        let suppressed: NSSet?

        required init?(coder: NSCoder) {
            if let cls = Self.statusBarDataClass {
                statusBarData = coder.decodeObject(of: [cls], forKey: "statusBarData") as AnyObject?
            } else {
                statusBarData = nil
            }
            suppressed = coder.decodeObject(of: [NSSet.self, NSString.self],
                                            forKey: "suppressedBackgroundActivityIdentifiers") as? NSSet
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }
    #endif


    private static func decodeBar(from data: Data) -> BarData? {
        guard let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        decoder.requiresSecureCoding = true
        decoder.decodingFailurePolicy = .setErrorAndReturn
        decoder.setClass(Record.self, forClassName: "_SBSystemStatusStatusBarOverridesArchiveRecord")
        decoder.setClass(BarData.self, forClassName: "STStatusBarData")
        decoder.setClass(Cellular.self, forClassName: "STStatusBarDataCellularEntry")
        let record = decoder.decodeObject(of: Record.self, forKey: NSKeyedArchiveRootObjectKey)
        decoder.finishDecoding()
        guard decoder.error == nil, let bar = record?.bar else {
            return nil
        }
        return bar
    }

    /// Read-only projections keep unrelated entries out of carrier diagnostics.
    @objc(FacetStatusBarRecord)
    private final class Record: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let bar: BarData?

        required init?(coder: NSCoder) {
            bar = coder.decodeObject(of: BarData.self, forKey: "statusBarData")
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(FacetStatusBarData)
    private final class BarData: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let primary: Cellular?
        let secondary: Cellular?

        required init?(coder: NSCoder) {
            primary = coder.decodeObject(of: Cellular.self, forKey: "cellularEntry")
            secondary = coder.decodeObject(of: Cellular.self, forKey: "secondaryCellularEntry")
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }

    @objc(FacetStatusBarCellular)
    private final class Cellular: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }

        let name: String?
        let badge: String?

        required init?(coder: NSCoder) {
            name = coder.decodeObject(of: NSString.self, forKey: "string") as String?
            badge = coder.decodeObject(of: NSString.self, forKey: "badgeString") as String?
        }

        func encode(with coder: NSCoder) {
            coder.failWithError(CocoaError(.featureUnsupported))
        }
    }
}
