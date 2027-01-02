// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGlassDouyinRocksDB.swift
//  Douyin Liquid Glass writer, rocksdb route: the
//  equal-length patch.
//
//  Three real devices (2026-12-25, probe v3/v4) settled
//  that Douyin's live AB store is `Library/AWEStorage/
//  rocksdb`, not the UnifyStorage.sqlite file the legacy
//  writer patches: on the newest install the sqlite file is
//  an empty shell and the experiment dictionary lives in
//  rocksdb, Snappy-compressed. Writing the sqlite copy
//  there reports success and changes nothing the app reads.
//
//  RocksDB files are length-accounted everywhere — block
//  offsets, record lengths, masked CRC32C checksums — so
//  the only safe in-place edit is one that changes NO
//  length: in the decoded experiment dictionary (an
//  NSKeyedArchiver bplist), a boolean is a single marker
//  byte (0x08 false / 0x09 true). When — and only when —
//  every glass key already exists as a boolean, the patch
//  flips those bytes, recompresses the enclosing Snappy
//  block to EXACTLY its original length, and recomputes
//  the one checksum that covers the changed range (SST
//  block trailer, framed chunk CRC, WAL record CRC or
//  BlobDB record CRC, each verified against the original
//  bytes before it is trusted). Any shape this cannot
//  prove — a missing key, a non-boolean value, a ttzip
//  (zstd) layer (the vendored zstd is decompress-only, so
//  the layer cannot be re-wrapped at equal length), an
//  unverifiable frame — refuses the whole order with zero
//  writes. Every file is backed up (timestamped, never
//  overwritten) before the first write, and a failed
//  read-back restores every file from that backup.
//

import Foundation

// MARK: - Census

enum DouyinGlassKeyState: Equatable {
    /// Byte offset of the value's marker byte within the
    /// stored block; -1 when the census came from a decoded
    /// dictionary whose bytes are not addressable (ttzip).
    case bool(offsetInBlock: Int, value: Bool)
    case absent
    case other(String)
}

/// The 30 glass keys' states in one decoded experiment
/// dictionary, through the same classification the probe
/// reports (absent / bool / other), so the writer and the
/// probe can never disagree about what is in a copy.
struct DouyinRocksCensus: Equatable {
    let states: [String: DouyinGlassKeyState]
    let topKeyCount: Int

    var presentCount: Int {
        states.values.filter { $0 != .absent }.count
    }

    var missingCount: Int {
        AppGlassStore.douyinGlassKeys.count - presentCount
    }

    var nonBoolPresent: [(key: String, kind: String)] {
        states.compactMap { key, state in
            if case .other(let kind) = state { return (key, kind) }
            return nil
        }
    }

    /// Every glass key present and boolean (offsets may be
    /// -1 for decoded-only censuses).
    var complete: Bool {
        presentCount == AppGlassStore.douyinGlassKeys.count
            && nonBoolPresent.isEmpty
    }

    var allTrue: Bool {
        states.count == AppGlassStore.douyinGlassKeys.count
            && states.values.allSatisfy {
                if case .bool(_, let value) = $0 { return value }
                return false
            }
    }

    var allPresentFalse: Bool {
        presentCount > 0 && states.values.allSatisfy {
            if case .bool(_, let value) = $0 { return !value }
            if case .absent = $0 { return true }
            return false
        }
    }

    var masterOn: Bool? {
        guard let state = states[AppGlassStore.douyinMasterKey],
              case .bool(_, let value) = state else { return nil }
        return value
    }

    /// Offset-free classification of one key, for comparing
    /// a byte-level census against a decoded-dictionary one.
    func classification(of key: String) -> String {
        guard let state = states[key] else { return "absent" }
        switch state {
        case .bool(_, let value): return value ? "bool true" : "bool false"
        case .absent: return "absent"
        case .other(let kind): return "other \(kind)"
        }
    }
}

// MARK: - Copy forms

/// How one physical copy of the experiment dictionary sits
/// in its file, and what must be recomputed after a patch.
/// Ranges are file offsets; `blockInOutput` is the stored
/// block's range inside the Snappy block's decompressed
/// output. A form is only assigned after the covering
/// checksum has been verified against the original bytes
/// (SST trailer, blob record header, WAL record, framed
/// chunk) or the format carries no checksum (whole-file
/// block); anything else is `.unwritable` with the reason.
enum DouyinRocksForm: Equatable {
    case rawWholeFile(blockRange: Range<Int>)
    case rawWAL(blockRange: Range<Int>, payloadRange: Range<Int>,
                crcOffset: Int, recordType: UInt8)
    case rawBlob(blockRange: Range<Int>, valueRange: Range<Int>,
                 keyRange: Range<Int>, crcOffset: Int)
    case rawFramed(blockRange: Range<Int>, payloadRange: Range<Int>, crcOffset: Int)
    case snappyWholeFile(blockRange: Range<Int>, blockInOutput: Range<Int>)
    case snappyFramed(blockRange: Range<Int>, crcOffset: Int, blockInOutput: Range<Int>)
    case snappySST(blockRange: Range<Int>, blockInOutput: Range<Int>)
    case snappyBlob(blockRange: Range<Int>, keyRange: Range<Int>,
                    crcOffset: Int, blockInOutput: Range<Int>)
    case unwritable(reason: String)

    var isWritable: Bool {
        if case .unwritable = self { return false }
        return true
    }

    var unwritableReason: String? {
        if case .unwritable(let reason) = self { return reason }
        return nil
    }

    /// The outermost byte range this copy occupies in its
    /// file (the Snappy block for compressed forms, the
    /// stored block itself for raw forms).
    var outerRange: Range<Int> {
        switch self {
        case .rawWholeFile(let range), .rawWAL(let range, _, _, _),
             .rawBlob(let range, _, _, _), .rawFramed(let range, _, _),
             .snappyWholeFile(let range, _), .snappyFramed(let range, _, _),
             .snappySST(let range, _), .snappyBlob(let range, _, _, _):
            return range
        case .unwritable:
            return 0..<0
        }
    }
}

struct DouyinRocksCopy: Equatable {
    let fileRelative: String
    let form: DouyinRocksForm
    let census: DouyinRocksCensus
    /// SHA-256 prefix of the stored block bytes, so a patch
    /// run refuses to write through stale ranges when the
    /// bytes under them are not the bytes that were censused.
    let blockSHA: String
    /// True when the copy was identified through a storage
    /// key naming persistDataKey (WAL / blob record / SST
    /// entry), not by content alone.
    let keyAnchored: Bool
}

enum DouyinRocksGate: Equatable {
    case ok
    case incomplete(missing: Int)
    case refused(String)
}

enum DouyinPatchFailure: Error {
    case extractFailed(String)
    case fingerprintMismatch(String)
    case rebuildFailed(String)

    var detail: String {
        switch self {
        case .extractFailed(let what): return "extract failed: \(what)"
        case .fingerprintMismatch(let what): return "bytes changed since census: \(what)"
        case .rebuildFailed(let what): return "rebuild failed: \(what)"
        }
    }
}

// MARK: - Patcher (pure byte transforms; no file IO)

enum DouyinRocksPatcher {

    /// Decompressed-size cap for one block, matching the
    /// probe's file cap class.
    private static let maxOutput = 64 * 1024 * 1024

    private static let fileCap = 64 * 1024 * 1024

    // MARK: Byte helpers

    static func findBytes(_ data: Data, _ needle: Data, from: Int) -> Int? {
        guard from >= 0, from < data.count, !needle.isEmpty else { return nil }
        return data.range(of: needle, options: [],
                          in: from..<data.endIndex)?.lowerBound
    }

    static func findBytes(_ bytes: [UInt8], _ needle: [UInt8], from: Int) -> Int? {
        guard from >= 0, from + needle.count <= bytes.count else { return nil }
        let last = bytes.count - needle.count
        var at = from
        while at <= last {
            if Array(bytes[at..<(at + needle.count)]) == needle { return at }
            at += 1
        }
        return nil
    }

