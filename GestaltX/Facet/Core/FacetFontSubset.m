// SPDX-License-Identifier: GPL-3.0-only
#import "FacetFontSubset.h"
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

// MARK: - big-endian cursor helpers (all bounds-checked by the caller)

static inline uint16_t R16(const uint8_t *p) { return (uint16_t)((p[0] << 8) | p[1]); }
static inline int16_t RS16(const uint8_t *p) { return (int16_t)R16(p); }
static inline uint32_t R32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
static void A16(NSMutableData *d, uint16_t v) {
    uint8_t b[2] = {(uint8_t)(v >> 8), (uint8_t)v}; [d appendBytes:b length:2];
}
static void A32(NSMutableData *d, uint32_t v) {
    uint8_t b[4] = {(uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8),
                    (uint8_t)v};
    [d appendBytes:b length:4];
}
static void APad(NSMutableData *d) {  // pad to a 4-byte boundary with zeros
    while (d.length & 3) { uint8_t z = 0; [d appendBytes:&z length:1]; }
}

static NSError *SubErr(NSString *m) {
    return [NSError errorWithDomain:@"Facet.FontSubset" code:1
                           userInfo:@{NSLocalizedDescriptionKey: m}];
}

// MARK: - table directory

typedef struct { const uint8_t *ptr; uint32_t len; } Table;

// Locate the sfnt directory for a face and resolve a table by tag.
static BOOL FindSfnt(const uint8_t *base, size_t total, uint32_t faceIndex,
                     uint32_t *sfntOffset) {
    if (total < 12) return NO;
    if (R32(base) == 0x74746366u /* 'ttcf' */) {
        uint32_t n = R32(base + 8);
        if (faceIndex >= n) return NO;
        size_t rec = 12 + (size_t)faceIndex * 4;
        if (rec + 4 > total) return NO;
        *sfntOffset = R32(base + rec);
        return *sfntOffset + 12 <= total;
    }
    if (faceIndex != 0) return NO;
    *sfntOffset = 0;
    return YES;
}

static BOOL GetTable(const uint8_t *base, size_t total, uint32_t sfnt,
                     const char tag[4], Table *out) {
    if (sfnt + 12 > total) return NO;
    uint16_t numTables = R16(base + sfnt + 4);
    size_t dir = sfnt + 12;
    uint32_t want = R32((const uint8_t *)tag);
    for (uint16_t i = 0; i < numTables; i++) {
        size_t rec = dir + (size_t)i * 16;
        if (rec + 16 > total) return NO;
        if (R32(base + rec) == want) {
            uint32_t off = R32(base + rec + 8);
            uint32_t len = R32(base + rec + 12);
            if ((size_t)off + len > total) return NO;
            out->ptr = base + off;
            out->len = len;
            return YES;
        }
    }
    return NO;
}

// Advance and left side bearing of a glyph; glyphs past numberOfHMetrics share
// the last advance and store only a bearing.
static void ReadHMetric(Table hmtx, uint16_t numHM, uint32_t g, uint16_t *adv, int16_t *lsb) {
    *adv = 0; *lsb = 0;
    if (!numHM) return;
    size_t a = (size_t)(g < numHM ? g : numHM - 1u) * 4;
    size_t l = g < numHM ? a + 2 : (size_t)numHM * 4 + (size_t)(g - numHM) * 2;
    if (a + 2 <= hmtx.len) *adv = R16(hmtx.ptr + a);
    if (l + 2 <= hmtx.len) *lsb = RS16(hmtx.ptr + l);
}

// MARK: - cmap lookup (formats 4 and 12)

typedef struct {
    const uint8_t *sub;   // chosen subtable
    uint32_t subLen;
    uint16_t format;
} Cmap;

static BOOL ChooseCmap(Table cmap, Cmap *out) {
    const uint8_t *p = cmap.ptr;
    if (cmap.len < 4) return NO;
    uint16_t n = R16(p + 2);
    const uint8_t *best = NULL; uint16_t bestFmt = 0; int bestScore = -1;
    for (uint16_t i = 0; i < n; i++) {
        size_t rec = 4 + (size_t)i * 8;
        if (rec + 8 > cmap.len) break;
        uint16_t plat = R16(p + rec);
        uint16_t enc = R16(p + rec + 2);
        uint32_t off = R32(p + rec + 4);
        if (off + 4 > cmap.len) continue;
        uint16_t fmt = R16(p + off);
        int score = -1;
        if (fmt == 12 && ((plat == 3 && enc == 10) || (plat == 0))) score = 100;
        else if (fmt == 12) score = 90;
        else if (fmt == 4 && plat == 3 && enc == 1) score = 60;
        else if (fmt == 4 && plat == 0) score = 55;
        else if (fmt == 4) score = 50;
        else if (fmt == 6) score = 30;
        if (score > bestScore) {
            bestScore = score; best = p + off; bestFmt = fmt;
            out->subLen = cmap.len - off;
        }
    }
    if (!best) return NO;
    out->sub = best; out->format = bestFmt;
    return YES;
}

static uint32_t CmapLookup(const Cmap *c, uint32_t cp) {
    const uint8_t *p = c->sub;
    if (c->format == 4) {
        if (cp > 0xFFFF) return 0;
        uint16_t segX2 = R16(p + 6);
        uint16_t segs = segX2 / 2;
        const uint8_t *endC = p + 14;
        const uint8_t *startC = endC + segX2 + 2;
        const uint8_t *idDelta = startC + segX2;
        const uint8_t *idRange = idDelta + segX2;
        for (uint16_t s = 0; s < segs; s++) {
            uint16_t end = R16(endC + s * 2);
            if (cp > end) continue;
            uint16_t start = R16(startC + s * 2);
            if (cp < start) return 0;
            uint16_t delta = R16(idDelta + s * 2);
            uint16_t ro = R16(idRange + s * 2);
            if (ro == 0) return (uint16_t)(cp + delta);
            const uint8_t *gp = idRange + s * 2 + ro + (cp - start) * 2;
            uint16_t g = R16(gp);
            return g ? (uint16_t)(g + delta) : 0;
        }
        return 0;
    }
    if (c->format == 12) {
        uint32_t nGroups = R32(p + 12);
        const uint8_t *g = p + 16;
        uint32_t lo = 0, hi = nGroups;  // binary search
        while (lo < hi) {
            uint32_t mid = (lo + hi) / 2;
            const uint8_t *e = g + (size_t)mid * 12;
            uint32_t sc = R32(e), ec = R32(e + 4);
            if (cp < sc) hi = mid;
            else if (cp > ec) lo = mid + 1;
            else return R32(e + 8) + (cp - sc);
        }
        return 0;
    }
    if (c->format == 6) {
        uint16_t first = R16(p + 6), cnt = R16(p + 8);
        if (cp < first || cp >= (uint32_t)first + cnt) return 0;
        return R16(p + 10 + (cp - first) * 2);
    }
    return 0;
}

// MARK: - composite component walk

// Calls back with the byte offset (within the glyph) of each component's
// 2-byte glyphIndex field, so the caller can both close over and rewrite them.
static BOOL WalkComponents(const uint8_t *g, uint32_t len,
                           void (^each)(uint32_t gidFieldOffset, uint16_t gid)) {
    if (len < 10) return NO;
    uint32_t off = 10;
    for (;;) {
        if (off + 4 > len) return NO;
        uint16_t flags = R16(g + off);
        uint16_t gid = R16(g + off + 2);
        each(off + 2, gid);
        off += 4;
        off += (flags & 0x0001) ? 4 : 2;        // ARG_1_AND_2_ARE_WORDS
        if (flags & 0x0008) off += 2;            // WE_HAVE_A_SCALE
        else if (flags & 0x0040) off += 4;       // X_AND_Y_SCALE
        else if (flags & 0x0080) off += 8;       // WE_HAVE_A_TWO_BY_TWO
        if (off > len) return NO;
        if (!(flags & 0x0020)) break;            // MORE_COMPONENTS
    }
    return YES;
}

// MARK: - font-editor transforms

