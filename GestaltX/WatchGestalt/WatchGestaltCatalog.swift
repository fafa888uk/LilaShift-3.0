// SPDX-License-Identifier: GPL-3.0-only
//
//  WatchGestaltCatalog.swift
//  Checklist 237–259: the Apple Watch Gestalt key catalog.
//
//  The watch is a separate subsystem: none of these keys are
//  written by the iPhone presets, and every write travels over
//  the WatchConnectivity transport in WatchGestaltWire.swift to
//  the watch-side helper. Key data and grouping follow the
//  checklist's research notes (watchOS keys and layouts adapted
//  from the HermesEnabler research, MIT — see the third-party
//  notices). All entries are UNVERIFIED on real hardware, and
//  the watch-side helper target does not exist yet, so the page
//  presents every entry as unavailable until both land.

import Foundation

enum WatchGestaltGroup: String, CaseIterable, Identifiable {
    case faces, display, controls, sensors, voice, intelligence, manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .faces: return LilaCopy.localized("表盘", "Faces")
        case .display: return LilaCopy.localized("显示", "Display")
        case .controls: return LilaCopy.localized("控制", "Controls")
        case .sensors: return LilaCopy.localized("传感器", "Sensors")
        case .voice: return LilaCopy.localized("语音", "Voice")
        case .intelligence: return LilaCopy.localized("智能", "Intelligence")
        case .manual: return LilaCopy.localized("地区与分辨率", "Region & Resolution")
        }
    }
}

enum WatchGestaltValue: Equatable, Sendable {
    case boolean(Bool)
    case integer(Int)
    case string(String)
}

struct WatchGestaltEntry: Identifiable, Sendable {
    /// Checklist number (237–259).
    let checklistID: Int
    let group: WatchGestaltGroup
    let titleZH: String
    let titleEN: String
    /// CacheExtra keys with the value each takes. Empty for the
    /// two face entries: they are written by the CacheData patch
    /// (entry 258), never as CacheExtra booleans.
    let writes: [(key: String, value: WatchGestaltValue)]
    var id: Int { checklistID }
    var title: String { LilaCopy.localized(titleZH, titleEN) }
}

enum WatchGestaltCatalog {
    private static func bool(_ key: String) -> (key: String, value: WatchGestaltValue) {
        (key, .boolean(true))
    }

    static let entries: [WatchGestaltEntry] = [
        // faces — CacheData patch route only (see entry 258).
        .init(checklistID: 237, group: .faces, titleZH: "Hermès 表盘", titleEN: "Hermès Face", writes: []),
        .init(checklistID: 238, group: .faces, titleZH: "Ultra 表盘", titleEN: "Ultra Face", writes: []),
        // display
        .init(checklistID: 239, group: .display, titleZH: "全天候显示", titleEN: "Always-On Display",
              writes: [bool("2OOJf1VhaM7NxfRok3HbWQ"), bool("j8/Omm6s1lsmTDFsXjsBfA")]),
        .init(checklistID: 240, group: .display, titleZH: "全天候 1 Hz 刷新", titleEN: "AOD 1 Hz",
              writes: [bool("aoJSd/MXk7M40NgXTM6x+g")]),
        .init(checklistID: 241, group: .display, titleZH: "全天候鲜明模式", titleEN: "AOD Vibrancy",
              writes: [bool("ykpu7qyhqFweVMKtxNylWA")]),
        .init(checklistID: 242, group: .display, titleZH: "周期性环境光更新", titleEN: "Periodic Ambient Light Updates",
              writes: [bool("Leuy56dCZmAMYoVCQGTfPA")]),
        // controls
        .init(checklistID: 243, group: .controls, titleZH: "操作按钮", titleEN: "Action Button",
              writes: [bool("FBw/2WrPE2supEKosxxoTw")]),
        .init(checklistID: 244, group: .controls, titleZH: "双指轻点", titleEN: "Double Tap",
              writes: [bool("l1CWke97nbaAcWDqA6T5LA")]),
        .init(checklistID: 245, group: .controls, titleZH: "屏幕键盘", titleEN: "On-Screen Keyboard",
              writes: [bool("MQJ1mlVrhOwaUUVJehJSVA")]),
        .init(checklistID: 246, group: .controls, titleZH: "抬腕唤醒", titleEN: "Raise Wrist to Wake",
              writes: [bool("nmOy2K5HzAAs2QNAi8wR+Q")]),
        // sensors
        .init(checklistID: 247, group: .sensors, titleZH: "深度传感器", titleEN: "Depth Sensor",
              writes: [bool("Ijs+pw5tRyxqSy5kfgZNuQ")]),
        .init(checklistID: 248, group: .sensors, titleZH: "绝对高度计", titleEN: "Absolute Altimeter",
              writes: [bool("PFnuFyqMMnGUQQnTqS5byg")]),
        .init(checklistID: 249, group: .sensors, titleZH: "全天候指南针", titleEN: "Always-On Compass",
              writes: [bool("aCQx2Qq/TChnNAq1rr6Egw")]),
        .init(checklistID: 250, group: .sensors, titleZH: "指南针定向", titleEN: "Compass Orienteering",
              writes: [bool("GPIs61LYNpcwZqwlFr7bbg")]),
        .init(checklistID: 251, group: .sensors, titleZH: "连续心率", titleEN: "Continuous Heart Rate",
              writes: [bool("W2RPjaqovtsgiRB6ScePGA")]),
        .init(checklistID: 252, group: .sensors, titleZH: "噪声暴露", titleEN: "Noise Exposure",
              writes: [bool("SaW+DA+cbiqDHrex8MTABA")]),
        .init(checklistID: 253, group: .sensors, titleZH: "电池信息", titleEN: "Battery Information",
              writes: [bool("Kao6GNYdAy5hwXblxeGYJQ")]),
        .init(checklistID: 254, group: .sensors, titleZH: "游泳训练", titleEN: "Swimming Workouts",
              writes: [bool("cRjPy4Ef+KZwJ+nfPeBV5Q")]),
        // voice
        .init(checklistID: 255, group: .voice, titleZH: "抬腕说话", titleEN: "Raise to Speak",
              writes: [bool("4D8XW4YwJI7QvyPhv1TEdw")]),
        .init(checklistID: 256, group: .voice, titleZH: "Siri 聆听能力", titleEN: "Siri Listening Capability",
              writes: [bool("U+73bmG4kBGj6kpreQXUTQ")]),
        // intelligence — three keys, all BOOLEAN true on the
        // watch (the iPhone-side namesake writes integer 1; the
        // types differ and must not be mixed).
        .init(checklistID: 257, group: .intelligence, titleZH: "Watch Siri AI", titleEN: "Watch Siri AI",
              writes: [bool("A62OafQ85EJAiiqKn4agtg"), bool("K/R1GfGfCkXvEhaPS2Vrng"), bool("rb2tKZxlj0Gm2tBmUQSLqQ")]),
    ]

