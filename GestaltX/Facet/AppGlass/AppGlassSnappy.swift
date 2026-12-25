// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassSnappy.swift
//  Minimal, dependency-free Snappy decoder (raw block format +
//  framed format), written from the public format specification
//  for the Douyin probe v4. Read-only by construction: it turns
//  compressed bytes into memory buffers and has no write path.
//
//  Why hand-rolled: the project vendors single-purpose C code
//  for zstd (Vendor/zstddeclib.c) but has no Snappy library, and
//  the raw block decoder is a small, well-specified state
//  machine (a varint length preamble, then literal / copy
//  elements). The framed parser additionally verifies each
//  chunk's masked CRC32C, so a "hit" in the probe means the
//  bytes really are a Snappy stream, not a coincidental match.
//
//  Raw block format (per the Snappy format description):
//    preamble: uncompressed length as a varint (max 5 bytes)
//    elements, tag byte low 2 bits select the kind:
//      00 literal: length-1 in the top 6 bits; values 60..63
//         mean 1..4 extra little-endian bytes hold length-1
//      01 copy: length = 4 + ((tag >> 2) & 0x7),
//         offset = ((tag >> 5) << 8) | next byte
//      10 copy: length = 1 + (tag >> 2), offset = next 2 bytes LE
//      11 copy: length = 1 + (tag >> 2), offset = next 4 bytes LE
//    A copy's offset must be in 1...outputSoFar; overlapping
//    copies repeat the tail, byte by byte.
//
//  Framed format: a 10-byte stream identifier
//  (ff 06 00 00 "sNaPpY"), then chunks of
//  (1-byte type, 3-byte little-endian body length, body):
//    0x00 compressed data: 4-byte masked CRC32C + a raw block
//    0x01 uncompressed data: 4-byte masked CRC32C + raw bytes
//    0xfe padding, 0x80..0xfd skippable: body ignored
//    0x02..0x7f reserved: the stream is rejected from there
//

import Foundation

enum AppGlassSnappy {

    struct Block {
        /// Decompressed bytes.
        let output: Data
        /// Input bytes the block consumed, preamble included.
        /// A block embedded in a larger file rarely reaches the
        /// end of the file, so callers need this to know where
        /// the stream stopped.
        let consumed: Int
    }

    struct FramedChunk {
        /// Absolute offset of the chunk header in the source.
        let offset: Int
        let type: UInt8
        /// Decompressed (0x00) or raw (0x01) payload; nil for
        /// skipped / failed chunks.
        let output: Data?
        /// "crc ok", "crc MISMATCH", "snappy failed",
        /// "skipped", "stream identifier", "truncated",
        /// "reserved chunk type", "short body".
        let note: String
    }

    // MARK: - Raw block

    /// The declared uncompressed length at `start`, when a
    /// well-formed varint preamble sits there. Lets the probe
    /// prune scan offsets without running the full decoder.
    static func declaredLength(_ bytes: [UInt8], start: Int) -> Int? {
        var pos = start
        var length = 0
        var shift = 0
        while true {
            guard pos < bytes.count, shift <= 28 else { return nil }
            let byte = bytes[pos]
            pos += 1
            length |= Int(byte & 0x7f) << shift
            shift += 7
            if byte & 0x80 == 0 { break }
        }
        return length
    }