// Decode a simple glyph's absolute points, scale about its bbox centre, and
// re-encode as a fresh simple glyph (instructions dropped). Returns nil for a
// non-simple/empty glyph so the caller copies it unchanged.
static NSData *ScaleSimpleGlyph(const uint8_t *g, uint32_t len, double s) {
    if (len < 10) return nil;
    int nc = RS16(g);
    if (nc < 0) return nil;                 // composite: caller copies as-is
    uint32_t off = 10 + (uint32_t)nc * 2;
    if (off + 2 > len) return nil;
    int numPts = nc ? R16(g + off - 2) + 1 : 0;
    uint16_t insLen = R16(g + off); off += 2 + insLen;
    if (off > len || numPts <= 0) return nil;
    uint8_t *flags = malloc(numPts); if (!flags) return nil;
    int fi = 0;
    while (fi < numPts && off < len) {
        uint8_t f = g[off++]; flags[fi++] = f;
        if (f & 0x08) { if (off >= len) break; uint8_t r = g[off++]; while (r-- && fi < numPts) flags[fi++] = f; }
    }
    if (fi != numPts) { free(flags); return nil; }
    double *xs = malloc(sizeof(double) * numPts), *ys = malloc(sizeof(double) * numPts);
    if (!xs || !ys) { free(flags); free(xs); free(ys); return nil; }
    int x = 0;
    for (int i = 0; i < numPts; i++) {
        uint8_t f = flags[i];
        if (f & 0x02) { if (off >= len) { free(flags); free(xs); free(ys); return nil; } int d = g[off++]; x += (f & 0x10) ? d : -d; }
        else if (!(f & 0x10)) { if (off + 2 > len) { free(flags); free(xs); free(ys); return nil; } x += RS16(g + off); off += 2; }
        xs[i] = x;
    }
    int y = 0;
    for (int i = 0; i < numPts; i++) {
        uint8_t f = flags[i];
        if (f & 0x04) { if (off >= len) { free(flags); free(xs); free(ys); return nil; } int d = g[off++]; y += (f & 0x20) ? d : -d; }
        else if (!(f & 0x20)) { if (off + 2 > len) { free(flags); free(xs); free(ys); return nil; } y += RS16(g + off); off += 2; }
        ys[i] = y;
    }
    // Scale about the ink bbox centre so the glyph grows/shrinks in place.
    double xmn = 1e18, ymn = 1e18, xmx = -1e18, ymx = -1e18;
    for (int i = 0; i < numPts; i++) { xmn = fmin(xmn, xs[i]); xmx = fmax(xmx, xs[i]); ymn = fmin(ymn, ys[i]); ymx = fmax(ymx, ys[i]); }
    double cx = (xmn + xmx) / 2, cy = (ymn + ymx) / 2;
    int *nx = malloc(sizeof(int) * numPts), *ny = malloc(sizeof(int) * numPts);
    int bxmn = INT_MAX, bymn = INT_MAX, bxmx = INT_MIN, bymx = INT_MIN;
    for (int i = 0; i < numPts; i++) {
        nx[i] = (int)lround(cx + (xs[i] - cx) * s);
        ny[i] = (int)lround(cy + (ys[i] - cy) * s);
        bxmn = MIN(bxmn, nx[i]); bxmx = MAX(bxmx, nx[i]); bymn = MIN(bymn, ny[i]); bymx = MAX(bymx, ny[i]);
    }
    NSMutableData *out = [NSMutableData data];
    A16(out, (uint16_t)nc); A16(out, (uint16_t)bxmn); A16(out, (uint16_t)bymn); A16(out, (uint16_t)bxmx); A16(out, (uint16_t)bymx);
    for (int i = 0; i < nc; i++) A16(out, R16(g + 10 + i * 2));   // endPts unchanged
    A16(out, 0);   // instructionLength = 0 (drop hinting)
    NSMutableData *fl = [NSMutableData data], *xd = [NSMutableData data], *yd = [NSMutableData data];
    int px = 0, py = 0;
    for (int i = 0; i < numPts; i++) {
        uint8_t f = flags[i] & 0x01; int dx = nx[i] - px, dy = ny[i] - py;
        if (dx == 0) f |= 0x10; else if (dx >= -255 && dx <= 255) { f |= 0x02; if (dx > 0) f |= 0x10; uint8_t z = abs(dx); [xd appendBytes:&z length:1]; } else A16(xd, (uint16_t)(int16_t)dx);
        if (dy == 0) f |= 0x20; else if (dy >= -255 && dy <= 255) { f |= 0x04; if (dy > 0) f |= 0x20; uint8_t z = abs(dy); [yd appendBytes:&z length:1]; } else A16(yd, (uint16_t)(int16_t)dy);
        [fl appendBytes:&f length:1]; px = nx[i]; py = ny[i];
    }
    [out appendData:fl]; [out appendData:xd]; [out appendData:yd];
    free(flags); free(xs); free(ys); free(nx); free(ny);
    return out;
}

NSData *FacetFontEdit(NSData *font, double glyphScale, double lineGapScale, NSError **error) {
    if (!isfinite(glyphScale) || glyphScale < 0.3 || glyphScale > 2.0) glyphScale = 1.0;
    if (!isfinite(lineGapScale) || lineGapScale < 0.5 || lineGapScale > 3.0) lineGapScale = 1.0;
    if (glyphScale == 1.0 && lineGapScale == 1.0) return font;
    const uint8_t *base = font.bytes; size_t total = font.length; uint32_t sfnt = 0;
    if (!FindSfnt(base, total, 0, &sfnt)) { if (error) *error = SubErr(@"not a usable sfnt"); return nil; }
    Table head, maxp, loca, glyf;
    if (!GetTable(base, total, sfnt, "head", &head) || !GetTable(base, total, sfnt, "maxp", &maxp) ||
        !GetTable(base, total, sfnt, "loca", &loca) || !GetTable(base, total, sfnt, "glyf", &glyf) ||
        head.len < 54 || maxp.len < 6) {
        if (error) *error = SubErr(@"glyf font required for editing"); return nil;
    }
    int longLoca = RS16(head.ptr + 50);
    uint16_t numGlyphs = R16(maxp.ptr + 4);
    uint32_t *lo = malloc((size_t)(numGlyphs + 1) * sizeof(uint32_t));
    if (!lo) { if (error) *error = SubErr(@"oom"); return nil; }
    for (uint32_t i = 0; i <= numGlyphs; i++) lo[i] = longLoca ? R32(loca.ptr + i * 4) : (uint32_t)R16(loca.ptr + i * 2) * 2;

    Table hheaT, hmtxT; NSMutableData *newHmtx = nil; uint16_t numHM = 0;
    if (glyphScale != 1.0 && GetTable(base, total, sfnt, "hhea", &hheaT) && hheaT.len >= 36 &&
        GetTable(base, total, sfnt, "hmtx", &hmtxT)) {
        numHM = R16(hheaT.ptr + 34);
        newHmtx = [NSMutableData dataWithBytes:hmtxT.ptr length:hmtxT.len];
    }
    NSMutableData *newGlyf = [NSMutableData data], *newLoca = [NSMutableData data];
    A32(newLoca, 0);
    for (uint32_t g = 0; g < numGlyphs; g++) {
        uint32_t s0 = lo[g], e0 = lo[g + 1];
        if (e0 > s0 && e0 <= glyf.len) {
            NSData *scaled = (glyphScale != 1.0) ? ScaleSimpleGlyph(glyf.ptr + s0, e0 - s0, glyphScale) : nil;
            if (scaled && newHmtx) {   // move the bearing with the outline's left edge
                size_t l = g < numHM ? (size_t)g * 4 + 2 : (size_t)numHM * 4 + (size_t)(g - numHM) * 2;
                if (l + 2 <= newHmtx.length) {
                    uint8_t *m = newHmtx.mutableBytes;
                    int v = RS16(m + l) + RS16((const uint8_t *)scaled.bytes + 2) - RS16(glyf.ptr + s0 + 2);
                    m[l] = (uint8_t)(v >> 8); m[l + 1] = (uint8_t)v;
                }
            }
            if (scaled) [newGlyf appendData:scaled];
            else [newGlyf appendBytes:glyf.ptr + s0 length:e0 - s0];   // composite/empty: copy
        }
        if (newGlyf.length & 1) { uint8_t z = 0; [newGlyf appendBytes:&z length:1]; }
        A32(newLoca, (uint32_t)newGlyf.length);
    }

    // Reassemble: replace glyf/loca, patch head (long loca), scale line gap.
    typedef struct { const char *tag; NSData *d; } T;
    NSMutableArray<NSDictionary *> *tables = [NSMutableArray array];
    uint16_t numTables = R16(base + sfnt + 4);
    for (uint16_t i = 0; i < numTables; i++) {
        size_t rec = sfnt + 12 + (size_t)i * 16;
        char tg[5] = {0}; memcpy(tg, base + rec, 4);
        uint32_t off = R32(base + rec + 8), len = R32(base + rec + 12);
        if ((size_t)off + len > total) continue;
        NSData *d;
        if (!strcmp(tg, "glyf")) d = newGlyf;
        else if (!strcmp(tg, "loca")) d = newLoca;
        else if (!strcmp(tg, "hmtx") && newHmtx) d = newHmtx;
        else if (!strcmp(tg, "head")) {
            NSMutableData *h = [NSMutableData dataWithBytes:base + off length:len];
            uint8_t *m = h.mutableBytes; m[8] = m[9] = m[10] = m[11] = 0; m[50] = 0; m[51] = 1; d = h;
        } else if (!strcmp(tg, "hhea") && lineGapScale != 1.0 && len >= 36) {
            // Add leading: bump ascent up and descent down by half the extra em each.
            NSMutableData *h = [NSMutableData dataWithBytes:base + off length:len];
            uint8_t *m = h.mutableBytes; int upm = R16(head.ptr + 18);
            int add = (int)lround((lineGapScale - 1.0) * upm / 2.0);
            int asc = RS16(m + 4) + add, dsc = RS16(m + 6) - add;
            m[4] = (uint8_t)(asc >> 8); m[5] = (uint8_t)asc; m[6] = (uint8_t)(dsc >> 8); m[7] = (uint8_t)dsc; d = h;
        } else d = [NSData dataWithBytes:base + off length:len];
        [tables addObject:@{@"tag": @(tg), @"data": d}];
    }
    free(lo);
    [tables sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"tag"] compare:b[@"tag"]]; }];
    uint16_t numT = (uint16_t)tables.count, sr = 16, es = 0;
    while ((uint16_t)(sr * 2) <= numT * 16) { sr *= 2; es++; }
    NSMutableData *out = [NSMutableData data];
    A32(out, 0x00010000); A16(out, numT); A16(out, sr); A16(out, es); A16(out, (uint16_t)(numT * 16 - sr));
    uint32_t offset = 12 + (uint32_t)numT * 16;
    NSMutableData *dir = [NSMutableData data], *body = [NSMutableData data];
    size_t headDir = 0; BOOL haveHead = NO;
    for (NSDictionary *t in tables) {
        NSData *d = t[@"data"]; uint32_t len = (uint32_t)d.length;
        NSMutableData *pad = [d mutableCopy]; while (pad.length & 3) { uint8_t z = 0; [pad appendBytes:&z length:1]; }
        uint32_t sum = 0; const uint8_t *pb = pad.bytes; for (NSUInteger i = 0; i < pad.length; i += 4) sum += R32(pb + i);
        uint32_t tagv = R32((const uint8_t *)[t[@"tag"] UTF8String]);
        if (tagv == 0x68656164u) { headDir = dir.length; haveHead = YES; }
        A32(dir, tagv); A32(dir, sum); A32(dir, offset); A32(dir, len);
        [body appendData:d]; APad(body); offset += (len + 3) & ~3u;
    }
    [out appendData:dir]; [out appendData:body];
    if (haveHead) {
        const uint8_t *fb = out.bytes; uint32_t fsum = 0;
        for (NSUInteger i = 0; i + 4 <= out.length; i += 4) fsum += R32(fb + i);
        uint32_t adj = 0xB1B0AFBAu - fsum;
        uint32_t ho = R32((const uint8_t *)out.bytes + 12 + headDir + 8);
        uint8_t *m = out.mutableBytes;
        m[ho + 8] = (uint8_t)(adj >> 24); m[ho + 9] = (uint8_t)(adj >> 16); m[ho + 10] = (uint8_t)(adj >> 8); m[ho + 11] = (uint8_t)adj;
    }
    return out;
}

