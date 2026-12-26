// SPDX-License-Identifier: GPL-3.0-only
//
//  WatchCacheDataPatch.swift
//  Checklist 258: the watch face CacheData patch (Hermès /
//  Ultra write route) — guards and write framework.
//
//  STRUCTURAL GAP, stated plainly: the per-build offset table
//  (the source plist's contents) is NOT transcribed into this
//  repository — the checklist requires referencing the source
//  table rather than copying values by hand, and the table is
//  large. `layouts` therefore ships EMPTY, every guard below
//  fails closed with .offsetsNotLoaded, and the page displays
//  "offset table not loaded". Nothing in this file can write
//  until a verified table is loaded.

import Foundation

struct WatchMGLayout: Equatable, Sendable {
    let build: String
    let cacheDataLength: Int
    let cacheUUID: String
    let deviceBrandOffset: Int
    let screenClassOffset: Int
    let deviceBrandPresentOffset: Int
    let screenClassPresentOffset: Int
}

enum WatchFacePatchError: LocalizedError {
    case offsetsNotLoaded
    case buildNotInTable(String)
    case cacheUUIDMismatch
    case cacheDataLengthMismatch
    case offsetOutOfRange
    case presentByteMissing
    case ultraClassRejected(String)

    var errorDescription: String? {
        switch self {
        case .offsetsNotLoaded:
            return LilaCopy.localized(
                "偏移表未装载：本机型布局数据尚未引入，此功能不可用。",
                "Offset table not loaded: layout data for this model has not been imported, so this feature is unavailable.")
        case .buildNotInTable(let build):
            return LilaCopy.localized(
                "当前系统版本（\(build)）不在偏移表内，已拒绝写入。",
                "The current system build (\(build)) is not in the offset table; write refused.")
        case .cacheUUIDMismatch:
            return LilaCopy.localized("缓存标识与偏移表不一致，已拒绝写入。", "The cache identifier does not match the offset table; write refused.")
        case .cacheDataLengthMismatch:
            return LilaCopy.localized("缓存长度与偏移表不一致，已拒绝写入。", "The cache length does not match the offset table; write refused.")
        case .offsetOutOfRange:
            return LilaCopy.localized("偏移超出缓存范围，已拒绝写入。", "An offset is outside the cache; write refused.")
        case .presentByteMissing:
            return LilaCopy.localized("目标位置的存在标记缺失，已拒绝写入。", "A presence marker is missing at a target offset; write refused.")
        case .ultraClassRejected(let reason):
            return reason
        }
    }
}

enum WatchCacheDataPatch {
    /// The offset table. EMPTY in this build — see the file
    /// header. Populating it requires the verified source table,
    /// not hand-copied values.
    static let layouts: [WatchMGLayout] = []

    static var tableLoaded: Bool { !layouts.isEmpty }

    static let hermesDeleteKey = "fuKL2rMywRgQF1wowOA/cg"
    static let ultraDeleteKey = "fdh+s6j3VijuyrK7xLjd7g"
    static let defaultUltraScreenClass: UInt32 = 29

    /// All five layout guards, in order. Returns the layout to
    /// use, or throws the first failed guard.
    static func validatedLayout(build: String, cacheUUID: String?, cacheData: Data) throws -> WatchMGLayout {
        guard tableLoaded else { throw WatchFacePatchError.offsetsNotLoaded }
        guard let layout = layouts.first(where: { $0.build == build }) else {
            throw WatchFacePatchError.buildNotInTable(build)
        }
        guard let cacheUUID, cacheUUID.caseInsensitiveCompare(layout.cacheUUID) == .orderedSame else {
            throw WatchFacePatchError.cacheUUIDMismatch
        }
        guard cacheData.count == layout.cacheDataLength else {
            throw WatchFacePatchError.cacheDataLengthMismatch
        }
        for offset in [layout.deviceBrandOffset, layout.screenClassOffset,
                       layout.deviceBrandPresentOffset, layout.screenClassPresentOffset] {
            guard offset >= 0, offset + 4 <= cacheData.count else {
                throw WatchFacePatchError.offsetOutOfRange
            }
        }
        guard cacheData[layout.deviceBrandPresentOffset] == 1,
              cacheData[layout.screenClassPresentOffset] == 1 else {
            throw WatchFacePatchError.presentByteMissing
        }
        return layout
    }

    private static func writeUInt32LE(_ value: UInt32, at offset: Int, into data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { bytes in
            data.replaceSubrange(offset..<(offset + 4), with: bytes)
        }
    }

    /// Hermès: write device brand 1 at DeviceBrandOffset and
    /// delete the CacheExtra key. Returns the patched pair.
    static func hermesPatch(build: String, cacheUUID: String?,
                            cacheData: Data, extra: [String: Any]) throws -> (cacheData: Data, extra: [String: Any]) {
        let layout = try validatedLayout(build: build, cacheUUID: cacheUUID, cacheData: cacheData)
        var data = cacheData
        writeUInt32LE(1, at: layout.deviceBrandOffset, into: &data)
        var extra = extra
        extra.removeValue(forKey: hermesDeleteKey)
        return (data, extra)
    }

    /// Ultra class validation group: hardware identifier
    /// present, the original cache traceable, neither cache
    /// carries the Ultra delete key, the original screen class
    /// matches the model table's expectation, and the current
    /// value is in the known set.
    static func validateUltraClass(
        hardwareIdentifier: String?,
        originalScreenClass: UInt32?,
        expectedScreenClass: UInt32?,
        currentScreenClass: UInt32?,
        knownScreenClasses: Set<UInt32>,
        originalExtraHasUltraKey: Bool,
        currentExtraHasUltraKey: Bool
    ) throws {
        guard let hardwareIdentifier, !hardwareIdentifier.isEmpty else {
            throw WatchFacePatchError.ultraClassRejected(
                LilaCopy.localized("硬件标识为空，Ultra 类别校验未通过。", "Hardware identifier is empty; Ultra class validation failed."))
        }
        guard !originalExtraHasUltraKey, !currentExtraHasUltraKey else {
            throw WatchFacePatchError.ultraClassRejected(
                LilaCopy.localized("缓存中已存在 Ultra 标记键，Ultra 类别校验未通过。", "The Ultra marker key is already present; Ultra class validation failed."))
        }
        guard let originalScreenClass, let expectedScreenClass,
              originalScreenClass == expectedScreenClass else {
            throw WatchFacePatchError.ultraClassRejected(
                LilaCopy.localized("原始屏幕类别与机型预期不一致，Ultra 类别校验未通过。", "The original screen class does not match the model expectation; Ultra class validation failed."))
        }
        guard let currentScreenClass, knownScreenClasses.contains(currentScreenClass) else {
            throw WatchFacePatchError.ultraClassRejected(
                LilaCopy.localized("当前屏幕类别不在已知集合内，Ultra 类别校验未通过。", "The current screen class is not in the known set; Ultra class validation failed."))
        }
    }

    /// Ultra: write the selected screen class at
    /// ScreenClassOffset and delete the CacheExtra key. The
    /// caller runs `validateUltraClass` first.
    static func ultraPatch(build: String, cacheUUID: String?,
                           cacheData: Data, extra: [String: Any],
                           screenClass: UInt32 = defaultUltraScreenClass) throws -> (cacheData: Data, extra: [String: Any]) {
        let layout = try validatedLayout(build: build, cacheUUID: cacheUUID, cacheData: cacheData)
        var data = cacheData
        writeUInt32LE(screenClass, at: layout.screenClassOffset, into: &data)
        var extra = extra
        extra.removeValue(forKey: ultraDeleteKey)
        return (data, extra)
    }
}
