// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetFontEngine.swift
//  Swift bridge over the Facet v0.4.9 font computation layer:
//  FacetFontSubset.{h,m} (on-device TrueType subsetter + font-editor
//  transforms) and FontPatcher.{h,m} (system-font identity / metrics
//  patcher). Both engines are pure computation — font data in, font
//  data out, no file writes, no system access.
//
//  What this bridge deliberately does NOT do: install a prepared font.
//  Upstream, the prepared data is written into the system font slots
//  through the KRW file-write channel (FacetKRWFile + Terminus) after
//  SystemFontPorter rebuilds the multi-face collections. Neither the
//  porter nor the write channel is ported, so a subset produced here
//  can be previewed and exported but cannot take effect as the system
//  font yet. See FacetSystemFontApplying below.
//
//  Future UI host: the font line around
//  GestaltX/FunTools/FontInstallerView.swift (which today registers
//  imported fonts process-scope / persistent via CoreText and states
//  honestly that system-font replacement is not offered).

import Foundation

/// Writing systems the subsetter can split a multi-script font into.
/// Raw values are the script names FacetFontScriptCodepoints accepts.
enum FacetFontScript: String, CaseIterable, Sendable {
    case latin
    case han
    case japanese
    case korean
}

enum FacetFontEngineError: Error {
    case subsetFailed(String)
    case editFailed(String)
    case adaptFailed(String)
}

enum FacetFontEngine {

    // MARK: - Script code points / coverage (FacetFontSubset)

    /// The code points a writing system needs, per the subsetter's
    /// built-in ranges.
    static func scriptCodepoints(_ script: FacetFontScript) -> [UInt32] {
        var count = 0
        guard let buffer = FacetFontScriptCodepoints(script.rawValue, &count) else {
            return []
        }
        defer { free(buffer) }
        return Array(UnsafeBufferPointer(start: buffer, count: count))
    }

    /// How many of `script`'s code points `font` (face 0) covers, so a
    /// caller can offer only the slots a font actually supports.
    static func scriptCoverage(font: Data, script: FacetFontScript) -> Int {
        FacetFontScriptCoverage(font, script.rawValue)
    }

    /// All mapped scalars in the original first face (including symbols
    /// outside the script presets); no platform font lookup is performed.
    static func allCodepoints(font: Data) -> [UInt32] {
        var count = 0
        guard let buffer = FacetFontAllCodepoints(font, &count) else { return [] }
        defer { free(buffer) }
        return Array(UnsafeBufferPointer(start: buffer, count: count))
    }

    /// CJKSymbolsFallback and SFUI are both shared symbol faces. Use the
    /// original template as the base, not a subset of the imported font.
    /// Retain unsupported and over-wide glyphs. Rebuild variable tables
    /// via the identity adapter and check every face before returning.
    /// If the template is missing or incompatible, there is no output.
    static func prepareOverlay(template: Data, imported: Data) throws -> Data {
        let result: Data
        if template.starts(with: "ttcf".utf8) {
            var reason: NSString?
            guard let collection = fontpatch_overlay_collection(template, imported, &reason),
                  !collection.isEmpty else {
                throw FacetFontEngineError.adaptFailed((reason as String?) ?? "collection overlay unavailable")
            }
            result = collection
        } else {
            var error: NSError?
            guard let first = FacetFontOverlayGlyphs(template, imported, &error), !first.isEmpty else {
                throw FacetFontEngineError.adaptFailed(error?.localizedDescription ?? "overlay unavailable")
            }
            result = try adapt(target: template, source: first).font
        }
        guard FacetFontLayoutMatches(template, result) else {
            throw FacetFontEngineError.adaptFailed("overlay layout mismatch")
        }
        return result
    }

    // MARK: - Subsetting + font-editor transforms (FacetFontSubset)