// MARK: - subset

NSData *FacetFontSubsetTTF(NSData *font, uint32_t faceIndex,
                           const uint32_t *codepoints, size_t count,
                           NSError **error) {
    const uint8_t *base = font.bytes;
    size_t total = font.length;
    uint32_t sfnt = 0;
    if (!FindSfnt(base, total, faceIndex, &sfnt)) {
        if (error) *error = SubErr(@"not a usable sfnt/ttc");
        return nil;
    }
    Table head, maxp, loca, glyf, hhea, hmtx, cmapT;
    if (GetTable(base, total, sfnt, "CFF ", &glyf) ||
        GetTable(base, total, sfnt, "CFF2", &glyf)) {
        if (error) *error = SubErr(@"CFF fonts are not supported (TrueType only)");
        return nil;
    }
    if (!GetTable(base, total, sfnt, "head", &head) ||
        !GetTable(base, total, sfnt, "maxp", &maxp) ||
        !GetTable(base, total, sfnt, "loca", &loca) ||
        !GetTable(base, total, sfnt, "glyf", &glyf) ||
        !GetTable(base, total, sfnt, "hhea", &hhea) ||
        !GetTable(base, total, sfnt, "hmtx", &hmtx) ||
        !GetTable(base, total, sfnt, "cmap", &cmapT)) {
        if (error) *error = SubErr(@"font is missing a required TrueType table");
        return nil;
    }
    if (head.len < 54 || hhea.len < 36 || maxp.len < 6) {
        if (error) *error = SubErr(@"malformed head/hhea/maxp");
        return nil;
    }
    int longLoca = RS16(head.ptr + 50);
    uint16_t numGlyphs = R16(maxp.ptr + 4);
    uint16_t numHMetrics = R16(hhea.ptr + 34);
    if (numGlyphs == 0) { if (error) *error = SubErr(@"empty font"); return nil; }

    // Original loca offsets (numGlyphs + 1).
    uint32_t *lo = malloc((size_t)(numGlyphs + 1) * sizeof(uint32_t));
    if (!lo) { if (error) *error = SubErr(@"oom"); return nil; }
    size_t need = longLoca ? (size_t)(numGlyphs + 1) * 4 : (size_t)(numGlyphs + 1) * 2;
    if (loca.len < need) { free(lo); if (error) *error = SubErr(@"loca too short"); return nil; }
    for (uint32_t i = 0; i <= numGlyphs; i++)
        lo[i] = longLoca ? R32(loca.ptr + i * 4) : (uint32_t)R16(loca.ptr + i * 2) * 2;

    Cmap cmap;
    if (!ChooseCmap(cmapT, &cmap)) { free(lo); if (error) *error = SubErr(@"no usable cmap subtable"); return nil; }

    // keep[gid]; also remember which code points resolved, for the new cmap.
    uint8_t *keep = calloc(numGlyphs, 1);
    uint32_t *stack = malloc((size_t)numGlyphs * sizeof(uint32_t));
    typedef struct { uint32_t cp; uint32_t gid; } CM;
    // count arrives from the caller; refuse a size whose
    // byte count would overflow size_t instead of wrapping
    // into a small allocation the loop then overruns.
    CM *maps = count <= SIZE_MAX / sizeof(CM) ? malloc(count * sizeof(CM)) : NULL;
    if (!keep || !stack || !maps) { free(lo); free(keep); free(stack); free(maps);
        if (error) *error = SubErr(@"oom"); return nil; }
    size_t mapCount = 0;
    __block size_t sp = 0;
    keep[0] = 1; stack[sp++] = 0;  // .notdef
    for (size_t i = 0; i < count; i++) {
        uint32_t gid = CmapLookup(&cmap, codepoints[i]);
        if (gid == 0 || gid >= numGlyphs) continue;
        maps[mapCount].cp = codepoints[i];
        maps[mapCount].gid = gid;
        mapCount++;
        if (!keep[gid]) { keep[gid] = 1; stack[sp++] = gid; }
    }
    // Closure over composite components.
    while (sp) {
        uint32_t gid = stack[--sp];
        uint32_t s = lo[gid], e = lo[gid + 1];
        if (e <= s || e > glyf.len || e - s < 10) continue;
        const uint8_t *g = glyf.ptr + s;
        if (RS16(g) >= 0) continue;  // simple glyph
        WalkComponents(g, e - s, ^(uint32_t fieldOff, uint16_t comp) {
            if (comp < numGlyphs && !keep[comp]) { keep[comp] = 1; stack[sp++] = comp; }
        });
    }

    // old -> new GID (compacted, ascending; .notdef stays 0).
    int32_t *remap = malloc((size_t)numGlyphs * sizeof(int32_t));
    uint32_t *order = malloc((size_t)numGlyphs * sizeof(uint32_t));
    if (!remap || !order) { free(lo); free(keep); free(stack); free(maps); free(remap); free(order);
        if (error) *error = SubErr(@"oom"); return nil; }
    uint32_t newCount = 0;
    for (uint32_t g = 0; g < numGlyphs; g++) {
        if (keep[g]) { remap[g] = (int32_t)newCount; order[newCount] = g; newCount++; }
        else remap[g] = -1;
    }

    // Rebuild glyf + loca.
    NSMutableData *newGlyf = [NSMutableData data];
    NSMutableData *newLoca = [NSMutableData data];
    A32(newLoca, 0);
    for (uint32_t n = 0; n < newCount; n++) {
        uint32_t g = order[n];
        uint32_t s = lo[g], e = lo[g + 1];
        if (e > glyf.len || e < s) e = s;  // defensive
        uint32_t glen = e - s;
        if (glen >= 10) {
            NSMutableData *gd = [NSMutableData dataWithBytes:glyf.ptr + s length:glen];
            if (RS16((const uint8_t *)gd.bytes) < 0) {  // composite: rewrite comp GIDs
                uint8_t *m = gd.mutableBytes;
                WalkComponents(m, glen, ^(uint32_t fieldOff, uint16_t comp) {
                    int32_t nw = (comp < numGlyphs) ? remap[comp] : -1;
                    if (nw < 0) nw = 0;
                    m[fieldOff] = (uint8_t)(nw >> 8); m[fieldOff + 1] = (uint8_t)nw;
                });
            }
            [newGlyf appendData:gd];
        }
        if (newGlyf.length & 1) { uint8_t z = 0; [newGlyf appendBytes:&z length:1]; }
        A32(newLoca, (uint32_t)newGlyf.length);
    }

    // Full-width CJK punctuation whose advance should be capped to a half-em.
    // The system normally compresses these via the GPOS `halt`/`chws` features,
    // which subsetting drops — so a font with full-em punctuation would leave a
    // whole empty cell after each mark. Cap to half-em (narrower marks keep
    // their own width). Mark the kept gids first.
    uint16_t capUPM = R16(head.ptr + 18);
    uint8_t *halfWidth = calloc(newCount, 1);
    if (halfWidth) {
        for (size_t i = 0; i < mapCount; i++) {
            uint32_t cp = maps[i].cp;
            BOOL p = (cp == 0x3001 || cp == 0x3002) ||
                     (cp >= 0x3008 && cp <= 0x3011) || (cp >= 0x3014 && cp <= 0x301F) ||
                     (cp >= 0x2018 && cp <= 0x201F) ||
                     cp == 0xFF01 || cp == 0xFF0C || cp == 0xFF0E || cp == 0xFF1A ||
                     cp == 0xFF1B || cp == 0xFF1F || cp == 0xFF08 || cp == 0xFF09 ||
                     cp == 0xFF0D || cp == 0xFF5B || cp == 0xFF5D || cp == 0xFF5E;
            if (!p) continue;
            uint32_t gid = maps[i].gid;
            // Only cap when the glyph's ink actually fits in a half-em, so an
            // opening bracket/quote (ink on the right) is NOT squeezed into the
            // next character — that overlap looked like garbled text.
            uint32_t gs = lo[gid], ge = lo[gid + 1];
            if (ge > gs && gs + 10 <= glyf.len) {
                int xMax = RS16(glyf.ptr + gs + 6);
                if (xMax > 0 && xMax <= (int)(capUPM / 2)) {
                    int32_t ng = remap[gid];
                    if (ng >= 0 && ng < (int32_t)newCount) halfWidth[ng] = 1;
                }
            }
        }
    }

    // hmtx (all full metrics) + hhea.numberOfHMetrics = newCount.
    NSMutableData *newHmtx = [NSMutableData data];
    for (uint32_t n = 0; n < newCount; n++) {
        uint32_t g = order[n];
        uint16_t adv; int16_t lsb;
        if (g < numHMetrics && (g * 4 + 4) <= hmtx.len) {
            adv = R16(hmtx.ptr + g * 4); lsb = RS16(hmtx.ptr + g * 4 + 2);
        } else {
            adv = numHMetrics ? R16(hmtx.ptr + (uint32_t)(numHMetrics - 1) * 4) : 0;
            size_t off = (size_t)numHMetrics * 4 + (size_t)(g - numHMetrics) * 2;
            lsb = (off + 2 <= hmtx.len) ? RS16(hmtx.ptr + off) : 0;
        }
        if (halfWidth && halfWidth[n] && capUPM > 0 && adv > capUPM / 2) adv = capUPM / 2;
        A16(newHmtx, adv); A16(newHmtx, (uint16_t)lsb);
    }

    // New cmap: format 4 (BMP) + format 12 (full), built from resolved maps.
    // Sort maps by code point.
    qsort_b(maps, mapCount, sizeof(CM), ^int(const void *a, const void *b) {
        uint32_t x = ((const CM *)a)->cp, y = ((const CM *)b)->cp;
        return x < y ? -1 : (x > y ? 1 : 0);
    });
    // Deduplicate code points (keep first).
    size_t uniq = 0;
    for (size_t i = 0; i < mapCount; i++)
        if (i == 0 || maps[i].cp != maps[i - 1].cp) maps[uniq++] = maps[i];
    mapCount = uniq;

    // format 12 groups.
    NSMutableData *groups = [NSMutableData data];
    uint32_t nGroups = 0;
    for (size_t i = 0; i < mapCount;) {
        uint32_t sc = maps[i].cp, sg = (uint32_t)remap[maps[i].gid];
        size_t j = i + 1;
        while (j < mapCount && maps[j].cp == maps[j - 1].cp + 1 &&
               (uint32_t)remap[maps[j].gid] == sg + (uint32_t)(j - i)) j++;
        A32(groups, sc); A32(groups, maps[j - 1].cp); A32(groups, sg);
        nGroups++; i = j;
    }
    NSMutableData *fmt12 = [NSMutableData data];
    A16(fmt12, 12); A16(fmt12, 0); A32(fmt12, 16 + nGroups * 12);
    A32(fmt12, 0); A32(fmt12, nGroups); [fmt12 appendData:groups];

    // format 4 (BMP only). Build segments from BMP code points + a terminator.
    NSMutableData *f4ends = [NSMutableData data], *f4starts = [NSMutableData data];
    NSMutableData *f4delta = [NSMutableData data], *f4range = [NSMutableData data];
    uint16_t segCount = 0;
    for (size_t i = 0; i < mapCount;) {
        if (maps[i].cp > 0xFFFF) break;
        uint32_t sc = maps[i].cp, sg = (uint32_t)remap[maps[i].gid];
        size_t j = i + 1;
        while (j < mapCount && maps[j].cp <= 0xFFFF &&
               maps[j].cp == maps[j - 1].cp + 1 &&
               (uint32_t)remap[maps[j].gid] == sg + (uint32_t)(j - i)) j++;
        A16(f4ends, (uint16_t)maps[j - 1].cp);
        A16(f4starts, (uint16_t)sc);
        A16(f4delta, (uint16_t)(sg - sc));   // idRangeOffset 0 => gid=(cp+delta)
        A16(f4range, 0);
        segCount++; i = j;
    }
    // terminator segment 0xFFFF.
    A16(f4ends, 0xFFFF); A16(f4starts, 0xFFFF); A16(f4delta, 1); A16(f4range, 0);
    segCount++;
    uint16_t segX2 = segCount * 2;
    // searchRange = 2 * (largest power of two <= segCount); entrySelector =
    // log2 of that power; rangeShift = 2*segCount - searchRange.
    uint16_t pow2 = 1; uint16_t es = 0;
    while ((uint32_t)pow2 * 2 <= segCount) { pow2 *= 2; es++; }
    uint16_t searchRange = (uint16_t)(pow2 * 2);
    uint16_t rangeShift = segX2 - searchRange;
    NSMutableData *fmt4 = [NSMutableData data];
    uint32_t f4len = 16 + (uint32_t)segX2 * 4 + 2;
    A16(fmt4, 4); A16(fmt4, (uint16_t)f4len); A16(fmt4, 0);
    A16(fmt4, segX2); A16(fmt4, searchRange); A16(fmt4, es); A16(fmt4, rangeShift);
    [fmt4 appendData:f4ends]; A16(fmt4, 0);  // reservedPad
    [fmt4 appendData:f4starts]; [fmt4 appendData:f4delta]; [fmt4 appendData:f4range];

    // cmap header: encodings (3,1)->fmt4, (0,3)->fmt4, (3,10)->fmt12, (0,4)->fmt12.
    NSMutableData *cmapOut = [NSMutableData data];
    A16(cmapOut, 0); A16(cmapOut, 4);
    uint32_t hdr = 4 + 4 * 8;
    uint32_t off4 = hdr, off12 = hdr + (uint32_t)fmt4.length;
    A16(cmapOut, 3); A16(cmapOut, 1); A32(cmapOut, off4);
    A16(cmapOut, 0); A16(cmapOut, 3); A32(cmapOut, off4);
    A16(cmapOut, 3); A16(cmapOut, 10); A32(cmapOut, off12);
    A16(cmapOut, 0); A16(cmapOut, 4); A32(cmapOut, off12);
    [cmapOut appendData:fmt4]; [cmapOut appendData:fmt12];

    // maxp (set numGlyphs), hhea (numberOfHMetrics), head (longLoca, cksum 0).
    NSMutableData *maxpOut = [NSMutableData dataWithBytes:maxp.ptr length:maxp.len];
    { uint8_t *m = maxpOut.mutableBytes; m[4] = (uint8_t)(newCount >> 8); m[5] = (uint8_t)newCount; }
    NSMutableData *hheaOut = [NSMutableData dataWithBytes:hhea.ptr length:hhea.len];
    { uint8_t *m = hheaOut.mutableBytes; m[34] = (uint8_t)(newCount >> 8); m[35] = (uint8_t)newCount; }
    NSMutableData *headOut = [NSMutableData dataWithBytes:head.ptr length:head.len];
    { uint8_t *m = headOut.mutableBytes; m[8] = m[9] = m[10] = m[11] = 0;  // checkSumAdjustment
      m[50] = 0; m[51] = 1; }  // indexToLocFormat = long

    // post format 3 (drop glyph names).
    NSMutableData *postOut = [NSMutableData data];
    A32(postOut, 0x00030000); A32(postOut, 0); A32(postOut, 0);  // ver, italic, underline
    A32(postOut, 0); A32(postOut, 0); A32(postOut, 0); A32(postOut, 0); A32(postOut, 0);

    // Carry-through tables (metrics/names/hinting).
    Table os2 = {0}, name = {0}, cvt = {0}, fpgm = {0}, prep = {0}, gasp = {0};
    GetTable(base, total, sfnt, "OS/2", &os2);
    GetTable(base, total, sfnt, "name", &name);
    GetTable(base, total, sfnt, "cvt ", &cvt);
    GetTable(base, total, sfnt, "fpgm", &fpgm);
    GetTable(base, total, sfnt, "prep", &prep);
    GetTable(base, total, sfnt, "gasp", &gasp);

    // Assemble the output sfnt.
    typedef struct { const char *tag; NSData *data; } Out;
    NSMutableArray<NSDictionary *> *tables = [NSMutableArray array];
    void (^add)(const char *, NSData *) = ^(const char *tag, NSData *d) {
        if (d) [tables addObject:@{@"tag": @(tag), @"data": d}];
    };
    add("cmap", cmapOut);
    add("cvt ", cvt.ptr ? [NSData dataWithBytes:cvt.ptr length:cvt.len] : nil);
    add("fpgm", fpgm.ptr ? [NSData dataWithBytes:fpgm.ptr length:fpgm.len] : nil);
    add("gasp", gasp.ptr ? [NSData dataWithBytes:gasp.ptr length:gasp.len] : nil);
    add("glyf", newGlyf);
    add("head", headOut);
    add("hhea", hheaOut);
    add("hmtx", newHmtx);
    add("loca", newLoca);
    add("maxp", maxpOut);
    add("name", name.ptr ? [NSData dataWithBytes:name.ptr length:name.len] : nil);
    add("OS/2", os2.ptr ? [NSData dataWithBytes:os2.ptr length:os2.len] : nil);
    add("post", postOut);
    add("prep", prep.ptr ? [NSData dataWithBytes:prep.ptr length:prep.len] : nil);
    [tables sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"tag"] compare:b[@"tag"]];
    }];

    uint16_t numT = (uint16_t)tables.count;
    uint16_t sr = 16, e2 = 0;
    while ((uint16_t)(sr * 2) <= numT * 16 && sr * 2 > sr) { sr *= 2; e2++; }
    NSMutableData *out = [NSMutableData data];
    A32(out, 0x00010000); A16(out, numT); A16(out, sr); A16(out, e2);
    A16(out, (uint16_t)(numT * 16 - sr));
    uint32_t offset = 12 + (uint32_t)numT * 16;
    NSMutableData *body = [NSMutableData data];
    NSMutableData *dir = [NSMutableData data];
    size_t headDirPos = 0; BOOL haveHeadDir = NO;
    for (NSDictionary *t in tables) {
        NSData *d = t[@"data"];
        uint32_t len = (uint32_t)d.length;
        // checksum over the padded table.
        NSMutableData *padded = [d mutableCopy];
        while (padded.length & 3) { uint8_t z = 0; [padded appendBytes:&z length:1]; }
        uint32_t sum = 0; const uint8_t *pb = padded.bytes;
        for (NSUInteger i = 0; i < padded.length; i += 4) sum += R32(pb + i);
        uint32_t tagv = R32((const uint8_t *)[t[@"tag"] UTF8String]);
        if (tagv == 0x68656164u) { headDirPos = dir.length; haveHeadDir = YES; }
        A32(dir, tagv); A32(dir, sum); A32(dir, offset); A32(dir, len);
        [body appendData:d];
        APad(body);
        offset += (len + 3) & ~3u;
    }
    [out appendData:dir];
    [out appendData:body];

    // head.checkSumAdjustment = 0xB1B0AFBA - checksum(whole file).
    if (haveHeadDir) {
        const uint8_t *fb = out.bytes; uint32_t fsum = 0;
        for (NSUInteger i = 0; i + 4 <= out.length; i += 4) fsum += R32(fb + i);
        uint32_t adj = 0xB1B0AFBAu - fsum;
        uint32_t headOff = R32((const uint8_t *)out.bytes + 12 + headDirPos + 8);
        uint8_t *m = out.mutableBytes;
        m[headOff + 8] = (uint8_t)(adj >> 24); m[headOff + 9] = (uint8_t)(adj >> 16);
        m[headOff + 10] = (uint8_t)(adj >> 8); m[headOff + 11] = (uint8_t)adj;
    }

    free(lo); free(keep); free(stack); free(maps); free(remap); free(order); free(halfWidth);
    (void)haveHeadDir; (void)headDirPos;
    return out;
}