    static func le16(_ bytes: [UInt8], _ at: Int) -> Int {
        Int(bytes[at]) | (Int(bytes[at + 1]) << 8)
    }

    static func le32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8)
            | (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
    }

    static func writeLE32(_ bytes: inout [UInt8], at: Int, value: UInt32) {
        bytes[at] = UInt8(value & 0xff)
        bytes[at + 1] = UInt8((value >> 8) & 0xff)
        bytes[at + 2] = UInt8((value >> 16) & 0xff)
        bytes[at + 3] = UInt8((value >> 24) & 0xff)
    }

    static func readVarint(_ bytes: [UInt8], at pos: Int) -> (value: Int, next: Int)? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        var at = pos
        while at < bytes.count, shift <= 63 {
            let byte = bytes[at]
            at += 1
            value |= UInt64(byte & 0x7f) << shift
            shift += 7
            if byte & 0x80 == 0 {
                guard value <= UInt64(Int.max) else { return nil }
                return (Int(value), at)
            }
        }
        return nil
    }

    static func shaPrefix(_ data: Data) -> String {
        String(BackupEngine.sha256Hex(of: data).prefix(16))
    }

    // MARK: Census builders

    static func census(from parsed: AppGlassBplist.Parsed) -> DouyinRocksCensus {
        var byKey: [String: AppGlassBplist.Entry] = [:]
        for entry in parsed.rootEntries where byKey[entry.key] == nil {
            byKey[entry.key] = entry
        }
        var states: [String: DouyinGlassKeyState] = [:]
        for key in AppGlassStore.douyinGlassKeys {
            if let entry = byKey[key] {
                switch entry.valueKind {
                case .bool(let value):
                    states[key] = .bool(
                        offsetInBlock: entry.valueMarkerOffset ?? -1, value: value)
                default:
                    states[key] = .other(entry.valueKind.description)
                }
            } else {
                states[key] = .absent
            }
        }
        return DouyinRocksCensus(states: states, topKeyCount: parsed.topKeyCount)
    }

    static func census(from dict: NSDictionary) -> DouyinRocksCensus {
        var states: [String: DouyinGlassKeyState] = [:]
        for key in AppGlassStore.douyinGlassKeys {
            guard let value = dict[key] else {
                states[key] = .absent
                continue
            }
            if let number = value as? NSNumber {
                states[key] = CFGetTypeID(number) == CFBooleanGetTypeID()
                    ? .bool(offsetInBlock: -1, value: number.boolValue)
                    : .other("number")
            } else if value is String {
                states[key] = .other("string")
            } else if value is NSDictionary {
                states[key] = .other("dict")
            } else if value is [Any] {
                states[key] = .other("array")
            } else {
                states[key] = .other("other")
            }
        }
        return DouyinRocksCensus(states: states, topKeyCount: dict.count)
    }

    /// Whether two censuses classify every glass key the
    /// same way (offsets ignored — a byte census and a
    /// decoded census of the same block must agree here, or
    /// the block is not trusted).
    static func censusesAgree(_ a: DouyinRocksCensus, _ b: DouyinRocksCensus) -> Bool {
        a.topKeyCount == b.topKeyCount
            && AppGlassStore.douyinGlassKeys.allSatisfy {
                a.classification(of: $0) == b.classification(of: $0)
            }
    }

    // MARK: Stored-block classification

    private enum StoredBlock {
        case bplist(census: DouyinRocksCensus, blockBytes: Data,
                    rangeInRegion: Range<Int>, mismatch: Bool)
        case ttzip(census: DouyinRocksCensus)
        case other
    }

    /// Classifies one candidate stored block (a byte slice
    /// starting at a bplist00 / ttzip magic). `requireGlass`
    /// drops dictionaries with no glass keys — content mining
    /// only cares about glass-bearing dictionaries, while
    /// key-anchored passes also want the persist dictionary
    /// when it carries none yet.
    private static func classifyStoredBlock(
        _ slice: Data, requireGlass: Bool
    ) -> StoredBlock {
        if slice.starts(with: Data("bplist00".utf8)) {
            guard let (parsed, end) = AppGlassBplist.parseEmbedded(slice, start: 0)
            else { return .other }
            let block = slice.subdata(in: 0..<end)
            let parsedCensus = census(from: parsed)
            if requireGlass, parsedCensus.presentCount == 0 { return .other }
            var mismatch = false
            if let dict = AppGlassStore.douyinDecodeBlock(block) {
                mismatch = !censusesAgree(parsedCensus, census(from: dict))
            } else {
                mismatch = true
            }
            return .bplist(
                census: parsedCensus, blockBytes: block,
                rangeInRegion: 0..<end, mismatch: mismatch)
        }
        if slice.starts(with: Data("ttzip".utf8)) {
            guard let dict = AppGlassStore.douyinDecodeBlock(slice)
            else { return .other }
            let decoded = census(from: dict)
            if requireGlass, decoded.presentCount == 0 { return .other }
            return .ttzip(census: decoded)
        }
        return .other
    }

    /// Mines one decompressed region (or a raw file) for
    /// stored blocks: at the region start and at every
    /// bplist00 / ttzip magic, mirroring probe v4's mining
    /// so writer and probe see the same dictionaries.
    private static func mineRegion(
        _ region: Data, requireGlass: Bool
    ) -> [(block: StoredBlock, offset: Int)] {
        var offsets: [Int] = [0]
        for magic in ["bplist00", "ttzip"] {
            var from = 0
            while offsets.count < 9,
                  let at = findBytes(region, Data(magic.utf8), from: from) {
                offsets.append(at)
                from = at + 1
            }
        }
        var out: [(block: StoredBlock, offset: Int)] = []
        var seenRanges: [Range<Int>] = []
        for offset in Set(offsets).sorted() {
            guard offset < region.count else { continue }
            let slice = region.subdata(in: offset..<region.count)
            switch classifyStoredBlock(slice, requireGlass: requireGlass) {
            case .bplist(let census, let blockBytes, let range, let mismatch):
                let absolute = (offset + range.lowerBound)..<(offset + range.upperBound)
                guard !seenRanges.contains(absolute) else { continue }
                seenRanges.append(absolute)
                out.append((.bplist(
                    census: census, blockBytes: blockBytes,
                    rangeInRegion: absolute, mismatch: mismatch), offset))
            case .ttzip(let census):
                out.append((.ttzip(census: census), offset))
            case .other:
                continue
            }
        }
        return out
    }
}

// MARK: - Regions and frame attribution

extension DouyinRocksPatcher {

    private enum RegionSource: Equatable {
        case wholeFile
        case framed(crcOffset: Int, crcOK: Bool)
        case embedded
    }

    private struct RegionHit {
        let output: Data
        let blockRange: Range<Int>
        let source: RegionSource
    }

    private static let regionSamples = [
        "persistDataKey", "abtestManager", "ttk_tabbar",
        "__hybrid.swift.abtest.storage.key__",
    ]

    /// Mirror of probe v4's plausibility test for a
    /// decompressed region, so the writer mines exactly the
    /// regions the probe would call real.
    private static func regionPlausible(_ output: Data) -> Bool {
        if output.starts(with: Data("bplist00".utf8))
            || output.starts(with: Data("ttzip".utf8)) { return true }
        for sample in regionSamples
        where output.range(of: Data(sample.utf8)) != nil { return true }
        let head = output.prefix(4096)
        guard !head.isEmpty else { return false }
        let printable = head.filter {
            $0 == 0x09 || $0 == 0x0a || $0 == 0x0d || ($0 >= 0x20 && $0 < 0x7f)
        }.count
        return printable * 10 >= head.count * 9
    }

