// SPDX-License-Identifier: GPL-3.0-only
//
//  WeChatExptEngine.swift
//  Original Swift implementation of WeChat's local mmexpt experiment
//  cache format, for the WeChat Liquid Glass switch.
//
//  Format facts (key name, file names, container layout) were
//  cross-checked 2026-12-19 against three GPL-3.0 projects:
//    - WCLab by huami1314 (huamidev), GPL-3.0-only
//      https://github.com/huami1314/WCLab
//    - LiquidGlassHelper by zhosix, GPL-3.0
//      https://github.com/zhosix/LiquidGlassHelper
//    - GlassForSlabs by VincentGan260, GPL-3.0
//      https://github.com/VincentGan260/GlassForSlabs
//  No code was copied from them; this file reimplements the format
//  (bare length-prefixed key/value pairs, MMExptItem protobuf field
//  6 = exptArgs) in Swift. See THIRD_PARTY_NOTICES.md.
//
//  The cache lives in WeChat's data container:
//    Library/WechatPrivate/<account-hash>/mmexpt/
//      exptappkey.cache   key -> exptId (string)
//      exptappitem.cache  exptId (string) -> MMExptItem bytes
//  (older builds: Library/Caches/<account-hash>/mmexpt/, and the
//  exptkey.cache / exptitem.cache pair). The Liquid Glass switch is
//  the experiment key `clicfg_ios26_redesign_enabled`, read by
//  WeChat as a string ("1" on, "0"/absent off). Writing it changes
//  only WeChat's local experiment cache: no injection, no
//  re-signing of WeChat, no network traffic.
//

import Foundation

enum WeChatExptError: Error, Equatable {
    case malformedContainer(String)
    case malformedItem(String)
    case tooLarge
}

struct WeChatExptState: Equatable {
    var exists: Bool
    var exptId: String?
    var value: String?
    /// Original MMExptItem bytes, kept so restore can put the exact
    /// pre-edit item back (including sibling keys in the same item).
    var itemBytes: Data?

    var isOn: Bool {
        guard exists, let value, !value.isEmpty else { return false }
        return value != "0" && value.lowercased() != "false"
    }
}

struct WeChatExptWriteOutcome: Equatable {
    var keyData: Data
    var itemData: Data
    /// How the key was written, for the user-facing log.
    var strategy: String
}

/// Pure in-memory mmexpt transforms. All file I/O, backup and
/// locking lives in AppGlassStore; everything here is testable
/// without a device.
enum WeChatExptEngine {
    static let liquidGlassKey = "clicfg_ios26_redesign_enabled"
    static let keyCacheName = "exptappkey.cache"
    static let itemCacheName = "exptappitem.cache"
    static let fallbackKeyCacheName = "exptkey.cache"
    static let fallbackItemCacheName = "exptitem.cache"
    /// Synthetic exptIds start here, far from server-issued IDs.
    static let syntheticExptIdBase: UInt32 = 0x7F00_0001
    static let maxContainerBytes = 64 * 1024 * 1024

    // MARK: - Varint / bare-pair container codec

    private static func appendVarint(_ value: UInt64, to out: inout Data) {
        var v = value
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
    }