// MARK: - script code point sets

typedef struct { uint32_t lo, hi; } Range;
static const Range kLatin[] = {{0x20, 0x24F}, {0x2018, 0x201F}, {0x2026, 0x2026},
    {0x2000, 0x206F}, {0x20A0, 0x20CF}, {0x2122, 0x2122}, {0xFB00, 0xFB06}};
static const Range kHan[] = {{0x3000, 0x303F}, {0x3400, 0x4DBF}, {0x4E00, 0x9FFF},
    {0xF900, 0xFAFF}, {0xFF00, 0xFFEF}, {0x20000, 0x2A6DF}};
static const Range kKana[] = {{0x3040, 0x30FF}, {0x31F0, 0x31FF}, {0xFF66, 0xFF9F}};
static const Range kHangul[] = {{0x1100, 0x11FF}, {0x3130, 0x318F}, {0xA960, 0xA97F},
    {0xAC00, 0xD7A3}, {0xD7B0, 0xD7FF}};

static const Range *RangesFor(NSString *script, size_t *nr, BOOL *addHan, BOOL *addLatin) {
    *addHan = NO; *addLatin = NO;
    if ([script isEqualToString:@"latin"]) { *nr = sizeof(kLatin)/sizeof(Range); return kLatin; }
    if ([script isEqualToString:@"han"]) { *addLatin = YES; *nr = sizeof(kHan)/sizeof(Range); return kHan; }
    // Japanese/Korean MUST include Han, not just kana/hangul. The replacement
    // overwrites the whole Hiragino/AppleSDGothic file; if it lacked the Han
    // (kanji/hanja) a Japanese/Korean run uses, the layout engine abandons the
    // font for the ENTIRE run and even the kana/hangul fall back — so nothing
    // applies. Covering Han keeps the font used for the whole run, so the kana/
    // hangul do change. (Han being the imported font's shape is unavoidable:
    // kanji and hanzi share one Unicode code point, so a single font has one Han
    // design — file-level replacement cannot give region-specific shapes.)
    // Japanese kana lives in CJKSymbolsFallback (a kana-only fallback the system
    // uses for kana on non-JP locales); it has no Han, and the system only draws
    // kana with it (kanji go to the Chinese font), so kana+Latin is right and
    // Han must NOT be added. Korean (Apple SD Gothic) renders the whole Korean
    // run including hanja, so it keeps Han to avoid the run being abandoned.
    if ([script isEqualToString:@"japanese"]) { *addLatin = YES; *nr = sizeof(kKana)/sizeof(Range); return kKana; }
    if ([script isEqualToString:@"korean"]) { *addHan = YES; *addLatin = YES; *nr = sizeof(kHangul)/sizeof(Range); return kHangul; }
    // Detection-only (no Han/Latin added): "does this font actually have kana /
    // hangul", used to decide which slots a font should auto-fill.
    if ([script isEqualToString:@"kana"]) { *nr = sizeof(kKana)/sizeof(Range); return kKana; }
    if ([script isEqualToString:@"hangul"]) { *nr = sizeof(kHangul)/sizeof(Range); return kHangul; }
    *nr = 0; return NULL;
}

