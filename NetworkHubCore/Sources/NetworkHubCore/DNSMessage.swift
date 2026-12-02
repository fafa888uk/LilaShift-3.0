// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubDNSRecordType: UInt16, CaseIterable, Sendable {
    case a = 1
    case aaaa = 28

    public var title: String { self == .a ? "A" : "AAAA" }
}

public struct HubDNSQuestion: Sendable {
    public let domain: String
    public let type: HubDNSRecordType
    public let wire: Data

    public init(domain: String, type: HubDNSRecordType) throws {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard name.utf8.count <= 253, labels.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" && label.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0) || $0 == 45
            }
        }) else { throw HubError.invalidFormat }
        self.domain = name
        self.type = type
        var bytes: [UInt8] = [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in labels {
            bytes.append(UInt8(label.utf8.count))
            bytes.append(contentsOf: label.utf8)
        }
        bytes.append(contentsOf: [0, 0, UInt8(type.rawValue), 0, 1])
        self.wire = Data(bytes)
    }

    public func response(_ data: Data) throws -> HubDNSReply {
        let bytes = Array(data)
        guard bytes.count >= 12, bytes.count <= 65_535,
              bytes[0] == 0, bytes[1] == 0, bytes[2] & 0b1111_1010 == 0b1000_0000 else {
            throw HubError.invalidFormat
        }
        func word(_ index: Int) -> UInt16 { UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]) }
        guard word(4) == 1 else { throw HubError.invalidFormat }
        let count = Int(word(6))
        var offset = 12
        let responseDomain = try Self.readName(bytes, offset: &offset)
        guard offset + 4 <= bytes.count, responseDomain == domain, word(offset) == type.rawValue,
              word(offset + 2) == 1 else { throw HubError.invalidFormat }
        offset += 4
        var aliases: [String: String] = [:]
        var answers: [String: [String]] = [:]
        for _ in 0..<count {
            let owner = try Self.readName(bytes, offset: &offset)
            guard offset + 10 <= bytes.count else { throw HubError.invalidFormat }
            let record = word(offset)
            let recordClass = word(offset + 2)
            let length = Int(word(offset + 8))
            offset += 10
            let end = offset + length
            guard end <= bytes.count else { throw HubError.invalidFormat }
            if recordClass == 1 {
                if record == 5 {
                    var cursor = offset
                    let alias = try Self.readName(bytes, offset: &cursor)
                    guard cursor == end, aliases.updateValue(alias, forKey: owner) == nil else { throw HubError.invalidFormat }
                } else if record == type.rawValue {
                    let address: String
                    switch type {
                    case .a:
                        guard length == 4 else { throw HubError.invalidFormat }
                        address = bytes[offset..<end].map(String.init).joined(separator: ".")
                    case .aaaa:
                        guard length == 16 else { throw HubError.invalidFormat }
                        address = stride(from: offset, to: end, by: 2).map { String(word($0), radix: 16) }.joined(separator: ":")
                    }
                    answers[owner, default: []].append(address)
                }
            }
            offset = end
        }
        var owner = domain
        var visited = Set<String>()
        while let alias = aliases[owner] {
            guard visited.insert(owner).inserted, visited.count <= 16 else { throw HubError.invalidFormat }
            owner = alias
        }
        let code = Int(bytes[3] & 0x0f)
        return HubDNSReply(code: code, addresses: code == 0 ? Array(Set(answers[owner] ?? [])).sorted() : [])
    }

    private static func readName(_ bytes: [UInt8], offset: inout Int) throws -> String {
        var cursor = offset
        var end: Int?
        var labels: [String] = []
        var wireLength = 0
        var pointerCount = 0
        while cursor < bytes.count {
            let size = Int(bytes[cursor])
            if size == 0 {
                offset = end ?? cursor + 1
                return labels.joined(separator: ".").lowercased()
            }
            if size & 0xc0 == 0xc0, cursor + 1 < bytes.count {
                let pointer = (size & 0x3f) << 8 | Int(bytes[cursor + 1])
                pointerCount += 1
                guard pointer < cursor, pointer >= 12, pointerCount <= 32 else { throw HubError.invalidFormat }
                end = end ?? cursor + 2
                cursor = pointer
            } else {
                guard size <= 63, cursor + 1 + size <= bytes.count else { throw HubError.invalidFormat }
                wireLength += size + 1
                guard wireLength < 255,
                      let label = String(bytes: bytes[(cursor + 1)..<(cursor + 1 + size)], encoding: .ascii) else {
                    throw HubError.invalidFormat
                }
                labels.append(label)
                cursor += size + 1
            }
        }
        throw HubError.invalidFormat
    }
}

public struct HubDNSReply: Sendable {
    public let code: Int
    public let addresses: [String]
}