    /// Sliding scan for raw Snappy blocks embedded in a
    /// larger file (probe v4's algorithm): an offset is only
    /// worth a full decode when its varint preamble declares
    /// a plausible size, and a decode only counts when the
    /// result also looks like real content.
    private static func snappyScan(_ bytes: [UInt8]) -> [RegionHit] {
        var hits: [RegionHit] = []
        var offset = 0
        while offset < bytes.count, hits.count < 50 {
            guard let declared = AppGlassSnappy.declaredLength(bytes, start: offset),
                  declared >= 64, declared <= maxOutput else {
                offset += 1
                continue
            }
            if let block = AppGlassSnappy.decompressBlock(
                bytes, start: offset, maxOutput: maxOutput),
               block.consumed >= 10,
               regionPlausible(block.output) {
                hits.append(RegionHit(
                    output: block.output,
                    blockRange: offset..<(offset + block.consumed),
                    source: .embedded))
                // A false-positive hit inside uncompressed
                // content (a bplist value, say) can straddle
                // the start of a real block that follows it;
                // jumping straight past the hit would skip
                // that block entirely, and whether it was
                // skipped would depend on the byte layout.
                // Rescan the hit's interior one byte at a
                // time so every offset in the file is tried
                // as a block start exactly once: garbage
                // decodes die at mining, real blocks are
                // always found.
                var inner = offset + 1
                let hitEnd = offset + block.consumed
                while inner < hitEnd, hits.count < 50 {
                    if let declared = AppGlassSnappy.declaredLength(
                        bytes, start: inner),
                       declared >= 64, declared <= maxOutput,
                       let innerBlock = AppGlassSnappy.decompressBlock(
                           bytes, start: inner, maxOutput: maxOutput),
                       innerBlock.consumed >= 10,
                       regionPlausible(innerBlock.output) {
                        hits.append(RegionHit(
                            output: innerBlock.output,
                            blockRange: inner..<(inner + innerBlock.consumed),
                            source: .embedded))
                    }
                    inner += 1
                }
                offset = hitEnd
            } else {
                offset += 1
            }
        }
        return hits
    }

    /// All decompressed regions of one file: a whole-file
    /// raw block, framed streams (with each compressed
    /// chunk's CRC state), and the embedded sliding scan —
    /// deduplicated by block range, most-structured source
    /// first. Framed UNCOMPRESSED chunks are returned
    /// separately as raw regions with their chunk CRC.
    private static func regions(
        in bytes: [UInt8]
    ) -> (hits: [RegionHit],
          framedRaw: [(payload: Range<Int>, crcOffset: Int, crcOK: Bool)]) {
        var hits: [RegionHit] = []
        var framedRaw: [(payload: Range<Int>, crcOffset: Int, crcOK: Bool)] = []
        if let block = AppGlassSnappy.decompressBlock(
            bytes, start: 0, maxOutput: maxOutput) {
            hits.append(RegionHit(
                output: block.output,
                blockRange: 0..<block.consumed, source: .wholeFile))
        }
        let identifier = Data(AppGlassSnappy.framedStreamIdentifier)
        let data = Data(bytes)
        var streams = 0
        var from = 0
        while streams < 4, let at = findBytes(data, identifier, from: from) {
            if let chunks = AppGlassSnappy.parseFramed(
                bytes, start: at, maxOutputPerChunk: maxOutput) {
                streams += 1
                for chunk in chunks {
                    let bodyStart = chunk.offset + 4
                    guard bodyStart + 4 <= bytes.count else { continue }
                    let bodyLength = Int(bytes[chunk.offset + 1])
                        | (Int(bytes[chunk.offset + 2]) << 8)
                        | (Int(bytes[chunk.offset + 3]) << 16)
                    if chunk.type == 0x00, chunk.output != nil,
                       let block = AppGlassSnappy.decompressBlock(
                           bytes, start: bodyStart + 4, maxOutput: maxOutput) {
                        hits.append(RegionHit(
                            output: block.output,
                            blockRange: (bodyStart + 4)..<(bodyStart + 4 + block.consumed),
                            source: .framed(
                                crcOffset: bodyStart,
                                crcOK: chunk.note == "crc ok")))
                    } else if chunk.type == 0x01, chunk.output != nil {
                        framedRaw.append((
                            payload: (bodyStart + 4)..<(bodyStart + bodyLength),
                            crcOffset: bodyStart,
                            crcOK: chunk.note == "crc ok"))
                    }
                }
            }
            from = at + 1
        }
        hits.append(contentsOf: snappyScan(bytes))
        // Dedup by block range: whole-file beats framed
        // beats embedded scan (the scan also finds the other
        // two routes' blocks).
        func priority(_ source: RegionSource) -> Int {
            switch source {
            case .wholeFile: return 0
            case .framed: return 1
            case .embedded: return 2
            }
        }
        var seen: Set<Range<Int>> = []
        return (hits
            .sorted { priority($0.source) < priority($1.source) }
            .filter { seen.insert($0.blockRange).inserted },
                framedRaw)
    }

    // MARK: WAL (legacy log format)

    struct WALRecordInfo {
        let payloadRange: Range<Int>
        let crcOffset: Int
        let recordType: UInt8
        let crcOK: Bool
    }