static uint32_t *ExpandRanges(NSString *script, size_t *count) {
    size_t nr; BOOL addHan, addLatin;
    const Range *r = RangesFor(script, &nr, &addHan, &addLatin);
    if (!r) { *count = 0; return NULL; }
    // Gather all range tables that apply.
    const Range *tabs[4]; size_t tabN[4]; int nt = 0;
    tabs[nt] = r; tabN[nt] = nr; nt++;
    if (addHan) { tabs[nt] = kHan; tabN[nt] = sizeof(kHan)/sizeof(Range); nt++; }
    if (addLatin) { tabs[nt] = kLatin; tabN[nt] = sizeof(kLatin)/sizeof(Range); nt++; }
    size_t cap = 0;
    for (int i = 0; i < nt; i++) for (size_t j = 0; j < tabN[i]; j++) cap += tabs[i][j].hi - tabs[i][j].lo + 1;
    uint32_t *out = malloc(cap * sizeof(uint32_t));
    if (!out) { *count = 0; return NULL; }
    size_t n = 0;
    for (int i = 0; i < nt; i++)
        for (size_t j = 0; j < tabN[i]; j++)
            for (uint32_t cp = tabs[i][j].lo; cp <= tabs[i][j].hi; cp++) out[n++] = cp;
    *count = n;
    return out;
}