    static func entries(in group: WatchGestaltGroup) -> [WatchGestaltEntry] {
        entries.filter { $0.group == group }
    }
}

// MARK: - Entry 257 region linkage

enum WatchSiriAIRegionLinkage {
    static let regionCodeKey = "h63QSdBCiT/z0WU6rdQv6Q"
    static let regionInfoKey = "zHeENZu+wbg7PUprwNwBWg"
    static let legacyRegionInfoKey = "yK+xavymRGZ3xWc1tb8XDg"
    static let regionKeys = [regionCodeKey, regionInfoKey, legacyRegionInfoKey]

    /// Regions where Siri AI is unavailable on watchOS: mainland
    /// China plus the 27 EU member states (28 codes total).
    static let unsupportedRegions: Set<String> = [
        "CN",
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE",
        "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT",
        "RO", "SK", "SI", "ES", "SE",
    ]

    private static func firstSegment(_ value: String) -> String {
        value.split(separator: "/").first.map(String.init) ?? value
    }

    /// The linkage writes for a watch whose own region settings
    /// are given (never the paired iPhone's locale or GPS):
    /// region code LL always; sales region LL/A only on a key
    /// that already exists in the watch's cache. Persistence
    /// audit (line E, 2026-12-29): the previous rule also wrote
    /// the current key when BOTH sales keys were absent — that
    /// injects a RegionInfo key the cache never held, the exact
    /// shape that can make the system reset the whole cache at
    /// boot on iOS 27 and revert every staged change. Creating
    /// keys is never this linkage's job; existing keys only.
    static func writes(watchRegionCode: String?, watchExtra: [String: Any]) -> [(key: String, value: WatchGestaltValue)] {
        let regionHit = watchRegionCode.map { unsupportedRegions.contains($0.uppercased()) } ?? false
        let chinaHit = regionKeys.contains { key in
            (watchExtra[key] as? String).map { firstSegment($0).uppercased() == "CH" } ?? false
        }
        guard regionHit || chinaHit else { return [] }
        var result: [(key: String, value: WatchGestaltValue)] = [(regionCodeKey, .string("LL"))]
        if watchExtra[regionInfoKey] != nil {
            result.append((regionInfoKey, .string("LL/A")))
        }
        if watchExtra[legacyRegionInfoKey] != nil {
            result.append((legacyRegionInfoKey, .string("LL/A")))
        }
        return result
    }
}

// MARK: - Entry 259 manual region & resolution

enum WatchRegionResolution {
    struct RegionChoice: Identifiable, Sendable {
        let code: String
        let labelZH: String
        let labelEN: String
        var id: String { code }
    }

    struct ResolutionChoice: Identifiable, Sendable {
        let label: String
        let width: Int
        let height: Int
        var id: String { label }
    }

    /// The same seven region codes as the iPhone first tier.
    static let regions: [RegionChoice] = [
        .init(code: "LL", labelZH: "美国", labelEN: "United States"),
        .init(code: "ZA", labelZH: "香港", labelEN: "Hong Kong"),
        .init(code: "J", labelZH: "日本", labelEN: "Japan"),
        .init(code: "CH", labelZH: "中国大陆", labelEN: "Mainland China"),
        .init(code: "TA", labelZH: "台湾", labelEN: "Taiwan"),
        .init(code: "B", labelZH: "英国", labelEN: "United Kingdom"),
        .init(code: "C", labelZH: "加拿大", labelEN: "Canada"),
    ]

    static let resolutions: [ResolutionChoice] = [
        .init(label: "SE 40mm", width: 324, height: 394),
        .init(label: "SE 44mm", width: 368, height: 448),
        .init(label: "S7–S9 41mm", width: 352, height: 430),
        .init(label: "S7–S9 45mm", width: 396, height: 484),
        .init(label: "S10–S12 42mm", width: 374, height: 446),
        .init(label: "S10–S12 46mm", width: 416, height: 496),
    ]

    static let widthKey = "g7YQ1Djxh4YiKlEeaoGhzg"
    static let heightKey = "OjzOua0LkOegX7pQdgMksw"
}