    /// Walks legacy-format WAL records (7-byte headers,
    /// 32 KB physical blocks). The walk stops at the first
    /// structural inconsistency; a record's CRC is verified
    /// as it is read, and only CRC-valid FULL records are
    /// ever trusted with a copy.
    static func walRecords(_ bytes: [UInt8]) -> [WALRecordInfo] {
        var records: [WALRecordInfo] = []
        var pos = 0
        while pos + 7 <= bytes.count {
            let blockRemaining = 32768 - (pos % 32768)
            if blockRemaining < 7 { pos += blockRemaining; continue }
            let stored = le32(bytes, pos)
            let length = le16(bytes, pos + 4)
            let type = bytes[pos + 6]
            if length == 0 && type == 0 { pos += blockRemaining; continue }
            guard pos + 7 + length <= bytes.count else { break }
            let payload = (pos + 7)..<(pos + 7 + length)
            var input: [UInt8] = [type]
            input.append(contentsOf: bytes[payload])
            let ok = AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input)) == stored
            records.append(WALRecordInfo(
                payloadRange: payload, crcOffset: pos,
                recordType: type, crcOK: ok))
            pos += 7 + length
        }
        return records
    }

    /// The CRC-valid FULL WAL record whose payload fully
    /// contains `blockRange`, if any.
    static func walAttribution(
        _ bytes: [UInt8], blockRange: Range<Int>
    ) -> WALRecordInfo? {
        walRecords(bytes).first {
            $0.recordType == 1 && $0.crcOK
                && $0.payloadRange.lowerBound <= blockRange.lowerBound
                && blockRange.upperBound <= $0.payloadRange.upperBound
        }
    }

    // MARK: BlobDB records

    struct BlobRecordInfo {
        let crcOffset: Int
        let keyRange: Range<Int>
        let valueRange: Range<Int>
    }

    /// Verifies a blob record header ending at `valueStart`:
    /// masked CRC32C over key||value, stored 4 bytes before
    /// the key-size varint. This is a proof, not a guess —
    /// the header is only believed when the CRC matches.
    private static func blobVerify(
        _ bytes: [UInt8], headerStart: Int, keyRange: Range<Int>,
        valueRange: Range<Int>
    ) -> BlobRecordInfo? {
        guard headerStart >= 4 else { return nil }
        let stored = le32(bytes, headerStart - 4)
        var input = Array(bytes[keyRange])
        input.append(contentsOf: bytes[valueRange])
        guard AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input)) == stored
        else { return nil }
        return BlobRecordInfo(
            crcOffset: headerStart - 4, keyRange: keyRange, valueRange: valueRange)
    }

    /// Forward walk of a blob file: records are
    /// (crc, key-size varint, value-size varint, key, value)
    /// back to back. Stops at the first record whose CRC
    /// does not verify (file footer, a torn tail, or a
    /// format this walk does not know).
    static func blobRecords(_ bytes: [UInt8]) -> [BlobRecordInfo] {
        var out: [BlobRecordInfo] = []
        var pos = 0
        while pos + 4 < bytes.count {
            guard let (keyLength, p1) = readVarint(bytes, at: pos + 4),
                  let (valueLength, p2) = readVarint(bytes, at: p1),
                  keyLength <= 8192, valueLength <= fileCap,
                  p2 + keyLength + valueLength <= bytes.count,
                  let record = blobVerify(
                      bytes, headerStart: pos + 4,
                      keyRange: p2..<(p2 + keyLength),
                      valueRange: (p2 + keyLength)..<(p2 + keyLength + valueLength))
            else { break }
            out.append(record)
            pos = record.valueRange.upperBound
        }
        return out
    }

    /// Backward attribution for a value the forward walk did
    /// not reach: try every header start in the window
    /// before the value and keep the one whose CRC verifies.
    static func blobBackwardAttribution(
        _ bytes: [UInt8], valueRange: Range<Int>
    ) -> BlobRecordInfo? {
        let start = valueRange.lowerBound
        guard start >= 5 else { return nil }
        var headerStart = start - 1
        while headerStart >= max(4, start - 200) {
            if let (keyLength, p1) = readVarint(bytes, at: headerStart),
               p1 <= start,
               let (valueLength, p2) = readVarint(bytes, at: p1),
               p2 + keyLength == start, valueLength == valueRange.count,
               keyLength <= 8192,
               let record = blobVerify(
                   bytes, headerStart: headerStart,
                   keyRange: p2..<start, valueRange: valueRange) {
                return record
            }
            headerStart -= 1
        }
        return nil
    }

    // MARK: SST block trailer

    /// An SST data block ends with a 1-byte compression
    /// type (0x01 = Snappy) and a 4-byte masked CRC32C of
    /// block||type. Both must match the bytes as found.
    static func sstTrailerOK(_ bytes: [UInt8], blockRange: Range<Int>) -> Bool {
        let end = blockRange.upperBound
        guard end + 5 <= bytes.count, bytes[end] == 0x01 else { return false }
        var input = Array(bytes[blockRange])
        input.append(0x01)
        return AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input))
            == le32(bytes, end + 1)
    }

    /// Walks one SST data block's prefix-compressed entries
    /// (restart array at the tail) and returns the value
    /// ranges of entries whose key names `needle`. Used to
    /// anchor the persistDataKey dictionary inside a block
    /// even when it carries no glass keys yet. A malformed
    /// block yields nothing.
    static func sstEntryValues(
        _ output: Data, needle: String
    ) -> [(key: String, valueRange: Range<Int>)] {
        let bytes = [UInt8](output)
        guard bytes.count >= 4 else { return [] }
        let restartCount = Int(le32(bytes, bytes.count - 4))
        guard restartCount >= 1, restartCount <= 100_000 else { return [] }
        let entriesEnd = bytes.count - 4 - 4 * restartCount
        guard entriesEnd > 0 else { return [] }
        var out: [(key: String, valueRange: Range<Int>)] = []
        var pos = 0
        var currentKey: [UInt8] = []
        while pos < entriesEnd {
            guard let (shared, p1) = readVarint(bytes, at: pos),
                  let (nonShared, p2) = readVarint(bytes, at: p1),
                  let (valueLength, p3) = readVarint(bytes, at: p2),
                  shared <= currentKey.count,
                  p3 + nonShared + valueLength <= entriesEnd
            else { return out }
            var key = Array(currentKey.prefix(shared))
            key.append(contentsOf: bytes[p3..<(p3 + nonShared)])
            let valueRange = (p3 + nonShared)..<(p3 + nonShared + valueLength)
            let keyString = String(bytes: key, encoding: .utf8) ?? ""
            if keyString.contains(needle) {
                out.append((keyString, valueRange))
            }
            currentKey = key
            pos = valueRange.upperBound
        }
        return out
    }
}

// MARK: - Locate

extension DouyinRocksPatcher {