uint32_t *FacetFontScriptCodepoints(NSString *script, size_t *count) {
    return ExpandRanges(script, count);
}

// Scale a SIMPLE glyph linearly about the origin (so the baseline, y=0, is
// preserved — unlike ScaleSimpleGlyph which recentres about the ink bbox for the
// size editor). Drops hinting. Returns nil for composite/empty (caller keeps the
// base glyph).
static NSData *CopyGlyphLinear(const uint8_t *g, uint32_t len, double s) {
    if (len < 10) return nil;
    int nc = RS16(g);
    if (nc < 0) return nil;                 // composite
    uint32_t off = 10 + (uint32_t)nc * 2;
    if (off + 2 > len) return nil;
    int numPts = nc ? R16(g + off - 2) + 1 : 0;
    uint16_t insLen = R16(g + off); off += 2 + insLen;
    if (off > len || numPts <= 0) return nil;
    uint8_t *flags = malloc(numPts); if (!flags) return nil;
    int fi = 0;
    while (fi < numPts && off < len) {
        uint8_t f = g[off++]; flags[fi++] = f;
        if (f & 0x08) { if (off >= len) break; uint8_t r = g[off++]; while (r-- && fi < numPts) flags[fi++] = f; }
    }
    if (fi != numPts) { free(flags); return nil; }
    double *xs = malloc(sizeof(double) * numPts), *ys = malloc(sizeof(double) * numPts);
    if (!xs || !ys) { free(flags); free(xs); free(ys); return nil; }
    int x = 0;
    for (int i = 0; i < numPts; i++) {
        uint8_t f = flags[i];
        if (f & 0x02) { if (off >= len) { free(flags); free(xs); free(ys); return nil; } int d = g[off++]; x += (f & 0x10) ? d : -d; }
        else if (!(f & 0x10)) { if (off + 2 > len) { free(flags); free(xs); free(ys); return nil; } x += RS16(g + off); off += 2; }
        xs[i] = x;
    }
    int y = 0;
    for (int i = 0; i < numPts; i++) {
        uint8_t f = flags[i];
        if (f & 0x04) { if (off >= len) { free(flags); free(xs); free(ys); return nil; } int d = g[off++]; y += (f & 0x20) ? d : -d; }
        else if (!(f & 0x20)) { if (off + 2 > len) { free(flags); free(xs); free(ys); return nil; } y += RS16(g + off); off += 2; }
        ys[i] = y;
    }
    int *nx = malloc(sizeof(int) * numPts), *ny = malloc(sizeof(int) * numPts);
    if (!nx || !ny) { free(flags); free(xs); free(ys); free(nx); free(ny); return nil; }
    int bxmn = INT_MAX, bymn = INT_MAX, bxmx = INT_MIN, bymx = INT_MIN;
    for (int i = 0; i < numPts; i++) {
        nx[i] = (int)lround(xs[i] * s);        // linear about origin — baseline preserved
        ny[i] = (int)lround(ys[i] * s);
        bxmn = MIN(bxmn, nx[i]); bxmx = MAX(bxmx, nx[i]); bymn = MIN(bymn, ny[i]); bymx = MAX(bymx, ny[i]);
    }
    NSMutableData *out = [NSMutableData data];
    A16(out, (uint16_t)nc);
    A16(out, (uint16_t)(int16_t)bxmn); A16(out, (uint16_t)(int16_t)bymn);
    A16(out, (uint16_t)(int16_t)bxmx); A16(out, (uint16_t)(int16_t)bymx);
    for (int i = 0; i < nc; i++) A16(out, R16(g + 10 + i * 2));   // endPts unchanged
    A16(out, 0);                                                  // no instructions
    NSMutableData *fl = [NSMutableData data], *xd = [NSMutableData data], *yd = [NSMutableData data];
    int px = 0, py = 0;
    for (int i = 0; i < numPts; i++) {
        uint8_t f = flags[i] & 0x01; int dx = nx[i] - px, dy = ny[i] - py;
        if (dx == 0) f |= 0x10; else if (dx >= -255 && dx <= 255) { f |= 0x02; if (dx > 0) f |= 0x10; uint8_t z = (uint8_t)abs(dx); [xd appendBytes:&z length:1]; } else A16(xd, (uint16_t)(int16_t)dx);
        if (dy == 0) f |= 0x20; else if (dy >= -255 && dy <= 255) { f |= 0x04; if (dy > 0) f |= 0x20; uint8_t z = (uint8_t)abs(dy); [yd appendBytes:&z length:1]; } else A16(yd, (uint16_t)(int16_t)dy);
        [fl appendBytes:&f length:1]; px = nx[i]; py = ny[i];
    }
    [out appendData:fl]; [out appendData:xd]; [out appendData:yd];
    free(flags); free(xs); free(ys); free(nx); free(ny);
    return out;
}