    private static func readVarint(_ bytes: [UInt8], offset: inout Int) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let byte = bytes[offset]
            offset += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
            if shift > 63 { return nil }
        }
        return nil
    }

    private static func readBareElement(_ bytes: [UInt8], offset: inout Int) -> Data? {
        guard let size = readVarint(bytes, offset: &offset),
              size <= UInt64(bytes.count - offset) else { return nil }
        let start = offset
        offset += Int(size)
        return Data(bytes[start..<offset])
    }

    private static func parsePairs(_ bytes: [UInt8], from start: Int) -> [(Data, Data)]? {
        var offset = start
        var pairs: [(Data, Data)] = []
        while offset < bytes.count {
            guard let key = readBareElement(bytes, offset: &offset),
                  let value = readBareElement(bytes, offset: &offset) else { return nil }
            pairs.append((key, value))
            if pairs.count > 500_000 { return nil }
        }
        return offset == bytes.count ? pairs : nil
    }

    struct Container {
        var pairs: [(Data, Data)]
        var hasHeader: Bool
    }

    /// WeChat writes a leading varint body-length header; a bare
    /// pair sequence without it is also accepted (and preserved).
    static func parseContainer(_ data: Data) throws -> Container {
        guard data.count <= maxContainerBytes else { throw WeChatExptError.tooLarge }
        if data.isEmpty { return Container(pairs: [], hasHeader: true) }
        let bytes = [UInt8](data)
        var offset = 0
        if readVarint(bytes, offset: &offset) != nil,
           let pairs = parsePairs(bytes, from: offset) {
            return Container(pairs: pairs, hasHeader: true)
        }
        if let pairs = parsePairs(bytes, from: 0) {
            return Container(pairs: pairs, hasHeader: false)
        }
        throw WeChatExptError.malformedContainer("unparseable mmexpt container (\(data.count) bytes)")
    }

    static func encodeContainer(_ container: Container) -> Data {
        var body = Data()
        for (key, value) in container.pairs {
            appendVarint(UInt64(key.count), to: &body)
            body.append(key)
            appendVarint(UInt64(value.count), to: &body)
            body.append(value)
        }
        guard container.hasHeader else { return body }
        var out = Data()
        appendVarint(UInt64(body.count), to: &out)
        out.append(body)
        return out
    }

    // MARK: - MMExptItem (protobuf) helpers

    private struct ItemField {
        var number: UInt32
        var wire: UInt32
        var varintValue: UInt64?
        var payload: Data?
        var raw: Data
    }

    private static func parseItemFields(_ item: Data) -> [ItemField]? {
        let bytes = [UInt8](item)
        var offset = 0
        var fields: [ItemField] = []
        while offset < bytes.count {
            let start = offset
            guard let tag = readVarint(bytes, offset: &offset) else { return nil }
            let number = UInt32(tag >> 3)
            let wire = UInt32(tag & 7)
            var field = ItemField(number: number, wire: wire, varintValue: nil,
                                  payload: nil, raw: Data())
            switch wire {
            case 0:
                guard let v = readVarint(bytes, offset: &offset) else { return nil }
                field.varintValue = v
            case 2:
                guard let size = readVarint(bytes, offset: &offset),
                      size <= UInt64(bytes.count - offset) else { return nil }
                field.payload = Data(bytes[offset..<(offset + Int(size))])
                offset += Int(size)
            case 5:
                guard offset + 4 <= bytes.count else { return nil }
                offset += 4
            case 1:
                guard offset + 8 <= bytes.count else { return nil }
                offset += 8
            default:
                return nil
            }
            field.raw = Data(bytes[start..<offset])
            fields.append(field)
        }
        return fields
    }

    private static func appendVarintField(_ number: UInt32, _ value: UInt64, to out: inout Data) {
        appendVarint((UInt64(number) << 3) | 0, to: &out)
        appendVarint(value, to: &out)
    }

    private static func appendBytesField(_ number: UInt32, _ payload: Data, to out: inout Data) {
        appendVarint((UInt64(number) << 3) | 2, to: &out)
        appendVarint(UInt64(payload.count), to: &out)
        out.append(payload)
    }

    /// exptArgs (field 6) as an ordered pair list. The payload is a
    /// bare pair sequence, optionally with the container header.
    private static func parseArgs(_ payload: Data) -> (pairs: [(Data, Data)], hasHeader: Bool)? {
        if payload.isEmpty { return ([], false) }
        let bytes = [UInt8](payload)
        if let pairs = parsePairs(bytes, from: 0) { return (pairs, false) }
        var offset = 0
        if readVarint(bytes, offset: &offset) != nil,
           let pairs = parsePairs(bytes, from: offset) {
            return (pairs, true)
        }
        return nil
    }

    static func argsDictionary(ofItem item: Data) -> [String: String] {
        guard let fields = parseItemFields(item),
              let payload = fields.first(where: { $0.number == 6 })?.payload,
              let parsed = parseArgs(payload) else { return [:] }
        var dict: [String: String] = [:]
        for (k, v) in parsed.pairs {
            if let key = String(data: k, encoding: .utf8) {
                dict[key] = String(data: v, encoding: .utf8) ?? ""
            }
        }
        return dict
    }

    /// Patch one key inside an item's exptArgs, preserving sibling
    /// keys and every other protobuf field byte-for-byte.
    /// `value == nil` removes the key. When `resetTimes` is set the
    /// start/end validity fields (4/5) are zeroed so an expired
    /// experiment becomes usable again; never do that to a borrowed
    /// donor item. Returns nil when the item cannot be parsed —
    /// callers must refuse the write rather than rebuild the item
    /// and silently drop sibling experiment parameters.
    static func patchItem(_ item: Data, key: String, value: String?,
                          resetTimes: Bool) -> (item: Data, argsEmpty: Bool)? {
        guard let fields = parseItemFields(item) else { return nil }
        let keyBytes = Data(key.utf8)
        var out = Data()
        var sawArgs = false
        var argsEmpty = false
        for field in fields {
            if field.wire == 0, value != nil, resetTimes,
               field.number == 4 || field.number == 5 {
                appendVarintField(field.number, 0, to: &out)
            } else if field.number == 6, field.wire == 2, let payload = field.payload {
                sawArgs = true
                guard let parsed = parseArgs(payload) else { return nil }
                var pairs = parsed.pairs
                var found = false
                pairs = pairs.compactMap { pair -> (Data, Data)? in
                    guard pair.0 == keyBytes else { return pair }
                    guard let value else { return nil }
                    found = true
                    return (pair.0, Data(value.utf8))
                }
                if let value, !found {
                    pairs.append((keyBytes, Data(value.utf8)))
                }
                argsEmpty = pairs.isEmpty
                appendBytesField(6, encodeContainer(
                    Container(pairs: pairs, hasHeader: parsed.hasHeader)), to: &out)
            } else {
                out.append(field.raw)
            }
        }
        if !sawArgs {
            guard let value else { return (out, true) }
            let args = encodeContainer(Container(
                pairs: [(keyBytes, Data(value.utf8))], hasHeader: false))
            appendBytesField(6, args, to: &out)
            argsEmpty = false
        }
        return (out, argsEmpty)
    }

    private static func itemInfo(_ item: Data) -> (exptId: UInt32, endTime: UInt64)? {
        guard let fields = parseItemFields(item) else { return nil }
        var exptId: UInt32 = 0
        var endTime: UInt64 = 0
        var sawId = false
        for field in fields where field.wire == 0 {
            if field.number == 1, let v = field.varintValue {
                exptId = UInt32(truncatingIfNeeded: v)
                sawId = true
            } else if field.number == 5, let v = field.varintValue {
                endTime = v
            }
        }
        return sawId ? (exptId, endTime) : nil
    }

    /// A fresh MMExptItem carrying only `key=value`, with zeroed
    /// validity fields. Field set mirrors what WeChat itself writes
    /// for a minimal experiment entry.
    static func encodeItem(exptId: UInt32, key: String, value: String) -> Data {
        var args = Data()
        appendVarint(UInt64(key.utf8.count), to: &args)
        args.append(Data(key.utf8))
        appendVarint(UInt64(value.utf8.count), to: &args)
        args.append(Data(value.utf8))
        var item = Data()
        appendVarintField(1, UInt64(exptId), to: &item)  // exptId
        appendVarintField(2, 0, to: &item)               // groupId
        appendVarintField(3, 0, to: &item)               // exptSeq
        appendVarintField(4, 0, to: &item)               // startTimeSec
        appendVarintField(5, 0, to: &item)               // endTimeSec
        appendBytesField(6, args, to: &item)             // exptArgs
        appendVarintField(7, 0, to: &item)               // exptType
        appendVarintField(8, 0, to: &item)               // subType
        appendVarintField(10, 0, to: &item)              // fromSystem
        appendVarintField(11, 0, to: &item)              // bucketSrc
        appendVarintField(13, 0, to: &item)              // useFlag
        return item
    }

    // MARK: - State / write / restore over the two cache files

    static func state(key: String, keyData: Data, itemData: Data) throws -> WeChatExptState {
        let keys = try parseContainer(keyData)
        let items = try parseContainer(itemData)
        let keyBytes = Data(key.utf8)
        // PBCoder appends pairs and WeChat decodes into a dictionary,
        // so the LAST mapping/item wins. Reading the first one can
        // report "on" while WeChat sees a later appended "off".
        guard let mapping = keys.pairs.last(where: { $0.0 == keyBytes }) else {
            return WeChatExptState(exists: false, exptId: nil, value: nil, itemBytes: nil)
        }
        let exptId = String(data: mapping.1, encoding: .utf8)
        let item = items.pairs.last(where: { $0.0 == mapping.1 })?.1
        let value = item.flatMap { argsDictionary(ofItem: $0)[key] }
        return WeChatExptState(exists: true, exptId: exptId, value: value, itemBytes: item)
    }

    /// Idempotent write of `key=value` into a DEDICATED synthetic
    /// item (the WCDuoGlass approach), never borrowed onto a
    /// server/donor item:
    /// - a donor item carries its own start/end validity, useFlag
    ///   and exptCheckSum/paramHashVal over its original args;
    ///   patching our key into it can make WeChat treat the whole
    ///   item as not-ready or invalid, so the switch reads back
    ///   "on" here but never takes effect in WeChat;
    /// - PBCoder appends pairs and WeChat decodes last-wins, so
    ///   every earlier mapping for `key` is dropped and the single
    ///   surviving mapping is appended last; earlier duplicate
    ///   items for the dedicated exptId are dropped the same way;
    /// - a previous build may have polluted a donor item with our
    ///   key: that copy is removed (siblings preserved) so only
    ///   the dedicated item carries the switch.
    static func write(key: String, value: String,
                      keyData: Data, itemData: Data,
                      now: Date = Date()) throws -> WeChatExptWriteOutcome {
        var keys = try parseContainer(keyData)
        var items = try parseContainer(itemData)
        let keyBytes = Data(key.utf8)

        // Reuse the dedicated exptId when the current (last)
        // mapping already points at a synthetic-range item.
        var dedicatedId: UInt32?
        if let mapping = keys.pairs.last(where: { $0.0 == keyBytes }),
           let numeric = UInt32(String(data: mapping.1, encoding: .utf8) ?? ""),
           numeric >= syntheticExptIdBase {
            dedicatedId = numeric
        }
        let exptId = dedicatedId ?? nextSyntheticId(items: items)
        let exptIdBytes = Data(String(exptId).utf8)

        // Clean our key out of every non-dedicated item a previous
        // donor-borrowing write may have polluted.
        for index in items.pairs.indices where items.pairs[index].0 != exptIdBytes {
            guard argsDictionary(ofItem: items.pairs[index].1)[key] != nil,
                  let patched = patchItem(items.pairs[index].1, key: key,
                                          value: nil, resetTimes: false),
                  !patched.argsEmpty else { continue }
            items.pairs[index].1 = patched.item
        }

        // Single dedicated item, appended last (last-wins decode).
        items.pairs.removeAll { $0.0 == exptIdBytes }
        items.pairs.append((exptIdBytes,
                            encodeItem(exptId: exptId, key: key, value: value)))

        // Single mapping for the key, appended last.
        keys.pairs.removeAll { $0.0 == keyBytes }
        keys.pairs.append((keyBytes, exptIdBytes))

        return WeChatExptWriteOutcome(
            keyData: encodeContainer(keys), itemData: encodeContainer(items),
            strategy: dedicatedId == nil
                ? "created dedicated item (exptId=\(exptId))"
                : "rewrote dedicated item (exptId=\(exptId))")
    }

    private static func nextSyntheticId(items: Container) -> UInt32 {
        var next = syntheticExptIdBase
        let used = Set(items.pairs.compactMap {
            UInt32(String(data: $0.0, encoding: .utf8) ?? "")
        })
        for id in used where id >= next && id < 0x7FFF_FFFE {
            next = id + 1
        }
        while used.contains(next) { next += 1 }
        return next
    }

    /// Restore one key to its snapshot state:
    /// - `itemBytes == nil`: the key did not exist before; remove its
    ///   mapping, and remove/patch the item depending on whether
    ///   other keys still reference it;
    /// - otherwise: put the exact original item bytes back and make
    ///   sure the mapping points at them.
    static func restore(key: String, exptId: String?, itemBytes: Data?,
                        keyData: Data, itemData: Data) throws -> WeChatExptWriteOutcome {
        var keys = try parseContainer(keyData)
        var items = try parseContainer(itemData)
        let keyBytes = Data(key.utf8)
        let resolvedIdBytes = exptId.map { Data($0.utf8) }
            ?? keys.pairs.last(where: { $0.0 == keyBytes })?.1

        if let itemBytes {
            guard let resolvedIdBytes, !resolvedIdBytes.isEmpty else {
                throw WeChatExptError.malformedItem("original exptId missing; nothing written")
            }
            items.pairs.removeAll { $0.0 == resolvedIdBytes }
            items.pairs.append((resolvedIdBytes, itemBytes))
            keys.pairs.removeAll { $0.0 == keyBytes }
            keys.pairs.append((keyBytes, resolvedIdBytes))
            return WeChatExptWriteOutcome(
                keyData: encodeContainer(keys), itemData: encodeContainer(items),
                strategy: "restored original item")
        }

        keys.pairs.removeAll { $0.0 == keyBytes }
        // Remove the dedicated item outright and scrub our key
        // from any donor item a previous build polluted, so no
        // shadow copy survives under last-wins decoding.
        if let resolvedIdBytes,
           !keys.pairs.contains(where: { $0.1 == resolvedIdBytes }) {
            items.pairs.removeAll { $0.0 == resolvedIdBytes }
        }
        for index in items.pairs.indices {
            guard argsDictionary(ofItem: items.pairs[index].1)[key] != nil,
                  let patched = patchItem(items.pairs[index].1, key: key,
                                          value: nil, resetTimes: false),
                  !patched.argsEmpty else { continue }
            items.pairs[index].1 = patched.item
        }
        return WeChatExptWriteOutcome(
            keyData: encodeContainer(keys), itemData: encodeContainer(items),
            strategy: "removed key")
    }
}
