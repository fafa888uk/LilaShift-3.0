// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// In-memory outlines only. No device fonts, files or platform font registration.
final class FacetFontEngineTests: XCTestCase {
    private struct Glyph {
        let code: UInt32
        let advance: Int
        let ink: Int
    }

    private func u16(_ n: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)]
    }

    private func u32(_ n: Int) -> [UInt8] { u16(n >> 16) + u16(n) }

    private func read(_ bytes: [UInt8], at start: Int, length: Int) throws -> Int {
        guard start >= 0, length > 0, start <= bytes.count - length else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return bytes[start..<(start + length)].reduce(0) { $0 * 256 + Int($1) }
    }

    private func parts(_ data: Data, index: Int = 0) throws -> [String: [UInt8]] {
        let bytes = Array(data)
        let base: Int
        if bytes.prefix(4).elementsEqual("ttcf".utf8) {
            let count = try read(bytes, at: 8, length: 4)
            guard (0..<count).contains(index) else { throw CocoaError(.fileReadCorruptFile) }
            base = try read(bytes, at: 12 + index * 4, length: 4)
        } else {
            guard index == 0 else { throw CocoaError(.fileReadCorruptFile) }
            base = 0
        }
        let entries = try read(bytes, at: base + 4, length: 2)
        var result: [String: [UInt8]] = [:]
        for i in 0..<entries {
            let row = base + 12 + i * 16
            let offset = try read(bytes, at: row + 8, length: 4)
            let size = try read(bytes, at: row + 12, length: 4)
            guard offset <= bytes.count - size else { throw CocoaError(.fileReadCorruptFile) }
            let name = String(decoding: bytes[row..<(row + 4)], as: UTF8.self)
            result[name] = Array(bytes[offset..<(offset + size)])
        }
        return result
    }

    private func face(_ glyphs: [Glyph], collection: Bool = false) -> Data {
        let ordered = glyphs.sorted { $0.code < $1.code }
        var head = [UInt8](repeating: 0, count: 54)
        head.replaceSubrange(18..<20, with: u16(1000))
        head.replaceSubrange(50..<52, with: u16(1))
        var hhea = [UInt8](repeating: 0, count: 36)
        hhea.replaceSubrange(34..<36, with: u16(ordered.count + 1))
        var maxp = u32(0x10000) + u16(ordered.count + 1)
        maxp += u16(3) + u16(1)
        maxp += [UInt8](repeating: 0, count: 22)
        var loca = u32(0) + u32(0)
        var widths = u16(500) + u16(0)
        var outlines = [UInt8]()
        var mapping = u16(0) + u16(1)
        mapping += u16(3) + u16(10) + u32(12)
        mapping += u16(12) + u16(0) + u32(16 + ordered.count * 12)
        mapping += u32(0) + u32(ordered.count)
        for (index, g) in ordered.enumerated() {
            let code = u32(Int(g.code))
            mapping += code + code + u32(index + 1)
            widths += u16(g.advance) + u16(0)
            // Single contour, three on-curve points, no instructions.
            let words = [1, 0, 0, g.ink, 500, 2, 0]
            outlines += words.flatMap { u16($0) }
            outlines += [1, 1, 1]
            outlines += [0, g.ink, -g.ink, 0, 0, 500].flatMap { u16($0) }
            if !outlines.count.isMultiple(of: 2) { outlines.append(0) }
            loca += u32(outlines.count)
        }
        let tables: [String: [UInt8]] = [
            "head": head, "hhea": hhea, "maxp": maxp, "hmtx": widths,
            "loca": loca, "glyf": outlines, "cmap": mapping, "name": u32(0) + u16(6)
        ]
        var header = [UInt8]()
        if collection {
            header += Array("ttcf".utf8) + u32(0x10000)
            header += u32(1) + u32(16)
        }
        header += u32(0x10000) + u16(tables.count)
        header += [UInt8](repeating: 0, count: 6)
        let first = header.count + tables.count * 16
        var body = [UInt8]()
        for tag in tables.keys.sorted() {
            guard let table = tables[tag] else { continue }
            header += Array(tag.utf8) + u32(0)
            header += u32(first + body.count) + u32(table.count)
            body += table
            while !body.count.isMultiple(of: 4) { body.append(0) }
        }
        return Data(header + body)
    }

    private func collection(_ singles: [Data]) throws -> Data {
        var bytes = Array("ttcf".utf8)
        bytes += u32(0x10000)
        bytes += u32(singles.count)
        bytes += [UInt8](repeating: 0, count: singles.count * 4)
        for (index, data) in singles.enumerated() {
            var single = Array(data)
            let base = bytes.count
            let at = 12 + index * 4
            bytes.replaceSubrange(at..<(at + 4), with: u32(base))
            let count = try read(single, at: 4, length: 2)
            for table in 0..<count {
                let field = 12 + table * 16 + 8
                let offset = try read(single, at: field, length: 4)
                single.replaceSubrange(field..<(field + 4), with: u32(base + offset))
            }
            bytes += single
        }
        return Data(bytes)
    }

    func testCollectionKeepsDistinctMapsAndLeavesDisjointFacesInPlace() throws {
        let star = Glyph(code: 0x2605, advance: 1000, ink: 800)
        let thin = Glyph(code: 0x41, advance: 380, ink: 340)
        let wide = Glyph(code: 0x41, advance: 700, ink: 640)
        let symbol = Glyph(code: 0x2460, advance: 910, ink: 850)
        let incoming = Glyph(code: thin.code, advance: 500, ink: 440)
        let template = try collection([face([star]), face([thin]), face([wide, symbol])])
        let result = try FacetFontEngine.prepareOverlay(template: template, imported: face([incoming]))
        let expected = [star.ink, thin.ink, incoming.ink]
        for (index, ink) in expected.enumerated() {
            let old = try parts(template, index: index)
            let new = try parts(result, index: index)
            XCTAssertEqual(old["cmap"], new["cmap"])
            XCTAssertEqual(old["hmtx"], new["hmtx"])
            let loca = try XCTUnwrap(new["loca"])
            let glyf = try XCTUnwrap(new["glyf"])
            let at = try read(loca, at: 4, length: 4)
            XCTAssertEqual(try read(glyf, at: at + 6, length: 2), ink)
        }
        XCTAssertThrowsError(try FacetFontEngine.prepareOverlay(
            template: collection([face([star]), face([symbol])]), imported: face([incoming])))
        XCTAssertThrowsError(try FacetFontEngine.prepareOverlay(
            template: Data(template.prefix(16)), imported: face([incoming])))
    }

    func testPartialImportKeepsFallbackSymbolsAndBaseSpacing() throws {
        let latin = Glyph(code: 0x41, advance: 520, ink: 370)
        let circled = Glyph(code: 0x2460, advance: 900, ink: 810)
        let colon = Glyph(code: 0xFF1A, advance: 300, ink: 160)
        let source = face([Glyph(code: latin.code, advance: 480, ink: 430),
                           Glyph(code: colon.code, advance: 1000, ink: 800)])
        for collection in [true, false] {
            let original = face([latin, circled, colon], collection: collection)
            let new = try FacetFontEngine.prepareOverlay(template: original, imported: source)
            let base = try parts(original)
            let overlay = try parts(new)
            XCTAssertEqual(FacetFontEngine.allCodepoints(font: new), [latin.code, circled.code, colon.code])
            XCTAssertEqual(base["cmap"], overlay["cmap"])
            XCTAssertEqual(base["hmtx"], overlay["hmtx"])
            let loca = try XCTUnwrap(overlay["loca"])
            let glyf = try XCTUnwrap(overlay["glyf"])
            for (index, width) in [430, circled.ink, colon.ink].enumerated() {
                let start = try read(loca, at: (index + 1) * 4, length: 4)
                XCTAssertEqual(try read(glyf, at: start + 6, length: 2), width)
            }
        }
    }

    func testMissingOrDisjointTemplateProducesNoReplacement() throws {
        let symbol = face([Glyph(code: 0x2605, advance: 1000, ink: 850)])
        let letter = face([Glyph(code: 0x41, advance: 600, ink: 550)])
        XCTAssertThrowsError(try FacetFontEngine.prepareOverlay(template: Data(), imported: symbol))
        XCTAssertThrowsError(try FacetFontEngine.prepareOverlay(template: symbol, imported: letter))
        XCTAssertTrue(FacetFontEngine.allCodepoints(font: Data(symbol.prefix(20))).isEmpty)
    }

    func testPunctuationReductionRespectsInkBounds() throws {
        let period = Glyph(code: 0x3002, advance: 1000, ink: 200)
        let opening = Glyph(code: 0x300C, advance: 1000, ink: 910)
        let input = face([period, opening])
        let subset = try FacetFontEngine.subset(font: input, codepoints: [period.code, opening.code])
        let widths = try XCTUnwrap(try parts(subset)["hmtx"])
        XCTAssertEqual(try read(widths, at: 4, length: 2), period.advance / 2)
        XCTAssertEqual(try read(widths, at: 8, length: 2), opening.advance)
    }
}