NSData *FacetFontOverlayGlyphs(NSData *baseFont, NSData *overlayFont, NSError **error) {
    const uint8_t *bb = baseFont.bytes; size_t bt = baseFont.length; uint32_t bsf = 0;
    const uint8_t *ob = overlayFont.bytes; size_t ot = overlayFont.length; uint32_t osf = 0;
    if (!FindSfnt(bb, bt, 0, &bsf) || !FindSfnt(ob, ot, 0, &osf)) {
        if (error) *error = SubErr(@"not a usable sfnt"); return nil;
    }
    Table bHead, bMaxp, bLoca, bGlyf, bCmapT, bHhea, bHmtx;
    Table oHead, oMaxp, oLoca, oGlyf, oCmapT, oHhea, oHmtx;
    if (!GetTable(bb, bt, bsf, "head", &bHead) || !GetTable(bb, bt, bsf, "maxp", &bMaxp) ||
        !GetTable(bb, bt, bsf, "loca", &bLoca) || !GetTable(bb, bt, bsf, "glyf", &bGlyf) ||
        !GetTable(bb, bt, bsf, "cmap", &bCmapT) || !GetTable(bb, bt, bsf, "hhea", &bHhea) ||
        !GetTable(bb, bt, bsf, "hmtx", &bHmtx) || bHead.len < 54 || bMaxp.len < 6 || bHhea.len < 36) {
        if (error) *error = SubErr(@"base is not glyf TrueType"); return nil;
    }
    if (!GetTable(ob, ot, osf, "head", &oHead) || !GetTable(ob, ot, osf, "maxp", &oMaxp) ||
        !GetTable(ob, ot, osf, "loca", &oLoca) || !GetTable(ob, ot, osf, "glyf", &oGlyf) ||
        !GetTable(ob, ot, osf, "cmap", &oCmapT) || !GetTable(ob, ot, osf, "hhea", &oHhea) ||
        !GetTable(ob, ot, osf, "hmtx", &oHmtx) || oHead.len < 54 || oMaxp.len < 6 || oHhea.len < 36) {
        if (error) *error = SubErr(@"overlay is not glyf TrueType"); return nil;
    }
    Cmap bC, oC;
    if (!ChooseCmap(bCmapT, &bC) || !ChooseCmap(oCmapT, &oC)) { if (error) *error = SubErr(@"no usable cmap"); return nil; }
    int bLongLoca = RS16(bHead.ptr + 50); uint16_t bNum = R16(bMaxp.ptr + 4);
    int oLongLoca = RS16(oHead.ptr + 50); uint16_t oNum = R16(oMaxp.ptr + 4);
    double bUPM = R16(bHead.ptr + 18), oUPM = R16(oHead.ptr + 18);
    double s = oUPM ? bUPM / oUPM : 1.0;
    uint16_t bNumHM = R16(bHhea.ptr + 34), oNumHM = R16(oHhea.ptr + 34);
    if (bNum == 0) { if (error) *error = SubErr(@"empty base"); return nil; }

    uint32_t *bLo = malloc((size_t)(bNum + 1) * 4);
    uint32_t *oLo = malloc((size_t)(oNum + 1) * 4);
    NSMutableDictionary<NSNumber *, NSData *> *repl = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *replAdv = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *replLsb = [NSMutableDictionary dictionary];
    if (!bLo || !oLo) { free(bLo); free(oLo); if (error) *error = SubErr(@"oom"); return nil; }
    for (uint32_t i = 0; i <= bNum; i++) bLo[i] = bLongLoca ? R32(bLoca.ptr + i * 4) : (uint32_t)R16(bLoca.ptr + i * 2) * 2;
    for (uint32_t i = 0; i <= oNum; i++) oLo[i] = oLongLoca ? R32(oLoca.ptr + i * 4) : (uint32_t)R16(oLoca.ptr + i * 2) * 2;
    uint16_t maxPtsNew = R16(bMaxp.ptr + 6);      // track max points/contours so a
    uint16_t maxCntNew = R16(bMaxp.ptr + 8);      // replaced glyph never exceeds maxp

    size_t ncp = 0; uint32_t *cps = FacetFontAllCodepoints(baseFont, &ncp);
    if (cps) {
        for (size_t i = 0; i < ncp; i++) {
            uint32_t cp = cps[i];
            uint32_t bg = CmapLookup(&bC, cp); if (!bg || bg >= bNum) continue;
            if (repl[@(bg)]) continue;
            uint32_t og = CmapLookup(&oC, cp); if (!og || og >= oNum) continue;
            uint32_t s0 = oLo[og], e0 = oLo[og + 1];
            if (e0 <= s0 || e0 > oGlyf.len || (e0 - s0) < 10) continue;
            NSData *sc = CopyGlyphLinear(oGlyf.ptr + s0, e0 - s0, s);
            if (!sc) continue;                 // composite/empty overlay glyph: keep base
            repl[@(bg)] = sc;
            // Give the overlaid glyph the imported font's OWN advance (scaled to
            // base UPM), so letters/digits/punctuation keep the proportions the
            // font was drawn with — identical to the wholesale 0.4.6 behaviour,
            // which rendered correctly (e.g. the time colon stays a normal colon,
            // not a squeezed full-width one). Glyphs that stay SFUI's keep SFUI's
            // advance.
            uint16_t impAdvRaw; int16_t impLsbRaw;
            ReadHMetric(oHmtx, oNumHM, og, &impAdvRaw, &impLsbRaw);
            long impLsb = lround((double)impLsbRaw * s);
            replLsb[@(bg)] = @((int16_t)MAX(INT16_MIN, MIN(INT16_MAX, impLsb)));
            long impAdv = lround((double)impAdvRaw * s);
            replAdv[@(bg)] = @(impAdv < 0 ? 0 : (impAdv > 0xFFFF ? 0xFFFF : impAdv));
            int gnc = RS16(oGlyf.ptr + s0);
            if (gnc > 0) {
                uint32_t eo = s0 + 10 + (uint32_t)gnc * 2;
                if (eo + 2 <= oGlyf.len) {
                    uint16_t gpts = R16(oGlyf.ptr + eo - 2) + 1;
                    if (gpts > maxPtsNew) maxPtsNew = gpts;
                    if ((uint16_t)gnc > maxCntNew) maxCntNew = (uint16_t)gnc;
                }
            }
        }
        free(cps);
    }

    NSMutableData *newGlyf = [NSMutableData data], *newLoca = [NSMutableData data];
    A32(newLoca, 0);
    for (uint32_t g = 0; g < bNum; g++) {
        NSData *rg = repl[@(g)];
        if (rg) {
            [newGlyf appendData:rg];
        } else {
            uint32_t s0 = bLo[g], e0 = bLo[g + 1];
            if (e0 > s0 && e0 <= bGlyf.len) [newGlyf appendBytes:bGlyf.ptr + s0 length:e0 - s0];
        }
        if (newGlyf.length & 1) { uint8_t z = 0; [newGlyf appendBytes:&z length:1]; }
        A32(newLoca, (uint32_t)newGlyf.length);
    }
    // Keep the base metrics, except that each overlaid glyph takes the imported
    // font's advance AND left side bearing. The renderer places the outline by
    // its bearing, so a stale base bearing drags the glyph sideways.
    NSMutableData *newHmtx = [NSMutableData dataWithCapacity:(size_t)bNum * 4];
    for (uint32_t g = 0; g < bNum; g++) {
        uint16_t adv; int16_t lsb;
        ReadHMetric(bHmtx, bNumHM, g, &adv, &lsb);
        NSNumber *a = replAdv[@(g)], *l = replLsb[@(g)];
        A16(newHmtx, a ? a.unsignedShortValue : adv);
        A16(newHmtx, (uint16_t)(l ? l.shortValue : lsb));
    }
    free(bLo); free(oLo);

    NSMutableArray<NSDictionary *> *tables = [NSMutableArray array];
    uint16_t numTables = R16(bb + bsf + 4);
    for (uint16_t i = 0; i < numTables; i++) {
        size_t rec = bsf + 12 + (size_t)i * 16;
        char tg[5] = {0}; memcpy(tg, bb + rec, 4);
        uint32_t off = R32(bb + rec + 8), len = R32(bb + rec + 12);
        if ((size_t)off + len > bt) continue;
        // Drop the base font's OpenType layout tables. The system UI font's GSUB
        // carries features the clock and other UI turn on by default — notably
        // 'case', which swaps the plain colon for a cap-height variant glyph
        // (colon.uc, a composite that shifts the colon up for ALL-CAPS/figure
        // runs like "14:21"). That variant is drawn for SFUI's own tall narrow
        // colon; applied to an imported font whose ':' is a different shape (e.g.
        // a decorative colon) it renders mangled/misplaced. A wholesale font
        // replacement (pre-overlay behaviour) had no such table, so the imported
        // ':' showed as the font intended. Keep that: render straight from cmap.
        // GPOS (kerning) / GDEF reference the base's glyph repertoire too, so drop
        // them with it. The preserved symbols (①②③ Roman math ★→…) are cmap-
        // mapped and unaffected.
        if (!strcmp(tg, "GSUB") || !strcmp(tg, "GPOS") || !strcmp(tg, "GDEF")) continue;
        NSData *d;
        if (!strcmp(tg, "glyf")) d = newGlyf;
        else if (!strcmp(tg, "loca")) d = newLoca;
        else if (!strcmp(tg, "hmtx")) d = newHmtx;
        else if (!strcmp(tg, "maxp") && len >= 10) {
            NSMutableData *mp = [NSMutableData dataWithBytes:bb + off length:len];
            uint8_t *m = mp.mutableBytes;
            m[6] = (uint8_t)(maxPtsNew >> 8); m[7] = (uint8_t)maxPtsNew;
            m[8] = (uint8_t)(maxCntNew >> 8); m[9] = (uint8_t)maxCntNew;
            d = mp;
        }
        else if (!strcmp(tg, "hhea") && len >= 36) {   // hmtx now has one full record per glyph
            NSMutableData *h = [NSMutableData dataWithBytes:bb + off length:len];
            uint8_t *m = h.mutableBytes; m[34] = (uint8_t)(bNum >> 8); m[35] = (uint8_t)bNum; d = h;
        }
        else if (!strcmp(tg, "head")) {
            NSMutableData *h = [NSMutableData dataWithBytes:bb + off length:len];
            uint8_t *m = h.mutableBytes; m[8] = m[9] = m[10] = m[11] = 0; m[50] = 0; m[51] = 1; d = h;
        } else d = [NSData dataWithBytes:bb + off length:len];
        [tables addObject:@{@"tag": @(tg), @"data": d}];
    }
    [tables sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"tag"] compare:b[@"tag"]]; }];
    uint16_t numT = (uint16_t)tables.count, sr = 16, es = 0;
    while ((uint16_t)(sr * 2) <= numT * 16) { sr *= 2; es++; }
    NSMutableData *out = [NSMutableData data];
    A32(out, 0x00010000); A16(out, numT); A16(out, sr); A16(out, es); A16(out, (uint16_t)(numT * 16 - sr));
    uint32_t offset = 12 + (uint32_t)numT * 16;
    NSMutableData *dir = [NSMutableData data], *body = [NSMutableData data];
    size_t headDir = 0; BOOL haveHead = NO;
    for (NSDictionary *t in tables) {
        NSData *d = t[@"data"]; uint32_t len = (uint32_t)d.length;
        NSMutableData *pad = [d mutableCopy]; while (pad.length & 3) { uint8_t z = 0; [pad appendBytes:&z length:1]; }
        uint32_t sum = 0; const uint8_t *pb = pad.bytes; for (NSUInteger i = 0; i < pad.length; i += 4) sum += R32(pb + i);
        uint32_t tagv = R32((const uint8_t *)[t[@"tag"] UTF8String]);
        if (tagv == 0x68656164u) { headDir = dir.length; haveHead = YES; }
        A32(dir, tagv); A32(dir, sum); A32(dir, offset); A32(dir, len);
        [body appendData:d]; APad(body); offset += (len + 3) & ~3u;
    }
    [out appendData:dir]; [out appendData:body];
    if (haveHead) {
        const uint8_t *fb = out.bytes; uint32_t fsum = 0;
        for (NSUInteger i = 0; i + 4 <= out.length; i += 4) fsum += R32(fb + i);
        uint32_t adj = 0xB1B0AFBAu - fsum;
        uint32_t ho = R32((const uint8_t *)out.bytes + 12 + headDir + 8);
        uint8_t *m = out.mutableBytes;
        m[ho + 8] = (uint8_t)(adj >> 24); m[ho + 9] = (uint8_t)(adj >> 16); m[ho + 10] = (uint8_t)(adj >> 8); m[ho + 11] = (uint8_t)adj;
    }
    return out;
}

