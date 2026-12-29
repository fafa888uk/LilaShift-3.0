// SPDX-License-Identifier: GPL-3.0-or-later
//
//  AppGlassMetaOverrides.swift
//  Ported from GlassAssistant (ssdsl0126, GPL-3.0-or-later):
//  FacebookOverrides.swift, InstagramOverrides.swift and
//  MessengerOverrides.swift, carried over with their merge /
//  restore semantics intact (only the managed group + parameter
//  is touched; every other group and parameter is preserved,
//  and restoring merges the baseline parameter back instead of
//  overwriting the whole file). GL() localisation calls are
//  reduced to their Chinese literals, matching the other
//  AppGlass ports; the store glue lives in AppGlassMeta.swift.
//  See THIRD_PARTY_NOTICES.md.
//

import Foundation

func instagramIssue(_ message: String) -> NSError {
    NSError(domain: "InstagramGlass", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

func facebookIssue(_ message: String) -> NSError {
    NSError(domain: "FacebookGlass", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

// 仅管理稳定组 80843 的参数 0 和 139，保留其他组及同组其他参数。
struct FacebookOverrides {
    static let key = "80843:fbios_navigation_floating_tab_bar"
    static let names = [0: "enable_floating_tab_bar_infra", 139: "use_native_tab_bar"]
    let data: Data?
    private let object: [String: Any]
    private let groupKey: String?
    private let lines: [String]
    private let positions: [Int: Int]
    let values: [Int: Bool]
    var enabled: Bool { values[0] == true && values[139] == true }
    var status: String {
        if enabled { return ArText.d("已设置系统原生底栏覆盖") }
        if values.isEmpty { return ArText.d("未设置本地覆盖，跟随 Facebook 灰度") }
        if values[0] == false && values[139] == false { return ArText.d("已设置关闭覆盖") }
        if values[0] == true && values[139] == false { return ArText.d("已有自定义浮动底栏覆盖") }
        return ArText.d("已有部分底栏覆盖")
    }

    init(data: Data?) throws {
        let decoded: [String: Any]
        if let data {
            guard !data.isEmpty, data.count <= 16 * 1024 * 1024,
                  let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw facebookIssue("Facebook 本地覆盖文件结构不兼容，未修改。")
            }
            decoded = value
        } else { decoded = [:] }
        let keys = decoded.keys.filter { $0 == "80843" || $0.hasPrefix("80843:") }
        guard keys.count <= 1 else { throw facebookIssue("Facebook 本地覆盖包含重复底栏实验组，未修改。") }
        let key = keys.first
        var entries: [String] = []
        if let key {
            guard let list = decoded[key] as? [String] else { throw facebookIssue("Facebook 底栏覆盖参数列表不兼容。") }
            entries = list
        }
        var positions: [Int: Int] = [:]
        var values: [Int: Bool] = [:]
        for (index, line) in entries.enumerated() {
            guard let id = Self.parameter(line), Self.names[id] != nil else { continue }
            guard positions[id] == nil else { throw facebookIssue("Facebook 本地覆盖包含重复参数 \(id)，未修改。") }
            let parts = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 3, ["true", "false", "0", "1"].contains(parts[2]) else {
                throw facebookIssue("Facebook 底栏参数 \(id) 的覆盖值未知，未修改。")
            }
            positions[id] = index
            values[id] = parts[2] == "true" || parts[2] == "1"
        }
        self.data = data
        object = decoded
        groupKey = key
        lines = entries
        self.positions = positions
        self.values = values
    }

    func setting(_ enabled: Bool) throws -> Data {
        if values[0] == enabled, values[139] == enabled, let data { return data }
        var result = object, entries = lines
        for id in [0, 139] {
            let line = "\(id): \(Self.names[id]!): \(enabled ? "true" : "false")"
            if let index = positions[id] { entries[index] = line } else { entries.append(line) }
        }
        result[groupKey ?? Self.key] = entries
        return try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    }

    func restoring(_ original: FacebookOverrides) throws -> Data? {
        var result = object
        var entries = lines.enumerated().filter { !positions.values.contains($0.offset) }.map(\.element)
        for (_, index) in original.positions.sorted(by: { $0.value < $1.value }) {
            entries.insert(original.lines[index], at: min(index, entries.count))
        }
        let key = groupKey ?? original.groupKey ?? Self.key
        if entries.isEmpty && original.groupKey == nil { result.removeValue(forKey: key) }
        else { result[key] = entries }
        if NSDictionary(dictionary: result).isEqual(to: original.object) { return original.data }
        if result.isEmpty && original.data == nil { return nil }
        if NSDictionary(dictionary: result).isEqual(to: object) { return data }
        return try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    }

    private static func parameter(_ line: String) -> Int? {
        Int(line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)[0].trimmingCharacters(in: .whitespaces))
    }
}

// 校验 Facebook 的 adminMc 映射，参数序号按十六进制增量解码。
enum FacebookMapping {
    static func validate(_ data: Data) throws {
        guard data.count <= 16 * 1024 * 1024, let text = String(data: data, encoding: .utf8),
              text.hasPrefix("v2,") else { throw facebookIssue("Facebook adminMc 参数映射格式不兼容。") }
        let groups = text.components(separatedBy: "*").dropFirst().filter { group in
            let header = group.components(separatedBy: "\n")[0].components(separatedBy: ",")
            return header.count == 3 && Int(header[2], radix: 16) == 80843
        }
        guard groups.count == 1, let group = groups.first else { throw facebookIssue("Facebook 映射中未唯一找到底栏实验组 80843。") }
        let rows = group.components(separatedBy: "\n")
        guard rows[0].hasPrefix("fbios_navigation_floating_tab_bar,") else {
            throw facebookIssue("Facebook 底栏实验组名称不匹配。")
        }
        var id = -1, found: [Int: String] = [:]
        for row in rows.dropFirst() where !row.isEmpty {
            let fields = row.components(separatedBy: ",")
            guard fields.count >= 2, let delta = fields[1].isEmpty ? 1 : Int(fields[1], radix: 16),
                  delta > 0, delta <= 65535, id <= 65535 - delta else {
                throw facebookIssue("Facebook 底栏参数增量映射不兼容。")
            }
            id += delta
            if FacebookOverrides.names[id] != nil { found[id] = fields[0] }
        }
        guard found == FacebookOverrides.names else { throw facebookIssue("Facebook 底栏参数编号或名称已变更，未修改。") }
    }
}

enum InstagramGlassStyle: Int64, CaseIterable, Identifiable, Sendable {
    case native = 2
    case instagram = 1
    var id: Int64 { rawValue }
    var title: String { self == .native ? "系统原生 · 样式 2" : "Instagram · 样式 1" }
}

// 本地覆盖只管理稳定组 98398 下的参数 1，其他组和同组其他参数保持原值。
struct InstagramOverrides {
    static let key = "98398:ig_ios_igds_lucent_m1"
    let data: Data?
    private let object: [String: Any]
    private let groupKey: String?
    private let lines: [String]
    private let positions: [Int]
    let value: Int64?

    init(data: Data?) throws {
        let object: [String: Any]
        if let data {
            guard !data.isEmpty, data.count <= 16 * 1024 * 1024,
                  let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw instagramIssue("Instagram 本地覆盖文件结构不兼容，未修改。")
            }
            object = decoded
        } else { object = [:] }
        let keys = object.keys.filter { $0 == "98398" || $0.hasPrefix("98398:") }
        guard keys.count <= 1 else { throw instagramIssue("Instagram 本地覆盖包含重复的底栏实验组，未修改。") }
        let key = keys.first
        let lines: [String]
        if let key {
            guard let entries = object[key] as? [String] else { throw instagramIssue("Instagram 底栏覆盖参数列表不兼容。") }
            lines = entries
        } else { lines = [] }
        let positions = lines.indices.filter { Self.parameter(lines[$0]) == 1 }
        guard positions.count <= 1 else { throw instagramIssue("Instagram 本地覆盖包含重复的底栏参数，未修改。") }
        var value: Int64?
        if let position = positions.first {
            let parts = lines[position].components(separatedBy: ": ")
            guard parts.count == 3, let number = Int64(parts[2]), (0...2).contains(number) else {
                throw instagramIssue("Instagram 本地底栏覆盖值未知，未修改。")
            }
            value = number
        }
        self.data = data
        self.object = object
        groupKey = key
        self.lines = lines
        self.positions = positions
        self.value = value
    }

    func setting(_ value: Int64) throws -> Data {
        guard (0...2).contains(value) else { throw instagramIssue("Instagram 底栏样式值无效。") }
        if self.value == value, let data { return data }
        var result = object
        var entries = lines
        let line = "1: tab_bar_style: \(value)"
        if let position = positions.first { entries[position] = line } else { entries.append(line) }
        result[groupKey ?? Self.key] = entries
        return try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    }

    func restoring(_ original: InstagramOverrides) throws -> Data? {
        var result = object
        var entries = lines.enumerated().filter { !positions.contains($0.offset) }.map(\.element)
        for position in original.positions {
            entries.insert(original.lines[position], at: min(position, entries.count))
        }
        let key = groupKey ?? original.groupKey ?? Self.key
        if entries.isEmpty && original.groupKey == nil { result.removeValue(forKey: key) }
        else if !entries.isEmpty || original.groupKey != nil { result[key] = entries }
        // 完整内容相同时恢复原始字节，其他灰度有新值时只合并目标参数。
        if NSDictionary(dictionary: result).isEqual(to: original.object) { return original.data }
        if result.isEmpty && original.data == nil { return nil }
        if NSDictionary(dictionary: result).isEqual(to: object) { return data }
        return try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    }

    private static func parameter(_ line: String) -> Int? {
        guard let delimiter = line.range(of: ": ") else { return nil }
        return Int(line[..<delimiter.lowerBound])
    }
}

func messengerIssue(_ message: String) -> NSError {
    NSError(domain: "MessengerGlass", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

// 仅合并组 102680 的参数 176，恢复时保留其他实验。
struct MessengerOverrides {
    static let key = "102680:mios_liquid_glass"
    static let names = [176: "floating_tab_bar_interactions"]
    let data: Data?
    private let object: [String: Any]
    private let groupKey: String?
    private let lines: [String]
    private let positions: [Int: Int]
    let values: [Int: Bool]
    var enabled: Bool { values[176] == true }
    var status: String {
        if enabled { return ArText.d("已设置浮动底栏交互覆盖") }
        if values.isEmpty { return ArText.d("未设置本地覆盖，跟随 Messenger 灰度") }
        if values[176] == false { return ArText.d("已设置关闭覆盖") }

        return ArText.d("已有部分底栏覆盖")
    }

    init(data: Data?) throws {
        let decoded: [String: Any]
        if let data {
            guard !data.isEmpty, data.count <= 16 * 1024 * 1024,
                  let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw messengerIssue("Messenger 本地覆盖文件结构不兼容，未修改。")
            }
            decoded = value
        } else { decoded = [:] }
        let keys = decoded.keys.filter { $0 == "102680" || $0.hasPrefix("102680:") }
        guard keys.count <= 1 else { throw messengerIssue("Messenger 本地覆盖包含重复底栏实验组，未修改。") }
        let key = keys.first
        var entries: [String] = []
        if let key {
            guard let list = decoded[key] as? [String] else { throw messengerIssue("Messenger 底栏覆盖参数列表不兼容。") }
            entries = list
        }
        var positions: [Int: Int] = [:]
        var values: [Int: Bool] = [:]
        for (index, line) in entries.enumerated() {
            guard let id = Self.parameter(line), Self.names[id] != nil else { continue }
            guard positions[id] == nil else { throw messengerIssue("Messenger 本地覆盖包含重复参数 \(id)，未修改。") }
            let parts = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 3, parts[1] == Self.names[id], ["true", "false", "0", "1"].contains(parts[2]) else {
                throw messengerIssue("Messenger 底栏参数 \(id) 的覆盖值未知，未修改。")
            }
            positions[id] = index
            values[id] = parts[2] == "true" || parts[2] == "1"
        }
        self.data = data
        object = decoded
        groupKey = key
        lines = entries
        self.positions = positions
        self.values = values
    }

    func setting(_ enabled: Bool) throws -> Data {
        if values[176] == enabled, let data { return data }
        var result = object, entries = lines
        for id in [176] {
            let line = "\(id): \(Self.names[id]!): \(enabled ? "true" : "false")"
            if let index = positions[id] { entries[index] = line } else { entries.append(line) }
        }
        result[groupKey ?? Self.key] = entries
        return try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    }

    func restoring(_ original: MessengerOverrides) throws -> Data? {
        var result = object
        var entries = lines.enumerated().filter { !positions.values.contains($0.offset) }.map(\.element)
        for (_, index) in original.positions.sorted(by: { $0.value < $1.value }) {
            entries.insert(original.lines[index], at: min(index, entries.count))
        }
        let key = groupKey ?? original.groupKey ?? Self.key
        if entries.isEmpty && original.groupKey == nil { result.removeValue(forKey: key) }
        else { result[key] = entries }
        if NSDictionary(dictionary: result).isEqual(to: original.object) { return original.data }
        if result.isEmpty && original.data == nil { return nil }
        if NSDictionary(dictionary: result).isEqual(to: object) { return data }
        return try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    }

    private static func parameter(_ line: String) -> Int? {
        Int(line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)[0].trimmingCharacters(in: .whitespaces))
    }
}