    /// Every physical copy of the experiment dictionary in
    /// one rocksdb file, each with its patch form (or the
    /// reason it cannot be patched) and its census. Sources:
    /// decompressed regions (whole-file / framed / embedded
    /// Snappy blocks), raw bytes, and key-anchored records
    /// (WAL batches, blob records, SST entries) — the last
    /// also finds the persistDataKey dictionary when it
    /// carries no glass keys yet.
    static func locate(fileRelative: String, bytes data: Data) -> [DouyinRocksCopy] {
        let bytes = [UInt8](data)
        var copies: [DouyinRocksCopy] = []
        let (hits, framedRaw) = regions(in: bytes)

        // Decompressed regions.
        for hit in hits {
            for (mined, _) in mineRegion(hit.output, requireGlass: true) {
                let form: DouyinRocksForm
                let census: DouyinRocksCensus
                let blockBytes: Data
                switch mined {
                case .ttzip(let minedCensus):
                    census = minedCensus
                    blockBytes = hit.output
                    form = .unwritable(
                        reason: "ttzip（zstd）压缩层暂不支持等长改写")
                case .other:
                    continue
                case .bplist(let minedCensus, let minedBytes, let range, let mismatch):
                    census = minedCensus
                    blockBytes = minedBytes
                    if mismatch {
                        form = .unwritable(reason: "bplist 普查与解档结果不一致")
                    } else {
                        switch hit.source {
                        case .wholeFile where hit.blockRange.upperBound == bytes.count:
                            form = .snappyWholeFile(
                                blockRange: hit.blockRange, blockInOutput: range)
                        case .framed(let crcOffset, let crcOK):
                            form = crcOK
                                ? .snappyFramed(
                                    blockRange: hit.blockRange,
                                    crcOffset: crcOffset, blockInOutput: range)
                                : .unwritable(reason: "framed chunk 的 CRC 与内容不符")
                        case .wholeFile, .embedded:
                            // A block at offset 0 with bytes
                            // after it (every real .sst file
                            // starts with a data block) takes
                            // the embedded route: only a
                            // verified frame makes it writable.
                            if fileRelative.hasSuffix(".sst"),
                               sstTrailerOK(bytes, blockRange: hit.blockRange) {
                                form = .snappySST(
                                    blockRange: hit.blockRange, blockInOutput: range)
                            } else if let blob = blobBackwardAttribution(
                                bytes, valueRange: hit.blockRange) {
                                form = .snappyBlob(
                                    blockRange: hit.blockRange,
                                    keyRange: blob.keyRange,
                                    crcOffset: blob.crcOffset, blockInOutput: range)
                            } else {
                                form = .unwritable(
                                    reason: "嵌入 Snappy 块无可验证的帧结构")
                            }
                        }
                    }
                }
                copies.append(DouyinRocksCopy(
                    fileRelative: fileRelative, form: form, census: census,
                    blockSHA: shaPrefix(blockBytes), keyAnchored: false))
            }

            // SST entry anchoring: the persistDataKey value
            // inside this block, even with no glass keys.
            if fileRelative.hasSuffix(".sst") {
                for entry in sstEntryValues(hit.output, needle: "persistDataKey") {
                    let slice = hit.output.subdata(in: entry.valueRange)
                    switch classifyStoredBlock(slice, requireGlass: false) {
                    case .bplist(let census, let blockBytes, let range, let mismatch):
                        let sstBlockInOutput = (entry.valueRange.lowerBound + range.lowerBound)..<(entry.valueRange.lowerBound + range.upperBound)
                        copies.append(DouyinRocksCopy(
                            fileRelative: fileRelative,
                            form: mismatch
                                ? .unwritable(reason: "bplist 普查与解档结果不一致")
                                : (sstTrailerOK(bytes, blockRange: hit.blockRange)
                                    ? .snappySST(
                                        blockRange: hit.blockRange,
                                        blockInOutput: sstBlockInOutput)
                                    : .unwritable(reason: "SST 块尾校验未通过")),
                            census: census, blockSHA: shaPrefix(blockBytes),
                            keyAnchored: true))
                    case .ttzip(let census):
                        copies.append(DouyinRocksCopy(
                            fileRelative: fileRelative,
                            form: .unwritable(
                                reason: "ttzip（zstd）压缩层暂不支持等长改写"),
                            census: census, blockSHA: shaPrefix(slice),
                            keyAnchored: true))
                    case .other:
                        continue
                    }
                }
            }
        }

        // Raw (uncompressed) stored blocks in the file bytes.
        var magicFrom = 0
        var magicCount = 0
        while magicCount < 64,
              let at = findBytes(data, Data("bplist00".utf8), from: magicFrom) {
            magicFrom = at + 1
            magicCount += 1
            let slice = data.subdata(in: at..<data.count)
            guard case .bplist(let census, let blockBytes, let range, let mismatch)
                    = classifyStoredBlock(slice, requireGlass: true)
            else { continue }
            let blockRange = (at + range.lowerBound)..<(at + range.upperBound)
            let form: DouyinRocksForm
            if mismatch {
                form = .unwritable(reason: "bplist 普查与解档结果不一致")
            } else if let chunk = framedRaw.first(where: {
                $0.payload.lowerBound <= blockRange.lowerBound
                    && blockRange.upperBound <= $0.payload.upperBound
            }) {
                form = chunk.crcOK
                    ? .rawFramed(blockRange: blockRange,
                                 payloadRange: chunk.payload,
                                 crcOffset: chunk.crcOffset)
                    : .unwritable(reason: "framed 未压缩 chunk 的 CRC 与内容不符")
            } else if blockRange == 0..<bytes.count {
                form = .rawWholeFile(blockRange: blockRange)
            } else if fileRelative.hasSuffix(".log") {
                form = walAttribution(bytes, blockRange: blockRange).map {
                    DouyinRocksForm.rawWAL(
                        blockRange: blockRange, payloadRange: $0.payloadRange,
                        crcOffset: $0.crcOffset, recordType: $0.recordType)
                } ?? .unwritable(reason: "WAL 记录定位或 CRC 校验失败")
            } else if fileRelative.hasSuffix(".blob") {
                form = blobBackwardAttribution(bytes, valueRange: blockRange).map {
                    DouyinRocksForm.rawBlob(
                        blockRange: blockRange, valueRange: $0.valueRange,
                        keyRange: $0.keyRange, crcOffset: $0.crcOffset)
                } ?? .unwritable(reason: "Blob 记录头校验失败")
            } else if fileRelative.hasSuffix(".sst") {
                form = .unwritable(reason: "SST 内未压缩块的块边界未定位")
            } else {
                form = .unwritable(reason: "未知文件结构中的未压缩块")
            }
            copies.append(DouyinRocksCopy(
                fileRelative: fileRelative, form: form, census: census,
                blockSHA: shaPrefix(blockBytes), keyAnchored: false))
        }

        // Raw ttzip blocks (decode-only copies still govern:
        // they hold the same dictionary in a form this
        // writer cannot safely rewrite).
        var ttzipFrom = 0
        var ttzipCount = 0
        while ttzipCount < 16,
              let at = findBytes(data, Data("ttzip".utf8), from: ttzipFrom) {
            ttzipFrom = at + 1
            ttzipCount += 1
            let slice = data.subdata(in: at..<data.count)
            guard case .ttzip(let census) = classifyStoredBlock(
                slice, requireGlass: true) else { continue }
            copies.append(DouyinRocksCopy(
                fileRelative: fileRelative,
                form: .unwritable(reason: "ttzip（zstd）压缩层暂不支持等长改写"),
                census: census, blockSHA: shaPrefix(slice), keyAnchored: false))
        }

        // Key-anchored passes: WAL batches and blob records.
        if fileRelative.hasSuffix(".log") {
            copies.append(contentsOf: walAnchoredCopies(
                fileRelative: fileRelative, bytes: bytes))
        }
        if fileRelative.hasSuffix(".blob") {
            copies.append(contentsOf: blobAnchoredCopies(
                fileRelative: fileRelative, bytes: bytes))
        }

        return deduplicated(copies)
    }

    static func locateAll(
        files: [(relative: String, bytes: Data)]
    ) -> [DouyinRocksCopy] {
        files.flatMap { locate(fileRelative: $0.relative, bytes: $0.bytes) }
    }

    /// One physical copy found by several routes (region
    /// mining + anchoring) must appear once: keyed by file,
    /// form and block hash, preferring the anchored /
    /// writable sighting.
    private static func deduplicated(
        _ copies: [DouyinRocksCopy]
    ) -> [DouyinRocksCopy] {
        var seen: [String: DouyinRocksCopy] = [:]
        var order: [String] = []
        for copy in copies {
            let key = copy.fileRelative + "|" + "\(copy.form)" + "|" + copy.blockSHA
            if let existing = seen[key] {
                if copy.keyAnchored && !existing.keyAnchored {
                    seen[key] = copy
                }
            } else {
                seen[key] = copy
                order.append(key)
            }
        }
        return order.compactMap { seen[$0] }
    }

    /// WAL batches: every Put/Merge entry whose key names
    /// persistDataKey, in CRC-valid FULL records. Values
    /// are the stored blocks themselves (WAL values are not
    /// Snappy-compressed).
    private static func walAnchoredCopies(
        fileRelative: String, bytes: [UInt8]
    ) -> [DouyinRocksCopy] {
        var copies: [DouyinRocksCopy] = []
        for record in walRecords(bytes)
        where record.recordType == 1 && record.crcOK {
            let payload = record.payloadRange
            guard payload.count >= 12 else { continue }
            var pos = payload.lowerBound + 12
            batch: while pos < payload.upperBound {
                let tag = bytes[pos]
                pos += 1
                let hasValue: Bool
                switch tag {
                case 1, 2, 5: hasValue = true
                case 0, 3: hasValue = false
                case 4: hasValue = false   // range deletion: second key below
                case 15, 18, 20:           // column-family variants
                    hasValue = true
                    guard let (_, next) = readVarint(bytes, at: pos)
                    else { break batch }
                    pos = next
                case 16, 17, 19:
                    hasValue = false
                    guard let (_, next) = readVarint(bytes, at: pos)
                    else { break batch }
                    pos = next
                default: break batch
                }
                guard let (keyLength, keyStart) = readVarint(bytes, at: pos),
                      keyStart + keyLength <= payload.upperBound
                else { break batch }
                let keyRange = keyStart..<(keyStart + keyLength)
                pos = keyStart + keyLength
                let keyString = String(bytes: bytes[keyRange], encoding: .utf8) ?? ""
                if tag == 4 || tag == 19 {
                    guard let (len2, start2) = readVarint(bytes, at: pos),
                          start2 + len2 <= payload.upperBound
                    else { break batch }
                    pos = start2 + len2
                    continue batch
                }
                guard hasValue else { continue batch }
                guard let (valueLength, valueStart) = readVarint(bytes, at: pos),
                      valueStart + valueLength <= payload.upperBound
                else { break batch }
                let valueRange = valueStart..<(valueStart + valueLength)
                pos = valueStart + valueLength
                guard keyString.contains("persistDataKey") else { continue batch }
                let slice = Data(Array(bytes[valueRange]))
                switch classifyStoredBlock(slice, requireGlass: false) {
                case .bplist(let census, let blockBytes, let range, let mismatch):
                    let walBlockRange = (valueRange.lowerBound + range.lowerBound)..<(valueRange.lowerBound + range.upperBound)
                    copies.append(DouyinRocksCopy(
                        fileRelative: fileRelative,
                        form: mismatch
                            ? .unwritable(reason: "bplist 普查与解档结果不一致")
                            : .rawWAL(
                                blockRange: walBlockRange,
                                payloadRange: payload,
                                crcOffset: record.crcOffset,
                                recordType: record.recordType),
                        census: census, blockSHA: shaPrefix(blockBytes),
                        keyAnchored: true))
                case .ttzip(let census):
                    copies.append(DouyinRocksCopy(
                        fileRelative: fileRelative,
                        form: .unwritable(
                            reason: "ttzip（zstd）压缩层暂不支持等长改写"),
                        census: census, blockSHA: shaPrefix(slice),
                        keyAnchored: true))
                case .other:
                    continue batch
                }
            }
        }
        return copies
    }

