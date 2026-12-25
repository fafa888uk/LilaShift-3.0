// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassBplist.swift
//  Minimal bplist00 object-table reader for the Douyin
//  rocksdb writer. NSKeyedUnarchiver can READ an archive but
//  cannot say WHERE a value lives in the bytes, and
//  re-serialising an archive always changes its length —
//  both fatal to an equal-length in-place patch. This reader
//  walks the trailer and offset table directly, resolves the
//  archive's root dictionary ($top.root for NSKeyedArchiver
//  archives, the trailer's top object for plain plists) and
//  reports, for each of its entries, the value object's kind
//  and — for booleans — the exact offset of its marker byte,
//  which is the one byte a patch flips (0x08 false / 0x09
//  true; both are single bytes, so a flip never changes any
//  length anywhere). Read-only: it never mutates the bytes
//  it parses.
//

import Foundation

enum AppGlassBplist {

    enum ValueKind: Equatable, CustomStringConvertible {
        case bool(Bool)
        case int
        case real
        case string
        case data
        case array
        case dict
        case uid
        case other

        var description: String {
            switch self {
            case .bool(let value): return value ? "bool true" : "bool false"
            case .int: return "int"
            case .real: return "real"
            case .string: return "string"
            case .data: return "data"
            case .array: return "array"
            case .dict: return "dict"
            case .uid: return "uid"
            case .other: return "other"
            }
        }
    }

    struct Entry: Equatable {
        let key: String
        let valueKind: ValueKind
        /// Offset of the value object's marker byte relative
        /// to the start of the bplist; set only for booleans.
        let valueMarkerOffset: Int?
    }

    struct Parsed: Equatable {
        /// Total bplist length (trailer end).
        let totalLength: Int
        /// The root dictionary's entries, in table order.
        let rootEntries: [Entry]
        var topKeyCount: Int { rootEntries.count }
    }

    /// Parses `data` as one complete bplist: the trailer
    /// must be its last 32 bytes and the computed total
    /// length must match the data length exactly.
    static func parse(_ data: Data) -> Parsed? {
        let bytes = [UInt8](data)
        return parse(bytes: bytes, base: 0, end: bytes.count)
    }

    /// Finds a bplist starting at `start` inside `data`. The
    /// exact-end parse (the common case: a store value IS one
    /// bplist) is tried first, then a scan for the first end
    /// whose trailer passes a cheap shape check and a full
    /// parse. Returns the parse and the end offset.
    static func parseEmbedded(_ data: Data, start: Int) -> (Parsed, Int)? {
        let bytes = [UInt8](data)
        guard start >= 0, start + 40 <= bytes.count else { return nil }
        if let parsed = parse(bytes: bytes, base: start, end: bytes.count) {
            return (parsed, bytes.count)
        }
        var end = start + 40
        while end <= bytes.count {
            // Trailer shape pre-filter: the six unused bytes
            // are zero and the two size bytes are small.
            if bytes[end - 32] == 0, bytes[end - 31] == 0,
               bytes[end - 30] == 0, bytes[end - 29] == 0,
               bytes[end - 28] == 0, bytes[end - 27] == 0,
               (1...4).contains(bytes[end - 26]),
               (1...8).contains(bytes[end - 25]),
               let parsed = parse(bytes: bytes, base: start, end: end) {
                return (parsed, end)
            }
            end += 1
        }
        return nil
    }

    // MARK: - Object table

    private struct Table {
        let bytes: [UInt8]
        let base: Int
        let offsets: [Int]      // relative to base
        let refSize: Int
        let topIndex: Int

        func marker(_ index: Int) -> (type: Int, info: Int, offset: Int)? {
            guard offsets.indices.contains(index) else { return nil }
            let offset = offsets[index]
            guard base + offset < bytes.count else { return nil }
            let byte = bytes[base + offset]
            return (Int(byte >> 4), Int(byte & 0x0f), offset)
        }

        /// The length encoded by an object header at
        /// `offset` (relative), plus where its content starts.
        /// Lengths >= 15 are carried by a following int object.
        func length(at offset: Int, info: Int) -> (length: Int, content: Int)? {
            if info < 0x0f { return (info, offset + 1) }
            let intOffset = offset + 1
            guard base + intOffset < bytes.count else { return nil }
            let intMarker = bytes[base + intOffset]
            guard intMarker >> 4 == 0x1 else { return nil }
            let size = 1 << (intMarker & 0x0f)
            guard size <= 8, base + intOffset + 1 + size <= bytes.count,
                  let value = bigEndian(at: intOffset + 1, size: size)
            else { return nil }
            return (value, intOffset + 1 + size)
        }

