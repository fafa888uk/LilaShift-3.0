// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreFoundation

public enum SigningFailure: String, Error, Equatable {
    case untrustedProfile, invalidIdentity, profileMismatch, missingCapability
    case invalidPackage, expired, duplicateBundle, signingFailed, readbackFailed, noExtension
}

enum EntitlementMatch {
    static func isFalse(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID() && !number.boolValue
    }

    // Never interpret '*' on an arbitrary restricted entitlement as a grant.
    static func permits(_ value: Any, grant: Any?, key: String, depth: Int = 0) -> Bool {
        guard let grant, depth < 12 else { return false }
        if let items = value as? [Any] {
            guard items.count <= 512, grant is [Any] ||
                    (key == "com.apple.developer.associated-domains" && grant as? String == "*")
            else { return false }
            return items.allSatisfy { permits($0, grant: grant, key: key, depth: depth + 1) }
        }
        if let options = grant as? [Any] {
            return options.count <= 512 && options.contains {
                permits(value, grant: $0, key: key, depth: depth + 1)
            }
        }
        if let dictionary = value as? [String: Any] {
            guard let grants = grant as? [String: Any] else { return false }
            return dictionary.allSatisfy {
                permits($0.value, grant: grants[$0.key], key: $0.key, depth: depth + 1)
            }
        }
        if let text = value as? String, let pattern = grant as? String {
            guard !text.isEmpty, !text.utf8.contains(0) else { return false }
            if key == "keychain-access-groups" && text.contains("*") { return false }
            if pattern == text { return true }
            switch key {
            case "com.apple.developer.associated-domains":
                return pattern == "*"
            case "keychain-access-groups", "com.apple.developer.ubiquity-kvstore-identifier",
                 "com.apple.developer.icloud-container-identifiers",
                 "com.apple.developer.ubiquity-container-identifiers":
                return !text.contains("*") && pattern.hasSuffix(".*")
                    && text.hasPrefix(pattern.dropLast()) && text.count >= pattern.count
            default: return false
            }
        }
        if let number = value as? NSNumber, let bound = grant as? NSNumber {
            return CFGetTypeID(number) == CFGetTypeID(bound) && number == bound
        }
        if let bytes = value as? Data { return bytes == grant as? Data }
        return false
    }
}

/// Read the executable's requests, never the old profile's allowlist.
/// All offsets are checked relative to their owning slice or blob. A DER-only
/// signature is unsupported, not equivalent to a request for zero rights.
enum ComponentEntitlements {
    static func read(_ url: URL) throws -> [String: Any] {
        try decode(Data(contentsOf: url, options: .alwaysMapped))
    }

    static func decode(_ data: Data) throws -> [String: Any] {
        let invalid = SigningFailure.invalidPackage
        func word(_ offset: Int, _ little: Bool = false) throws -> Int {
            guard offset >= 0, offset <= data.count - 4 else { throw invalid }
            let raw = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            return Int(little ? raw.littleEndian : raw.bigEndian)
        }
        func blob(_ start: Int, _ size: Int) throws -> [String: Any] {
            guard size >= 12, try word(start) == 0xfade0cc0 else { throw invalid }
            let length = try word(start + 4), count = try word(start + 8)
            guard length <= size, count <= 128, 12 + count * 8 <= length else { throw invalid }
            var xml: [String: Any]?
            var der = false
            for i in 0..<count {
                let slot = try word(start + 12 + i * 8)
                if slot == 7 { der = true }
                guard slot == 5 else { continue }
                let offset = try word(start + 16 + i * 8)
                guard xml == nil, offset >= 12 + count * 8, offset <= length - 8,
                      try word(start + offset) == 0xfade7171 else { throw invalid }
                let n = try word(start + offset + 4)
                guard n > 8, n <= 1 << 20, n <= length - offset else { throw invalid }
                let payload = data.subdata(in: (start + offset + 8)..<(start + offset + n))
                guard let values = try PropertyListSerialization.propertyList(
                    from: payload, format: nil) as? [String: Any] else { throw invalid }
                xml = values
            }
            guard !der || xml != nil else { throw invalid }
            return xml ?? [:]
        }
        func thin(_ base: Int, _ size: Int) throws -> [String: Any] {
            guard size >= 28, base <= data.count - size else { throw invalid }
            let magic = try word(base, true)
            guard magic == 0xfeedface || magic == 0xfeedfacf else { throw invalid }
            var pos = base + (magic == 0xfeedfacf ? 32 : 28)
            let count = try word(base + 16, true)
            let end = try pos + word(base + 20, true)
            guard end <= base + size, count <= 8192 else { throw invalid }
            var result: [String: Any]?
            for _ in 0..<count {
                guard pos <= end - 8 else { throw invalid }
                let cmd = try word(pos, true), n = try word(pos + 4, true)
                guard n >= 8, n <= end - pos else { throw invalid }
                if cmd == 0x1d {
                    guard result == nil, n >= 16 else { throw invalid }
                    let offset = try word(pos + 8, true), length = try word(pos + 12, true)
                    guard base + offset >= end, offset <= size - length else { throw invalid }
                    if length > 0 { result = try blob(base + offset, length) }
                }
                if cmd == 0x21 || cmd == 0x2c {
                    guard n >= 20, try word(pos + 16, true) == 0 else { throw invalid }
                }
                pos += n
            }
            guard pos == end else { throw invalid }
            return result ?? [:]
        }
        let magic = try word(0)
        guard magic == 0xcafebabe || magic == 0xcafebabf else { return try thin(0, data.count) }
        let count = try word(4), stride = magic == 0xcafebabe ? 20 : 32
        guard (1...32).contains(count) else { throw invalid }
        var first: [String: Any]?
        for i in 0..<count {
            let row = 8 + stride * i
            if stride == 32 {
                guard try word(row + 8) == 0, try word(row + 16) == 0 else { throw invalid }
            }
            let base = try word(row + (stride == 20 ? 8 : 12))
            let size = try word(row + (stride == 20 ? 12 : 20))
            guard base >= 8 + stride * count else { throw invalid }
            let rights = try thin(base, size)
            if let first, !NSDictionary(dictionary: first).isEqual(to: rights) { throw invalid }
            first = rights
        }
        return first ?? [:]
    }
}