    /// Decompresses one raw block starting at `start`. Returns
    /// nil on any format violation (overrun, bad offset,
    /// declared length over `maxOutput`); there are no partial
    /// results, so a non-nil return is a fully valid stream.
    static func decompressBlock(
        _ bytes: [UInt8], start: Int, maxOutput: Int
    ) -> Block? {
        var pos = start
        guard let length = declaredLength(bytes, start: start) else { return nil }
        guard length <= maxOutput else { return nil }
        // Skip the preamble the same way declaredLength read it.
        var shift = 0
        while true {
            guard pos < bytes.count, shift <= 28 else { return nil }
            let byte = bytes[pos]
            pos += 1
            shift += 7
            if byte & 0x80 == 0 { break }
        }
        var out: [UInt8] = []
        out.reserveCapacity(length)
        while out.count < length {
            guard pos < bytes.count else { return nil }
            let tag = bytes[pos]
            pos += 1
            switch tag & 0x03 {
            case 0:
                var literalLength = Int(tag >> 2)
                if literalLength >= 60 {
                    let extra = literalLength - 59
                    guard pos + extra <= bytes.count else { return nil }
                    literalLength = 0
                    for i in 0..<extra {
                        literalLength |= Int(bytes[pos + i]) << (8 * i)
                    }
                    pos += extra
                }
                literalLength += 1
                guard pos + literalLength <= bytes.count,
                      out.count + literalLength <= length else { return nil }
                out.append(contentsOf: bytes[pos..<(pos + literalLength)])
                pos += literalLength
            case 1:
                let copyLength = 4 + Int((tag >> 2) & 0x7)
                guard pos < bytes.count else { return nil }
                let offset = (Int(tag & 0xe0) << 3) | Int(bytes[pos])
                pos += 1
                guard copyLengthOK(offset, copyLength, out.count, length)
                else { return nil }
                for _ in 0..<copyLength { out.append(out[out.count - offset]) }
            case 2:
                let copyLength = 1 + Int(tag >> 2)
                guard pos + 2 <= bytes.count else { return nil }
                let offset = Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8)
                pos += 2
                guard copyLengthOK(offset, copyLength, out.count, length)
                else { return nil }
                for _ in 0..<copyLength { out.append(out[out.count - offset]) }
            default:
                let copyLength = 1 + Int(tag >> 2)
                guard pos + 4 <= bytes.count else { return nil }
                var offset = 0
                for i in 0..<4 { offset |= Int(bytes[pos + i]) << (8 * i) }
                pos += 4
                guard copyLengthOK(offset, copyLength, out.count, length)
                else { return nil }
                for _ in 0..<copyLength { out.append(out[out.count - offset]) }
            }
        }
        guard out.count == length else { return nil }
        return Block(output: Data(out), consumed: pos - start)
    }

    private static func copyLengthOK(
        _ offset: Int, _ copyLength: Int, _ produced: Int, _ total: Int
    ) -> Bool {
        offset >= 1 && offset <= produced && produced + copyLength <= total
    }

    /// Convenience for a block that starts at the top of a blob.
    static func decompressBlock(_ data: Data, maxOutput: Int) -> Block? {
        decompressBlock([UInt8](data), start: 0, maxOutput: maxOutput)
    }

    // MARK: - Framed format

    static let framedStreamIdentifier: [UInt8] =
        [0xff, 0x06, 0x00, 0x00, 0x73, 0x4e, 0x61, 0x50, 0x70, 0x59] // ....sNaPpY

    static func isFramedStream(_ bytes: [UInt8], start: Int) -> Bool {
        guard start + framedStreamIdentifier.count <= bytes.count else { return false }
        return Array(bytes[start..<(start + framedStreamIdentifier.count)])
            == framedStreamIdentifier
    }

    /// Parses a framed stream that starts at `start` (which
    /// must hold the stream identifier). Returns the chunks in
    /// order; parsing stops after a truncated or reserved
    /// chunk, which is included as the last entry.
    static func parseFramed(
        _ bytes: [UInt8], start: Int, maxOutputPerChunk: Int
    ) -> [FramedChunk]? {
        guard isFramedStream(bytes, start: start) else { return nil }
        var chunks: [FramedChunk] = []
        var pos = start + framedStreamIdentifier.count
        while pos + 4 <= bytes.count {
            let type = bytes[pos]
            let bodyLength = Int(bytes[pos + 1])
                | (Int(bytes[pos + 2]) << 8) | (Int(bytes[pos + 3]) << 16)
            let bodyStart = pos + 4
            guard bodyStart + bodyLength <= bytes.count else {
                chunks.append(FramedChunk(
                    offset: pos, type: type, output: nil, note: "truncated"))
                return chunks
            }
            let body = Array(bytes[bodyStart..<(bodyStart + bodyLength)])
            switch type {
            case 0x00:
                guard bodyLength >= 4 else {
                    chunks.append(FramedChunk(
                        offset: pos, type: type, output: nil, note: "short body"))
                    break
                }
                if let block = decompressBlock(
                    body, start: 4, maxOutput: maxOutputPerChunk) {
                    let stored = UInt32(body[0])
                        | (UInt32(body[1]) << 8)
                        | (UInt32(body[2]) << 16)
                        | (UInt32(body[3]) << 24)
                    let ok = unmaskCRC(stored) == crc32c([UInt8](block.output))
                    chunks.append(FramedChunk(
                        offset: pos, type: type, output: block.output,
                        note: ok ? "crc ok" : "crc MISMATCH"))
                } else {
                    chunks.append(FramedChunk(
                        offset: pos, type: type, output: nil,
                        note: "snappy failed"))
                }
            case 0x01:
                guard bodyLength >= 4 else {
                    chunks.append(FramedChunk(
                        offset: pos, type: type, output: nil, note: "short body"))
                    break
                }
                let raw = Array(body[4...])
                let stored = UInt32(body[0])
                    | (UInt32(body[1]) << 8)
                    | (UInt32(body[2]) << 16)
                    | (UInt32(body[3]) << 24)
                let ok = unmaskCRC(stored) == crc32c(raw)
                chunks.append(FramedChunk(
                    offset: pos, type: type, output: Data(raw),
                    note: ok ? "crc ok" : "crc MISMATCH"))
            case 0xff:
                chunks.append(FramedChunk(
                    offset: pos, type: type, output: nil,
                    note: "stream identifier"))
            case 0xfe, 0x80...0xfd:
                chunks.append(FramedChunk(
                    offset: pos, type: type, output: nil, note: "skipped"))
            default:
                chunks.append(FramedChunk(
                    offset: pos, type: type, output: nil,
                    note: "reserved chunk type"))
                return chunks
            }
            pos = bodyStart + bodyLength
        }
        return chunks
    }

    // MARK: - Encoder (equal-length recompression)

    /// One element of a block being encoded: a literal run
    /// (a range of the output bytes) or a copy from earlier
    /// output. Only the rocksdb writer uses the encoder, and
    /// only through `compressBlockEqualLength`.
    private enum EncodeElement {
        case literal(start: Int, length: Int)
        case copy(offset: Int, length: Int)

        /// A literal short enough that splitting it in two
        /// keeps both pieces on one-byte headers, so the split
        /// grows the encoded size by exactly one byte.
        var isShortSplittableLiteral: Bool {
            if case .literal(_, let length) = self {
                return length >= 2 && length <= 60
            }
            return false
        }
    }

    private static func varintBytes(_ value: Int) -> [UInt8] {
        var out: [UInt8] = []
        var rest = value
        while true {
            let byte = UInt8(rest & 0x7f)
            rest >>= 7
            if rest == 0 {
                out.append(byte)
                return out
            }
            out.append(byte | 0x80)
        }
    }

    /// Header bytes for a literal of `length` (>= 1): the tag
    /// byte plus the extra length bytes for the 60...63 forms.
    private static func literalHeaderSize(_ length: Int) -> Int {
        switch length {
        case 1...60: return 1
        case 61...256: return 2
        case 257...65_536: return 3
        case 65_537...16_777_216: return 4
        default: return 5
        }
    }

    /// Encoded size of one copy element, choosing the cheapest
    /// form that fits; nil when no form fits (length > 64).
    private static func copyElementSize(offset: Int, length: Int) -> Int? {
        if length >= 4 && length <= 11 && offset <= 2047 { return 2 }
        if length >= 1 && length <= 64 && offset <= 65_535 { return 3 }
        if length >= 1 && length <= 64 { return 5 }
        return nil
    }

    private static func elementsSize(_ elements: [EncodeElement]) -> Int {
        var total = 0
        for element in elements {
            switch element {
            case .literal(_, let length):
                total += literalHeaderSize(length) + length
            case .copy(let offset, let length):
                total += copyElementSize(offset: offset, length: length) ?? 5
            }
        }
        return total
    }

    private static func serializeElements(
        _ elements: [EncodeElement], output: [UInt8]
    ) -> [UInt8] {
        var out: [UInt8] = []
        for element in elements {
            switch element {
            case .literal(let start, let length):
                let n = length - 1
                if length <= 60 {
                    out.append(UInt8(n << 2))
                } else if length <= 256 {
                    out.append(60 << 2)
                    out.append(UInt8(n))
                } else if length <= 65_536 {
                    out.append(61 << 2)
                    out.append(UInt8(n & 0xff))
                    out.append(UInt8((n >> 8) & 0xff))
                } else if length <= 16_777_216 {
                    out.append(62 << 2)
                    for i in 0..<3 { out.append(UInt8((n >> (8 * i)) & 0xff)) }
                } else {
                    out.append(63 << 2)
                    for i in 0..<4 { out.append(UInt8((n >> (8 * i)) & 0xff)) }
                }
                out.append(contentsOf: output[start..<(start + length)])
            case .copy(let offset, let length):
                if length >= 4 && length <= 11 && offset <= 2047 {
                    out.append(UInt8(1 | ((length - 4) << 2) | ((offset >> 8) << 5)))
                    out.append(UInt8(offset & 0xff))
                } else if offset <= 65_535 {
                    out.append(UInt8(2 | ((length - 1) << 2)))
                    out.append(UInt8(offset & 0xff))
                    out.append(UInt8((offset >> 8) & 0xff))
                } else {
                    out.append(UInt8(3 | ((length - 1) << 2)))
                    for i in 0..<4 { out.append(UInt8((offset >> (8 * i)) & 0xff)) }
                }
            }
        }
        return out
    }

    /// Greedy hash-table matcher. Ratio is secondary — the
    /// caller falls back to literal-only encoding and pads —
    /// so the matcher stays simple: one candidate per 4-byte
    /// sequence, matches capped at 64 (one element's maximum).
    private static func greedyElements(_ output: [UInt8]) -> [EncodeElement] {
        let count = output.count
        guard count > 0 else { return [] }
        var elements: [EncodeElement] = []
        var table: [Int: Int] = [:]
        func key(at pos: Int) -> Int {
            Int(output[pos]) | (Int(output[pos + 1]) << 8)
                | (Int(output[pos + 2]) << 16) | (Int(output[pos + 3]) << 24)
        }
        var literalStart = 0
        var pos = 0
        while pos < count {
            var matched = false
            if pos + 4 <= count {
                let k = key(at: pos)
                if let candidate = table[k], candidate < pos {
                    var length = 0
                    while pos + length < count, length < 64,
                          output[candidate + length] == output[pos + length] {
                        length += 1
                    }
                    if length >= 4 {
                        if pos > literalStart {
                            elements.append(.literal(
                                start: literalStart, length: pos - literalStart))
                        }
                        elements.append(.copy(
                            offset: pos - candidate, length: length))
                        pos += length
                        literalStart = pos
                        matched = true
                    }
                }
                if !matched { table[k] = pos }
            }
            if !matched { pos += 1 }
        }
        if literalStart < count {
            elements.append(.literal(start: literalStart, length: count - literalStart))
        }
        return elements
    }

    private static func literalElements(_ output: [UInt8]) -> [EncodeElement] {
        output.isEmpty ? [] : [.literal(start: 0, length: output.count)]
    }

    /// Grows an element list's serialized size to exactly
    /// `target` by splitting literals. Splitting a literal of
    /// length 2...60 into 1 + rest grows the total by exactly
    /// one byte; a longer literal is first cut into a 60-byte
    /// head plus the rest, which never shrinks the total and
    /// creates a short literal to split further. Returns false
    /// when the exact target is unreachable.
    private static func padElements(
        _ elements: inout [EncodeElement], to target: Int
    ) -> Bool {
        var size = elementsSize(elements)
        guard size <= target else { return false }
        var steps = 0
        while size < target {
            steps += 1
            guard steps <= 1_000_000 else { return false }
            if let index = elements.firstIndex(where: { $0.isShortSplittableLiteral }),
               case .literal(let start, let length) = elements[index] {
                elements.replaceSubrange(index...index, with: [
                    .literal(start: start, length: 1),
                    .literal(start: start + 1, length: length - 1),
                ])
                size += 1
                continue
            }
            guard let index = elements.firstIndex(where: {
                if case .literal(_, let length) = $0 { return length > 60 }
                return false
            }), case .literal(let start, let length) = elements[index] else {
                return false
            }
            elements.replaceSubrange(index...index, with: [
                .literal(start: start, length: 60),
                .literal(start: start + 60, length: length - 60),
            ])
            size = elementsSize(elements)
            guard size <= target else { return false }
        }
        return size == target
    }

    /// Recompresses `output` so the block is EXACTLY
    /// `targetLength` bytes — the only shape the rocksdb
    /// writer may substitute for an existing block, because
    /// the surrounding file's offsets and checksums are
    /// computed over fixed ranges. Tries a greedy encoding,
    /// then literal-only, padding either by literal splitting.
    /// The result is verified through the decoder above
    /// before it is returned; nil means no exact-length
    /// encoding was found and the original bytes must be
    /// left untouched.
    static func compressBlockEqualLength(_ output: Data, targetLength: Int) -> Data? {
        let bytes = [UInt8](output)
        let preamble = varintBytes(bytes.count)
        let budget = targetLength - preamble.count
        guard budget >= 0 else { return nil }
        if bytes.isEmpty { return budget == 0 ? Data(preamble) : nil }
        for elements in [greedyElements(bytes), literalElements(bytes)] {
            var candidate = elements
            guard padElements(&candidate, to: budget) else { continue }
            let block = preamble + serializeElements(candidate, output: bytes)
            guard block.count == targetLength else { continue }
            guard let back = decompressBlock(block, start: 0, maxOutput: bytes.count),
                  back.consumed == block.count, back.output == output else { continue }
            return Data(block)
        }
        return nil
    }

    // MARK: - CRC32C (Castagnoli), for framed chunk checks

    private static let crcTable: [UInt32] = {
        var table: [UInt32] = []
        for i in 0..<256 {
            var crc = UInt32(i)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0x82f63b78 : 0)
            }
            table.append(crc)
        }
        return table
    }()

    static func crc32c(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in bytes {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffff_ffff
    }

    /// The framed format stores CRCs masked:
    /// ((crc >> 15) | (crc << 17)) + 0xa282ead8, all mod 2^32.
    static func maskCRC(_ crc: UInt32) -> UInt32 {
        ((crc >> 15) | (crc << 17)) &+ 0xa282_ead8
    }

    static func unmaskCRC(_ masked: UInt32) -> UInt32 {
        let rotated = masked &- 0xa282_ead8
        return (rotated >> 17) | (rotated << 15)
    }
}