    /// Blob records: every record whose key names
    /// persistDataKey, plus any record whose value is a
    /// glass-bearing dictionary, wherever the forward walk
    /// reaches. Values may be raw blocks or one whole
    /// Snappy block.
    private static func blobAnchoredCopies(
        fileRelative: String, bytes: [UInt8]
    ) -> [DouyinRocksCopy] {
        var copies: [DouyinRocksCopy] = []
        for record in blobRecords(bytes) {
            let keyString = String(
                bytes: bytes[record.keyRange], encoding: .utf8) ?? ""
            let anchored = keyString.contains("persistDataKey")
            let value = Data(Array(bytes[record.valueRange]))
            if value.starts(with: Data("bplist00".utf8)) {
                guard case .bplist(let census, let blockBytes, let range, let mismatch)
                        = classifyStoredBlock(value, requireGlass: !anchored)
                else { continue }
                let blobBlockRange = (record.valueRange.lowerBound + range.lowerBound)..<(record.valueRange.lowerBound + range.upperBound)
                copies.append(DouyinRocksCopy(
                    fileRelative: fileRelative,
                    form: mismatch
                        ? .unwritable(reason: "bplist 普查与解档结果不一致")
                        : .rawBlob(
                            blockRange: blobBlockRange,
                            valueRange: record.valueRange,
                            keyRange: record.keyRange,
                            crcOffset: record.crcOffset),
                    census: census, blockSHA: shaPrefix(blockBytes),
                    keyAnchored: anchored))
            } else if let block = AppGlassSnappy.decompressBlock(
                [UInt8](value), start: 0, maxOutput: maxOutput),
                      block.consumed == value.count {
                for (mined, _) in mineRegion(block.output, requireGlass: !anchored) {
                    switch mined {
                    case .bplist(let census, let blockBytes, let range, let mismatch):
                        copies.append(DouyinRocksCopy(
                            fileRelative: fileRelative,
                            form: mismatch
                                ? .unwritable(reason: "bplist 普查与解档结果不一致")
                                : .snappyBlob(
                                    blockRange: record.valueRange,
                                    keyRange: record.keyRange,
                                    crcOffset: record.crcOffset,
                                    blockInOutput: range),
                            census: census, blockSHA: shaPrefix(blockBytes),
                            keyAnchored: anchored))
                    case .ttzip(let census):
                        copies.append(DouyinRocksCopy(
                            fileRelative: fileRelative,
                            form: .unwritable(
                                reason: "ttzip（zstd）压缩层暂不支持等长改写"),
                            census: census, blockSHA: shaPrefix(value),
                            keyAnchored: anchored))
                    case .other:
                        continue
                    }
                }
            } else if value.starts(with: Data("ttzip".utf8)) {
                guard case .ttzip(let census) = classifyStoredBlock(
                    value, requireGlass: !anchored) else { continue }
                copies.append(DouyinRocksCopy(
                    fileRelative: fileRelative,
                    form: .unwritable(
                        reason: "ttzip（zstd）压缩层暂不支持等长改写"),
                    census: census, blockSHA: shaPrefix(value),
                    keyAnchored: anchored))
            }
        }
        return copies
    }
}

// MARK: - Extract / rebuild / patch

extension DouyinRocksPatcher {

    /// The stored block bytes a copy refers to, read out of
    /// a (possibly already partially patched) file image.
    static func extractBlock(_ copy: DouyinRocksCopy, from bytes: [UInt8]) -> Data? {
        switch copy.form {
        case .rawWholeFile(let range), .rawWAL(let range, _, _, _),
             .rawBlob(let range, _, _, _), .rawFramed(let range, _, _):
            guard range.upperBound <= bytes.count else { return nil }
            return Data(Array(bytes[range]))
        case .snappyWholeFile(let range, let inner),
             .snappyFramed(let range, _, let inner),
             .snappySST(let range, let inner),
             .snappyBlob(let range, _, _, let inner):
            guard let block = AppGlassSnappy.decompressBlock(
                bytes, start: range.lowerBound, maxOutput: maxOutput),
                  block.consumed == range.count else { return nil }
            let output = [UInt8](block.output)
            guard inner.upperBound <= output.count else { return nil }
            return Data(Array(output[inner]))
        case .unwritable:
            return nil
        }
    }

    /// Flips every boolean glass key's marker byte in a
    /// stored block to the target state. Length never
    /// changes; offsets come from the copy's census and are
    /// only honoured when they point at a bool marker.
    static func flipBlock(_ block: Data, census: DouyinRocksCensus,
                          enabled: Bool) -> Data {
        var bytes = [UInt8](block)
        for (_, state) in census.states {
            if case .bool(let offset, _) = state,
               offset >= 0, offset < bytes.count,
               bytes[offset] == 0x08 || bytes[offset] == 0x09 {
                bytes[offset] = enabled ? 0x09 : 0x08
            }
        }
        return Data(bytes)
    }