NSData *FacetFontTightenCJKPunctuation(NSData *font, double keep) {
    if (!isfinite(keep) || keep < 0 || keep >= 1) return font;
    const uint8_t *b = font.bytes; size_t n = font.length; uint32_t sfnt = 0;
    Table head, maxp, loca, glyf, cmapT, hhea, hmtx; Cmap cm;
    if (!FindSfnt(b, n, 0, &sfnt) || !GetTable(b, n, sfnt, "head", &head) || head.len < 54 ||
        !GetTable(b, n, sfnt, "maxp", &maxp) || maxp.len < 6 || !GetTable(b, n, sfnt, "loca", &loca) ||
        !GetTable(b, n, sfnt, "glyf", &glyf) || !GetTable(b, n, sfnt, "cmap", &cmapT) ||
        !GetTable(b, n, sfnt, "hhea", &hhea) || hhea.len < 36 || !GetTable(b, n, sfnt, "hmtx", &hmtx) ||
        !ChooseCmap(cmapT, &cm)) return font;
    uint16_t num = R16(maxp.ptr + 4), numHM = R16(hhea.ptr + 34);
    BOOL longLoca = RS16(head.ptr + 50) != 0;
    if (loca.len < ((size_t)num + 1) * (longLoca ? 4 : 2)) return font;
    static const uint32_t marks[] = { 0x3001, 0x3002, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B, 0xFF01, 0xFF1F };
    NSMutableDictionary<NSNumber *, NSNumber *> *advances = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < sizeof(marks) / sizeof(marks[0]); i++) {
        uint32_t g = CmapLookup(&cm, marks[i]);
        if (!g || g >= num) continue;
        uint32_t s = longLoca ? R32(loca.ptr + g * 4) : (uint32_t)R16(loca.ptr + g * 2) * 2;
        uint32_t e = longLoca ? R32(loca.ptr + (g + 1) * 4) : (uint32_t)R16(loca.ptr + (g + 1) * 2) * 2;
        if (e < s || e - s < 10 || e > glyf.len) continue;
        uint16_t adv; int16_t lsb; ReadHMetric(hmtx, numHM, g, &adv, &lsb);
        int inkEnd = lsb + RS16(glyf.ptr + s + 6) - RS16(glyf.ptr + s + 2);
        if (inkEnd <= 0 || inkEnd >= adv) continue;      // no blank on the right to trim
        advances[@(g)] = @((int)lround(inkEnd + (adv - inkEnd) * keep));
    }
    if (!advances.count) return font;
    // Write one full record per glyph: in many CJK fonts these marks share the
    // trailing advance with every Han glyph and could not be changed alone.
    NSMutableData *metrics = [NSMutableData dataWithCapacity:(size_t)num * 4];
    for (uint32_t g = 0; g < num; g++) {
        uint16_t adv; int16_t lsb; ReadHMetric(hmtx, numHM, g, &adv, &lsb);
        NSNumber *a = advances[@(g)];
        A16(metrics, a ? a.unsignedShortValue : adv); A16(metrics, (uint16_t)lsb);
    }
    // Append the new table and repoint its directory record.
    NSMutableData *out = [font mutableCopy]; APad(out);
    uint32_t at = (uint32_t)out.length, sum = 0;
    [out appendData:metrics];
    const uint8_t *mb = metrics.bytes;
    for (size_t i = 0; i + 4 <= metrics.length; i += 4) sum += R32(mb + i);
    uint8_t *m = out.mutableBytes;
    uint8_t *nhm = m + (hhea.ptr - b) + 34; nhm[0] = (uint8_t)(num >> 8); nhm[1] = (uint8_t)num;
    uint16_t tables = R16(m + sfnt + 4);
    for (uint16_t i = 0; i < tables; i++) {
        uint8_t *rec = m + sfnt + 12 + (size_t)i * 16;
        uint32_t v[3];
        if (!memcmp(rec, "hmtx", 4)) { v[0] = sum; v[1] = at; v[2] = (uint32_t)metrics.length; }
        else if (!memcmp(rec, "hhea", 4)) { v[1] = R32(rec + 8); v[2] = R32(rec + 12);
            v[0] = 0; for (uint32_t k = 0; k + 4 <= v[2]; k += 4) v[0] += R32(m + v[1] + k); }
        else continue;
        for (int k = 0; k < 3; k++) for (int j = 0; j < 4; j++) rec[4 + k * 4 + j] = (uint8_t)(v[k] >> (24 - 8 * j));
    }
    return out;
}

uint32_t *FacetFontAllCodepoints(NSData *font, size_t *count) {
    *count = 0;
    const uint8_t *base = font.bytes; size_t total = font.length; uint32_t sfnt = 0;
    if (!FindSfnt(base, total, 0, &sfnt)) return NULL;
    Table cmapT; if (!GetTable(base, total, sfnt, "cmap", &cmapT)) return NULL;
    Cmap c; if (!ChooseCmap(cmapT, &c)) return NULL;
    __block size_t cap = 4096, n = 0;
    __block uint32_t *out = malloc(cap * sizeof(uint32_t));
    if (!out) return NULL;
    void (^push)(uint32_t) = ^(uint32_t cp) {
        if (n >= cap) { cap *= 2; uint32_t *t = realloc(out, cap * sizeof(uint32_t)); if (t) out = t; }
        if (n < cap) out[n++] = cp;
    };
    const uint8_t *p = c.sub;
    if (c.format == 4) {
        uint16_t segs = R16(p + 6) / 2;
        const uint8_t *endC = p + 14, *startC = endC + segs * 2 + 2;
        for (uint16_t s = 0; s < segs; s++) {
            uint32_t e = R16(endC + s * 2), st = R16(startC + s * 2);
            if (st == 0xFFFF) continue;
            for (uint32_t cp = st; cp <= e && cp != 0xFFFF; cp++)
                if (CmapLookup(&c, cp)) push(cp);
        }
    } else if (c.format == 12) {
        uint32_t ng = R32(p + 12); const uint8_t *g = p + 16;
        for (uint32_t i = 0; i < ng; i++) {
            uint32_t sc = R32(g + i * 12), ec = R32(g + i * 12 + 4);
            if (ec - sc > 0x20000) ec = sc + 0x20000;   // guard against absurd ranges
            for (uint32_t cp = sc; cp <= ec; cp++) push(cp);
        }
    } else if (c.format == 6) {
        uint16_t first = R16(p + 6), cnt = R16(p + 8);
        for (uint16_t i = 0; i < cnt; i++) if (R16(p + 10 + i * 2)) push(first + i);
    }
    *count = n;
    return out;
}

size_t FacetFontScriptCoverage(NSData *font, NSString *script) {
    const uint8_t *base = font.bytes; size_t total = font.length; uint32_t sfnt = 0;
    if (!FindSfnt(base, total, 0, &sfnt)) return 0;
    Table cmapT;
    if (!GetTable(base, total, sfnt, "cmap", &cmapT)) return 0;
    Cmap cmap;
    if (!ChooseCmap(cmapT, &cmap)) return 0;
    size_t n = 0; uint32_t *cps = ExpandRanges(script, &n);
    if (!cps) return 0;
    size_t covered = 0;
    for (size_t i = 0; i < n; i++) if (CmapLookup(&cmap, cps[i])) covered++;
    free(cps);
    return covered;
}
