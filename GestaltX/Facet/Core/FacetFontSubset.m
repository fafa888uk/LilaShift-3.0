// SPDX-License-Identifier: GPL-3.0-only
#import "FacetFontSubset.h"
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

    NSMutableData *newGlyf = [NSMutableData data], *newLoca = [NSMutableData data];
    A32(newLoca, 0);
    for (uint32_t g = 0; g < numGlyphs; g++) {
        uint32_t s0 = lo[g], e0 = lo[g + 1];
        if (e0 > s0 && e0 <= glyf.len) {
            NSData *scaled = (glyphScale != 1.0) ? ScaleSimpleGlyph(glyf.ptr + s0, e0 - s0, glyphScale) : nil;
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
    CM *maps = malloc(count * sizeof(CM));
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

    free(lo); free(keep); free(stack); free(maps); free(remap); free(order);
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