    /// Substitutes a patched stored block into a file image,
    /// re-wrapping every layer and recomputing the one
    /// checksum that covers the changed range. Total length
    /// never changes; nil means the substitution cannot be
    /// made safely and the image must be left untouched.
    static func rebuild(_ copy: DouyinRocksCopy, in bytes: [UInt8],
                        newBlock: Data) -> [UInt8]? {
        let patched = [UInt8](newBlock)
        var out = bytes
        switch copy.form {
        case .rawWholeFile(let range):
            guard patched.count == range.count else { return nil }
            out.replaceSubrange(range, with: patched)
        case .rawWAL(let range, let payload, let crcOffset, let recordType):
            guard patched.count == range.count else { return nil }
            out.replaceSubrange(range, with: patched)
            var input: [UInt8] = [recordType]
            input.append(contentsOf: out[payload])
            writeLE32(&out, at: crcOffset,
                      value: AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input)))
        case .rawBlob(let range, let valueRange, let keyRange, let crcOffset):
            guard patched.count == range.count else { return nil }
            out.replaceSubrange(range, with: patched)
            var input = Array(out[keyRange])
            input.append(contentsOf: out[valueRange])
            writeLE32(&out, at: crcOffset,
                      value: AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input)))
        case .rawFramed(let range, let payload, let crcOffset):
            guard patched.count == range.count else { return nil }
            out.replaceSubrange(range, with: patched)
            writeLE32(&out, at: crcOffset,
                      value: AppGlassSnappy.maskCRC(
                          AppGlassSnappy.crc32c(Array(out[payload]))))
        case .snappyWholeFile(let range, let inner):
            return rebuildSnappy(copy, in: out, range: range, inner: inner,
                                 patched: patched, checksum: .none)
        case .snappyFramed(let range, let crcOffset, let inner):
            return rebuildSnappy(copy, in: out, range: range, inner: inner,
                                 patched: patched,
                                 checksum: .framedChunk(crcOffset: crcOffset))
        case .snappySST(let range, let inner):
            return rebuildSnappy(copy, in: out, range: range, inner: inner,
                                 patched: patched, checksum: .sstTrailer)
        case .snappyBlob(let range, let keyRange, let crcOffset, let inner):
            return rebuildSnappy(copy, in: out, range: range, inner: inner,
                                 patched: patched,
                                 checksum: .blobRecord(
                                     keyRange: keyRange, crcOffset: crcOffset))
        case .unwritable:
            return nil
        }
        return out
    }

    private enum SnappyChecksum {
        case none
        case framedChunk(crcOffset: Int)
        case sstTrailer
        case blobRecord(keyRange: Range<Int>, crcOffset: Int)
    }

    private static func rebuildSnappy(
        _ copy: DouyinRocksCopy, in bytes: [UInt8],
        range: Range<Int>, inner: Range<Int>,
        patched: [UInt8], checksum: SnappyChecksum
    ) -> [UInt8]? {
        guard let old = AppGlassSnappy.decompressBlock(
            bytes, start: range.lowerBound, maxOutput: maxOutput),
              old.consumed == range.count else { return nil }
        var output = [UInt8](old.output)
        guard patched.count == inner.count,
              inner.upperBound <= output.count else { return nil }
        output.replaceSubrange(inner, with: patched)
        guard let recompressed = AppGlassSnappy.compressBlockEqualLength(
            Data(output), targetLength: range.count) else { return nil }
        var out = bytes
        out.replaceSubrange(range, with: recompressed)
        switch checksum {
        case .none:
            break
        case .framedChunk(let crcOffset):
            writeLE32(&out, at: crcOffset,
                      value: AppGlassSnappy.maskCRC(
                          AppGlassSnappy.crc32c(output)))
        case .sstTrailer:
            guard range.upperBound < out.count, out[range.upperBound] == 0x01
            else { return nil }
            var input = [UInt8](recompressed)
            input.append(0x01)
            writeLE32(&out, at: range.upperBound + 1,
                      value: AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input)))
        case .blobRecord(let keyRange, let crcOffset):
            var input = Array(out[keyRange])
            input.append(contentsOf: recompressed)
            writeLE32(&out, at: crcOffset,
                      value: AppGlassSnappy.maskCRC(AppGlassSnappy.crc32c(input)))
        }
        return out
    }

    /// Applies every copy of one file to its image. All
    /// rewraps are equal-length, so ranges stay valid across
    /// copies; each copy's block is fingerprint-checked
    /// against its census before it is touched.
    static func patchFile(
        bytes data: Data, copies: [DouyinRocksCopy], enabled: Bool
    ) -> Result<Data, DouyinPatchFailure> {
        var working = [UInt8](data)
        for copy in copies {
            guard let block = extractBlock(copy, from: working) else {
                return .failure(.extractFailed(copy.fileRelative))
            }
            guard shaPrefix(block) == copy.blockSHA else {
                return .failure(.fingerprintMismatch(copy.fileRelative))
            }
            let flipped = flipBlock(block, census: copy.census, enabled: enabled)
            guard let next = rebuild(copy, in: working, newBlock: flipped) else {
                return .failure(.rebuildFailed(copy.fileRelative))
            }
            working = next
        }
        return .success(Data(working))
    }

    /// The switch state the status page may claim from a set
    /// of rocksdb copies, using the SAME predicate the apply
    /// path verifies against after a write (60000026 honesty
    /// pass): enabled only when every copy is complete and
    /// all-true, disabled only when every copy reads
    /// all-present-false. Anything else — a copy short of the
    /// full key set, copies disagreeing, the master key absent
    /// or non-boolean — is nil (unknown), never "off": the
    /// previous status code read only the flat master key and
    /// reported a mixed or unreadable store as disabled.
    static func aggregatedState(_ copies: [DouyinRocksCopy]) -> Bool? {
        guard !copies.isEmpty else { return nil }
        if copies.allSatisfy({ $0.census.complete && $0.census.allTrue }) {
            return true
        }
        if copies.allSatisfy({ $0.census.allPresentFalse }) {
            return false
        }
        return nil
    }

    /// The all-or-nothing gate, evaluated before any backup
    /// or write: an unwritable form, a non-boolean glass
    /// value, or — for enabling — any copy short of the full
    /// 30 boolean keys refuses the whole order.
    static func gate(_ copies: [DouyinRocksCopy], enabled: Bool) -> DouyinRocksGate {
        for copy in copies {
            if let reason = copy.form.unwritableReason {
                return .refused("\(copy.fileRelative)：\(reason)")
            }
        }
        for copy in copies {
            if let first = copy.census.nonBoolPresent.first {
                return .refused(
                    "\(copy.fileRelative)：玻璃键 \(first.key) 不是开关值"
                    + "（\(first.kind)），暂不能写")
            }
        }
        if enabled,
           copies.contains(where: {
               $0.census.presentCount < AppGlassStore.douyinGlassKeys.count
           }) {
            let worst = copies.map { $0.census.presentCount }.min() ?? 0
            return .incomplete(
                missing: AppGlassStore.douyinGlassKeys.count - worst)
        }
        return .ok
    }
}

// MARK: - Store flow (backup → patch → write → verify)

extension AppGlassStore {

    private static func douyinRocksDBDirectory(_ container: String) -> String {
        container + "/Library/AWEStorage/rocksdb"
    }

    /// File-only relative paths under the rocksdb
    /// directory (directories detected the same way the
    /// probe's listing detects them).
    private static func douyinRocksDBFiles(dir: String) -> [String] {
        var out: [String] = []
        func walk(_ relative: String, _ depth: Int) {
            guard depth <= 3, out.count < 500 else { return }
            let path = relative.isEmpty ? dir : dir + "/" + relative
            for name in Hotd0g.listDirectory(path) {
                let child = relative.isEmpty ? name : relative + "/" + name
                if !Hotd0g.listDirectory(dir + "/" + child).isEmpty {
                    walk(child, depth + 1)
                } else {
                    out.append(child)
                }
            }
        }
        walk("", 0)
        return out
    }

    private static func douyinReadFile(_ path: String) -> Data? {
        (try? Hotd0g.readOptional(path)) ?? nil
    }

    /// Lenient copy scan for status / verification: files
    /// that cannot be read are skipped here (the apply path
    /// does its own strict reads and refuses on any gap).
    static func douyinRocksDBCopies(container: String) -> [DouyinRocksCopy] {
        douyinRocksDBScan(container: container).copies
    }

    /// Copy scan that also reports which files could not be
    /// read (60000026): the status path must not silently fall
    /// back to the legacy sqlite state when the rocksdb census
    /// is incomplete — a store whose files are unreadable is
    /// "unknown", not "the other store governs".
    static func douyinRocksDBScan(
        container: String
    ) -> (copies: [DouyinRocksCopy], unreadable: [String]) {
        let dir = douyinRocksDBDirectory(container)
        var inputs: [(relative: String, bytes: Data)] = []
        var unreadable: [String] = []
        for relative in douyinRocksDBFiles(dir: dir) {
            if let data = douyinReadFile(dir + "/" + relative),
               data.count <= 64 * 1024 * 1024 {
                inputs.append((relative, data))
            } else {
                unreadable.append(relative)
            }
        }
        return (DouyinRocksPatcher.locateAll(files: inputs), unreadable)
    }

    /// Backup directory name for a run: the timestamp, or
    /// the timestamp with the first free numeric suffix —
    /// an existing backup is never overwritten.
    static func douyinRocksDBBackupStamp(existing: Set<String>, stamp: String) -> String {
        if !existing.contains(stamp) { return stamp }
        var n = 2
        while existing.contains("\(stamp)-\(n)") { n += 1 }
        return "\(stamp)-\(n)"
    }