    /// Single-face TTF keeping only the glyphs reachable from
    /// `codepoints`. Throws on a malformed or CFF (no-glyf) font.
    static func subset(font: Data, faceIndex: UInt32 = 0,
                       codepoints: [UInt32]) throws -> Data {
        var error: NSError?
        let result = codepoints.withUnsafeBufferPointer { pointer -> Data? in
            guard let baseAddress = pointer.baseAddress else { return nil }
            return FacetFontSubsetTTF(font, faceIndex, baseAddress,
                                      codepoints.count, &error)
        }
        guard let result else {
            throw FacetFontEngineError.subsetFailed(
                error?.localizedDescription ?? "subset failed")
        }
        return result
    }

    /// Font-editor transforms: `glyphScale` resizes each glyph's outline
    /// about its own centre (visual character size, "字面") without
    /// touching advances or line metrics; `lineGapScale` multiplies the
    /// font's line gap (1.0 leaves either dimension unchanged).
    /// These are the parameters the upstream font editor persists as
    /// `facet.font.glyphScale` / `facet.font.lineGap`; here they are
    /// plain arguments so the caller owns persistence.
    static func edit(font: Data, glyphScale: Double,
                     lineGapScale: Double) throws -> Data {
        var error: NSError?
        guard let result = FacetFontEdit(font, glyphScale,
                                         lineGapScale, &error) else {
            throw FacetFontEngineError.editFailed(
                error?.localizedDescription ?? "font edit failed")
        }
        return result
    }

    // MARK: - System-font identity patching (FontPatcher)

    /// Whether `source` has to be adapted to stand in for `target`.
    static func patchNeeded(target: Data, source: Data) -> Bool {
        fontpatch_needed(target, source)
    }

    /// Whether `source` can replace `target` at all; `reason` carries
    /// the parser's explanation when it cannot.
    static func patchSourceUsable(target: Data, source: Data)
        -> (usable: Bool, reason: String?)
    {
        var why: NSString?
        let usable = fontpatch_source_usable(target, source, &why)
        return (usable, why as String?)
    }

    /// Whether `font` came out of `adapt` (it may still carry the
    /// system font's names).
    static func patchIsAdapted(font: Data) -> Bool {
        fontpatch_is_adapted(font)
    }

    /// The font's family name (name ID 1, else 4), or nil.
    static func patchFamilyName(font: Data) -> String? {
        fontpatch_family_name(font)
    }

    /// The adapted font plus a note of what was changed (e.g. rescaled
    /// to the system font's units per em, kerning dropped).
    static func adapt(target: Data, source: Data) throws
        -> (font: Data, note: String?)
    {
        var errorOut: NSString?
        var noteOut: NSString?
        guard let result = fontpatch_adapt(target, source,
                                           &errorOut, &noteOut) else {
            throw FacetFontEngineError.adaptFailed(
                (errorOut as String?) ?? "adapt failed")
        }
        return (result, noteOut as String?)
    }

    // MARK: - Name tables (bundle resources)

    /// Bundle resource names of the ported system-font name tables in
    /// this directory (see FontNameTables-SOURCE-NOTE.md).
    static let nameTableResources: [FacetFontScript: String] = [
        .han: "PingFangUI-names",
        .japanese: "HiraginoKakuGothic-names",
        .korean: "AppleSDGothicNeo-names",
    ]

    /// Extra fallback table the Japanese slot uses upstream.
    static let cjkSymbolsFallbackResource = "CJKSymbolsFallback-names"

    static func nameTableURL(forResource name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "json")
    }
}

// MARK: - Apply channel (declaration only — not ported)

// TODO(facet-font-channel): no conformance may be written until the
// write channel lands. Upstream applies a prepared font by writing it
// over the system font files through KRW (FacetKRWFile over the
// Terminus session), with SystemFontPorter rebuilding the multi-face
// collections (SFUI / PingFang / Hiragino / Apple SD Gothic) around
// the subset first. Both pieces are out of scope for the computation
// port; until they exist, prepared fonts are preview/export only and
// no UI may present subsetting as a working system-font replacement.
protocol FacetSystemFontApplying {
    /// Writes a prepared font (subset + edit + adapt output) into the
    /// system slot for `script`. Implementations must fail closed with
    /// a user-visible reason when the channel is unavailable.
    func applyPreparedFont(_ font: Data, script: FacetFontScript) throws
}
