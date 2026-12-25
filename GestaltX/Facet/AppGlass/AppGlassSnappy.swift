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