    /// Snapshots every file the patch will touch into this
    /// app's Documents under a fresh timestamped directory,
    /// with a manifest. Any failure throws before a single
    /// byte of the container is written.
    private static func douyinRocksDBBackup(
        container: String, files: [(relative: String, bytes: Data)]
    ) throws -> URL {
        let base = backupDirectory(
            appID: "douyin-rocksdb", tag: tag(for: container))
        do {
            try FileManager.default.createDirectory(
                at: base, withIntermediateDirectories: true)
            let existing = Set(
                (try? FileManager.default.contentsOfDirectory(atPath: base.path))
                    ?? [])
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let name = douyinRocksDBBackupStamp(
                existing: existing, stamp: formatter.string(from: Date()))
            let dir = base.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            let manifest = try JSONSerialization.data(
                withJSONObject: ["files": files.map { $0.relative }],
                options: [.sortedKeys])
            try manifest.write(
                to: dir.appendingPathComponent("manifest.json"), options: .atomic)
            for file in files {
                let target = dir.appendingPathComponent(
                    file.relative.replacingOccurrences(of: "/", with: "__"))
                try file.bytes.write(to: target, options: .atomic)
                let attrs = try FileManager.default.attributesOfItem(
                    atPath: target.path)
                guard (attrs[.size] as? NSNumber)?.intValue == file.bytes.count
                else {
                    throw AppGlassError.backupFailed(
                        app: L("Douyin"),
                        detail: "backup size mismatch for \(file.relative)")
                }
            }
            return dir
        } catch let error as AppGlassError {
            throw error
        } catch {
            throw AppGlassError.backupFailed(
                app: L("Douyin"), detail: error.localizedDescription)
        }
    }

    /// Puts one backup set's bytes back over the live
    /// rocksdb files. Returns how many files were restored
    /// out of how many the manifest lists, so a partial
    /// restore is never mistaken for a complete one
    /// (60000026: the old code counted any restored > 0 as
    /// "restored" and consumed the backup).
    private static func douyinRocksDBRestore(
        container: String, backupDir: URL
    ) -> (restored: Int, expected: Int) {
        guard let manifestData = try? Data(
                contentsOf: backupDir.appendingPathComponent("manifest.json")),
              let manifest = (try? JSONSerialization.jsonObject(
                  with: manifestData)) as? [String: Any],
              let relatives = manifest["files"] as? [String]
        else { return (0, 0) }
        let dir = douyinRocksDBDirectory(container)
        var restored = 0
        for relative in relatives {
            let source = backupDir.appendingPathComponent(
                relative.replacingOccurrences(of: "/", with: "__"))
            guard let data = try? Data(contentsOf: source) else { continue }
            do {
                try Hotd0g.writeCreating(dir + "/" + relative, data)
                // Counted only when the bytes read back equal
                // the backup bytes; a write call that returned
                // is not proof the file holds them.
                if (try? Hotd0g.readOptional(dir + "/" + relative)) == data {
                    restored += 1
                }
            } catch {
                continue
            }
        }
        return (restored, relatives.count)
    }

    /// Restores the newest rocksdb backup set, if any. The
    /// backup set is consumed (removed) only when every file
    /// in it was restored; a partial restore keeps the set so
    /// the user can retry, and reports both counts.
    static func douyinRocksDBRestoreLatest(
        container: String
    ) -> (restored: Int, expected: Int) {
        let base = backupDirectory(
            appID: "douyin-rocksdb", tag: tag(for: container))
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: base, includingPropertiesForKeys: nil) else { return (0, 0) }
        for dir in entries.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            let result = douyinRocksDBRestore(container: container, backupDir: dir)
            if result.expected > 0 {
                if result.restored == result.expected {
                    try? FileManager.default.removeItem(at: dir)
                }
                return result
            }
        }
        return (0, 0)
    }

    static func douyinRocksDBHasBackup(container: String) -> Bool {
        let base = backupDirectory(
            appID: "douyin-rocksdb", tag: tag(for: container))
        return ((try? FileManager.default.contentsOfDirectory(atPath: base.path))
            ?? []).isEmpty == false
    }

    /// The rocksdb route of Douyin enable/disable. Returns
    /// true when rocksdb copies governed the outcome —
    /// patched and verified, or an honest refusal was
    /// thrown before anything was written. Returns false
    /// when no copy of the experiment dictionary exists in
    /// rocksdb at all, leaving the legacy sqlite writer as
    /// the fallback for older / transitional installs.
    static func douyinRocksDBApply(
        container: String, enabled: Bool
    ) throws -> Bool {
        let dir = douyinRocksDBDirectory(container)
        let relatives = douyinRocksDBFiles(dir: dir)
        if relatives.isEmpty { return false }
        try Hotd0g.grant(dir)
        var fileBytes: [String: Data] = [:]
        for relative in relatives {
            guard let data = douyinReadFile(dir + "/" + relative) else {
                throw AppGlassError.writeStageFailed(
                    app: L("Douyin"), stage: "rocksdb read",
                    detail: "\(relative) unreadable; refusing to write "
                        + "without a complete copy census")
            }
            guard data.count <= 64 * 1024 * 1024 else {
                throw AppGlassError.writeStageFailed(
                    app: L("Douyin"), stage: "rocksdb read",
                    detail: "\(relative) is \(data.count) bytes, over the "
                        + "auditable cap; refusing to write")
            }
            fileBytes[relative] = data
        }
        let copies = DouyinRocksPatcher.locateAll(
            files: relatives.map { ($0, fileBytes[$0]!) })
        if copies.isEmpty { return false }

        switch DouyinRocksPatcher.gate(copies, enabled: enabled) {
        case .ok:
            break
        case .incomplete(let missing):
            throw AppGlassError.douyinRocksDBIncomplete(missing: missing)
        case .refused(let detail):
            throw AppGlassError.writeStageFailed(
                app: L("Douyin"), stage: "rocksdb", detail: detail)
        }

        // Pristine backups of every touched file before the
        // first write; a backup failure stops here with
        // zero writes made.
        let touched = Array(Set(copies.map { $0.fileRelative })).sorted()
        let backupDir = try douyinRocksDBBackup(
            container: container,
            files: touched.map { ($0, fileBytes[$0]!) })

        do {
            for relative in touched {
                let fileCopies = copies.filter { $0.fileRelative == relative }
                switch DouyinRocksPatcher.patchFile(
                    bytes: fileBytes[relative]!, copies: fileCopies,
                    enabled: enabled) {
                case .success(let newData):
                    if newData != fileBytes[relative]! {
                        try Hotd0g.grant(dir + "/" + relative)
                        try Hotd0g.write(dir + "/" + relative, newData)
                    }
                case .failure(let failure):
                    throw AppGlassError.writeStageFailed(
                        app: L("Douyin"), stage: "rocksdb patch",
                        detail: failure.detail)
                }
            }
        } catch {
            let rollback = douyinRocksDBRestore(container: container, backupDir: backupDir)
            if rollback.expected > 0, rollback.restored < rollback.expected {
                throw AppGlassError.underlying(
                    error.localizedDescription + "\n" + LilaCopy.localized(
                        "回滚未完全成功：\(rollback.restored)/\(rollback.expected) 个文件已恢复，备份 \(backupDir.lastPathComponent) 已保留，可在本页再次执行恢复。",
                        "The rollback was partial: \(rollback.restored) of \(rollback.expected) files were restored. Backup \(backupDir.lastPathComponent) was kept; run Restore on this page to retry."))
            }
            throw error
        }

        // Read back through fresh reads and the same
        // locator: the copy count must be unchanged and
        // every copy must now read as the target state.
        let fresh = douyinRocksDBCopies(container: container)
        let verified = fresh.count == copies.count && fresh.allSatisfy { copy in
            enabled ? copy.census.allTrue : copy.census.allPresentFalse
        }
        guard verified else {
            let rollback = douyinRocksDBRestore(container: container, backupDir: backupDir)
            let rollbackNote = rollback.expected > 0 && rollback.restored == rollback.expected
                ? "the original files were restored from backup " + backupDir.lastPathComponent
                : "rollback restored only \(rollback.restored) of \(rollback.expected) files; backup "
                    + backupDir.lastPathComponent + " was kept for a manual restore"
            throw AppGlassError.verificationFailed(
                "rocksdb read-back mismatch after patching; " + rollbackNote)
        }
        FacetLog.shared.append(
            "[douyin-rocksdb] patched \(copies.count) copy(ies) across "
            + "\(touched.count) file(s), enabled=\(enabled), "
            + "backup \(backupDir.lastPathComponent)")
        return true
    }
}