        func bigEndian(at offset: Int, size: Int) -> Int? {
            guard size >= 1, size <= 8,
                  base + offset + size <= bytes.count else { return nil }
            var value: UInt64 = 0
            for i in 0..<size {
                value = (value << 8) | UInt64(bytes[base + offset + i])
            }
            guard value <= UInt64(Int.max) else { return nil }
            return Int(value)
        }

        func kind(_ index: Int) -> ValueKind? {
            guard let (type, info, _) = marker(index) else { return nil }
            switch type {
            case 0x0:
                if info == 0x08 { return .bool(false) }
                if info == 0x09 { return .bool(true) }
                return .other
            case 0x1: return .int
            case 0x2: return .real
            case 0x4: return .data
            case 0x5, 0x6: return .string
            case 0x8: return .uid
            case 0xa: return .array
            case 0xd: return .dict
            default: return .other
            }
        }

        func stringValue(_ index: Int) -> String? {
            guard let (type, info, offset) = marker(index),
                  type == 0x5 || type == 0x6,
                  let (length, content) = length(at: offset, info: info)
            else { return nil }
            if type == 0x5 {
                guard base + content + length <= bytes.count else { return nil }
                return String(
                    bytes: bytes[(base + content)..<(base + content + length)],
                    encoding: .ascii)
                    ?? String(
                        bytes: bytes[(base + content)..<(base + content + length)],
                        encoding: .utf8)
            }
            guard base + content + 2 * length <= bytes.count else { return nil }
            var units: [UInt16] = []
            units.reserveCapacity(length)
            for i in 0..<length {
                let hi = UInt16(bytes[base + content + 2 * i])
                let lo = UInt16(bytes[base + content + 2 * i + 1])
                units.append((hi << 8) | lo)
            }
            return String(utf16CodeUnits: units, count: units.count)
        }

        func uidValue(_ index: Int) -> Int? {
            guard let (type, info, offset) = marker(index), type == 0x8
            else { return nil }
            return bigEndian(at: offset + 1, size: info + 1)
        }

        func arrayElements(_ index: Int) -> [Int]? {
            guard let (type, info, offset) = marker(index), type == 0xa,
                  let (count, content) = length(at: offset, info: info),
                  count <= 1_000_000 else { return nil }
            var out: [Int] = []
            for i in 0..<count {
                guard let ref = bigEndian(
                    at: content + i * refSize, size: refSize) else { return nil }
                out.append(ref)
            }
            return out
        }

        func dictEntries(_ index: Int) -> [(key: Int, value: Int)]? {
            guard let (type, info, offset) = marker(index), type == 0xd,
                  let (count, content) = length(at: offset, info: info),
                  count <= 1_000_000 else { return nil }
            var out: [(key: Int, value: Int)] = []
            for i in 0..<count {
                guard let key = bigEndian(
                        at: content + i * refSize, size: refSize),
                      let value = bigEndian(
                        at: content + (count + i) * refSize, size: refSize)
                else { return nil }
                out.append((key, value))
            }
            return out
        }
    }

