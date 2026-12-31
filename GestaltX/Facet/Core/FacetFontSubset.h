// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetFontSubset.h
//  On-device TrueType subsetter. Produces a single-face sfnt that keeps only
//  the glyphs needed for a set of Unicode code points (plus .notdef and the
//  components any kept composite glyph references). glyf/loca/hmtx/maxp/cmap
//  are rebuilt with a compacted glyph numbering; layout tables (GSUB/GPOS/
//  GDEF/kern/morx/DSIG) are dropped. head/hhea/OS2/post/name/cvt/fpgm/prep/
//  gasp are carried through so the system-font porter can finalize naming and
//  metrics afterwards.
//
//  This lets one multi-script font be split per writing system and each subset
//  dropped into the matching system-font slot — the Latin subset is tiny
//  enough for SFUI.ttf, while the Han/Kana/Hangul subsets fit PingFang,
//  Hiragino and Apple SD Gothic.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// In-place font-editor transforms for a single-face glyf TTF (e.g. a subset).
/// `glyphScale` resizes each glyph's outline about its own centre, keeping the
/// advance widths, UPM and line metrics — i.e. it changes the visual character
/// size ("字面") without touching spacing or layout. `lineGapScale` multiplies
/// the font's line gap to loosen/tighten line spacing (1.0 = unchanged; a value
/// adds (lineGapScale-1)*em of leading split across ascent/descent). Pass 1.0
/// to leave either dimension untouched. TrueType-outline fonts only.
FOUNDATION_EXPORT NSData *_Nullable FacetFontEdit(NSData *font,
                                                  double glyphScale,
                                                  double lineGapScale,
                                                  NSError **error);

/// Builds a subsetted single-face TTF containing only the glyphs reachable from
/// `codepoints`. `faceIndex` selects a face when `font` is a TTC. Returns nil
/// and sets `error` on a malformed or unsupported (CFF/no-glyf) font.
FOUNDATION_EXPORT NSData *_Nullable FacetFontSubsetTTF(NSData *font,
                                                       uint32_t faceIndex,
                                                       const uint32_t *codepoints,
                                                       size_t count,
                                                       NSError **error);

/// Every Unicode code point the font (face 0) actually maps to a glyph. Used to
/// keep a big slot's replacement fully covered (so no symbol the font has goes
/// blank). The returned buffer is malloc'd; `count` receives its length.
FOUNDATION_EXPORT uint32_t *_Nullable FacetFontAllCodepoints(NSData *font,
                                                             size_t *count);

/// A valid but disjoint face can be preserved in a partially matched TTC.
/// All malformed-input errors remain fatal for the entire collection.
enum { FacetFontOverlayNoCompatibleGlyphs = 2 };

/// Overlay `overlay`'s glyphs onto `base` (both glyf TrueType, face 0): keep
/// EVERY glyph of `base`, and only for the code points `overlay` also covers
/// swap in `overlay`'s (simple) outline, scaled linearly about the origin to
/// `base`'s units-per-em so the baseline is preserved (no vertical shift), with
/// the base advance unchanged. Over-wide glyphs retain the base outline.
/// theme the letters/symbols the imported font provides while preserving the
/// thousands of symbols only SFUI carries (Roman numerals, math, ★①②○→ …) that
/// a wholesale replacement blanks. `base`'s cmap, names and axes are kept.
/// Returns nil for invalid inputs or no usable overlap; keep the original face.
FOUNDATION_EXPORT NSData *_Nullable FacetFontOverlayGlyphs(NSData *base,
                                                           NSData *overlay,
                                                           NSError **error);

/// Compare mappings and original advances in every face of the output.
FOUNDATION_EXPORT BOOL FacetFontLayoutMatches(NSData *base, NSData *result);

/// Convenience: the code points a writing system needs. `script` is one of
/// "latin", "han", "japanese", "korean". The returned buffer is malloc'd and
/// must be freed by the caller; `count` receives its length.
FOUNDATION_EXPORT uint32_t *_Nullable FacetFontScriptCodepoints(NSString *script,
                                                                size_t *count);

/// The code points from `font` (face 0) that fall in a writing system, so the
/// UI can tell which scripts a font actually covers before offering them.
/// Returns the number of covered code points for `script`.
FOUNDATION_EXPORT size_t FacetFontScriptCoverage(NSData *font, NSString *script);

NS_ASSUME_NONNULL_END