    private static func parse(bytes: [UInt8], base: Int, end: Int) -> Parsed? {
        guard end - base >= 40, base + 8 <= bytes.count,
              Array(bytes[base..<(base + 8)]) == [UInt8]("bplist00".utf8)
        else { return nil }
        let trailer = end - 32
        guard trailer >= base + 8 else { return nil }
        let offsetIntSize = Int(bytes[trailer + 6])
        let refSize = Int(bytes[trailer + 7])
        guard (1...4).contains(offsetIntSize), (1...8).contains(refSize)
        else { return nil }
        func be64(_ at: Int) -> Int? {
            var value: UInt64 = 0
            for i in 0..<8 {
                value = (value << 8) | UInt64(bytes[at + i])
            }
            guard value <= UInt64(Int.max) else { return nil }
            return Int(value)
        }
        guard let numObjects = be64(trailer + 8),
              let topIndex = be64(trailer + 16),
              let offsetTableOffset = be64(trailer + 24),
              numObjects >= 1, numObjects <= 20_000_000,
              topIndex < numObjects,
              offsetTableOffset >= 8,
              offsetTableOffset + numObjects * offsetIntSize + 32 == end - base
        else { return nil }
        var offsets: [Int] = []
        offsets.reserveCapacity(numObjects)
        for i in 0..<numObjects {
            var value = 0
            let at = base + offsetTableOffset + i * offsetIntSize
            for j in 0..<offsetIntSize {
                value = (value << 8) | Int(bytes[at + j])
            }
            guard value >= 8, value < offsetTableOffset else { return nil }
            offsets.append(value)
        }
        let table = Table(
            bytes: bytes, base: base, offsets: offsets,
            refSize: refSize, topIndex: topIndex)

        // Root resolution: an NSKeyedArchiver archive's top
        // object is the archive dictionary; the real root is
        // $top.root, a UID into the $objects array. A plain
        // plist's top object IS the root.
        var rootIndex = topIndex
        var archiveObjects: [Int]? = nil
        if let topEntries = table.dictEntries(topIndex) {
            var byKey: [String: Int] = [:]
            for entry in topEntries {
                if let key = table.stringValue(entry.key) {
                    byKey[key] = entry.value
                }
            }
            if let objectsIndex = byKey["$objects"],
               let topDictIndex = byKey["$top"],
               let objects = table.arrayElements(objectsIndex),
               let topDict = table.dictEntries(topDictIndex) {
                archiveObjects = objects
                for entry in topDict
                where table.stringValue(entry.key) == "root" {
                    if let uid = table.uidValue(entry.value),
                       objects.indices.contains(uid) {
                        rootIndex = objects[uid]
                    }
                }
            }
        }
        guard let rootEntries = table.dictEntries(rootIndex) else { return nil }
        // Resolve every entry's key and value object first:
        // inside an archive, a dictionary's values are UID
        // objects pointing into $objects — resolve one level
        // to the real value object before classifying (keys
        // are direct string refs, but resolve them the same
        // way for symmetry).
        var resolved: [(key: String, valueIndex: Int)] = []
        for entry in rootEntries {
            var keyIndex = entry.key
            var valueIndex = entry.value
            if let objects = archiveObjects {
                if let uid = table.uidValue(keyIndex),
                   objects.indices.contains(uid) {
                    keyIndex = objects[uid]
                }
                if let uid = table.uidValue(valueIndex),
                   objects.indices.contains(uid) {
                    valueIndex = objects[uid]
                }
            }
            // A root dictionary whose keys are not all
            // readable strings is not a shape this reader can
            // census reliably — refuse the whole block.
            guard let key = table.stringValue(keyIndex) else { return nil }
            resolved.append((key: key, valueIndex: valueIndex))
        }
        // NSKeyedArchiver encodes an NSDictionary as a class
        // dictionary — "NS.keys" and "NS.objects" parallel
        // arrays of UIDs into $objects, plus "$class" — not
        // as a native plist dict. When that shape is the
        // resolved root, the real entries are the two arrays
        // zipped together.
        if let objects = archiveObjects,
           let keysEntry = resolved.first(where: { $0.key == "NS.keys" }),
           let objsEntry = resolved.first(where: { $0.key == "NS.objects" }),
           let keyRefs = table.arrayElements(keysEntry.valueIndex),
           let valueRefs = table.arrayElements(objsEntry.valueIndex),
           keyRefs.count == valueRefs.count {
            func resolveRef(_ ref: Int) -> Int {
                if let uid = table.uidValue(ref),
                   objects.indices.contains(uid) {
                    return objects[uid]
                }
                return ref
            }
            var entries: [Entry] = []
            for (keyRef, valueRef) in zip(keyRefs, valueRefs) {
                let keyIndex = resolveRef(keyRef)
                let valueIndex = resolveRef(valueRef)
                guard let key = table.stringValue(keyIndex),
                      let valueKind = table.kind(valueIndex)
                else { return nil }
                var markerOffset: Int? = nil
                if case .bool = valueKind {
                    markerOffset = table.offsets[valueIndex]
                }
                entries.append(Entry(
                    key: key, valueKind: valueKind,
                    valueMarkerOffset: markerOffset))
            }
            return Parsed(totalLength: end - base, rootEntries: entries)
        }
        var entries: [Entry] = []
        for entry in resolved {
            guard let valueKind = table.kind(entry.valueIndex)
            else { return nil }
            var markerOffset: Int? = nil
            if case .bool = valueKind {
                markerOffset = table.offsets[entry.valueIndex]
            }
            entries.append(Entry(
                key: entry.key, valueKind: valueKind,
                valueMarkerOffset: markerOffset))
        }
        return Parsed(totalLength: end - base, rootEntries: entries)
    }
}
